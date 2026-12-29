"""Apply a page plan to a document only when its thumbnail board is accepted."""

from collections import deque
from functools import partial

from engine import page_image, selection
from PySide6.QtCore import QItemSelectionModel, QSize, Qt, QTimer, Signal
from PySide6.QtGui import QIcon, QKeySequence, QShortcut, QTransform
from PySide6.QtWidgets import (
    QAbstractItemView,
    QApplication,
    QDialog,
    QFrame,
    QListView,
    QListWidget,
    QListWidgetItem,
)
from rendering import PageLoader

LIMIT = 500


class PageBoard(QListWidget):
    """Keep visual order and export order identical, including duplicate pages."""

    state_changed = Signal()

    def __init__(self, app, ids):
        super().__init__()
        self.original = app.product.views[0]
        self.angles = app.rotations or (0,) * len(ids)
        self.steps, self.undone = deque(maxlen=50), []
        self.thumbnails = {}
        self.loader = PageLoader(
            self, app.pool, partial(page_image, self.original, edge=220)
        )
        self.loader.ready.connect(self.loaded)
        self.setViewMode(QListView.IconMode)
        # Snap moves icons around a canvas without necessarily moving model rows.
        self.setMovement(QListView.Static)
        self.setResizeMode(QListView.Adjust)
        self.setSelectionMode(QAbstractItemView.ExtendedSelection)
        self.setIconSize(QSize(126, 150))
        self.setGridSize(QSize(151, 190))
        self.setWrapping(True)
        self.setVerticalScrollMode(QAbstractItemView.ScrollPerPixel)
        self.setAccessibleName("整理 PDF 页面")
        self.marker = QFrame(self.viewport())
        self.marker.setAttribute(Qt.WA_TransparentForMouseEvents)
        self.marker.setStyleSheet("background:#5356d7; border-radius:2px;")
        self.marked = self.anchor = None
        self.marker.hide()
        self.scroller = QTimer(self)
        self.scroller.timeout.connect(self.auto_scroll)
        self.timer = QTimer(self)
        self.timer.setSingleShot(True)
        self.timer.timeout.connect(self.thumbnail)
        self.verticalScrollBar().valueChanged.connect(self.schedule)
        self.itemSelectionChanged.connect(self.state_changed.emit)
        self.restore(
            [(i, index, self.angles[i]) for i, index in enumerate(ids)], [app.page]
        )

    def selected(self):
        return sorted(self.row(item) for item in self.selectedItems())

    def data_rows(self):
        return [self.item(i).data(Qt.UserRole) for i in range(self.count())]

    def restore(self, rows, selected):
        self.blockSignals(True)
        self.clear()
        for source, index, angle in rows:
            item = QListWidgetItem(f"原页 {index + 1}")
            item.setData(Qt.UserRole, (source, index, angle))
            item.setTextAlignment(Qt.AlignCenter)
            item.setSizeHint(self.gridSize())
            if source in self.thumbnails:
                self.decorate(item)
            self.addItem(item)
        if selected:
            self.setCurrentRow(selected[0], QItemSelectionModel.ClearAndSelect)
            for i in selected[1:]:
                self.item(i).setSelected(True)
        self.blockSignals(False)
        self.state_changed.emit()
        self.schedule()

    def apply_edit(self, rows, selected):
        before = self.data_rows()
        if not rows or rows == before or len(rows) > LIMIT:
            return
        self.steps.append((before, self.selected()))
        self.undone.clear()
        self.restore(rows, selected)

    def undo(self, redo=False):
        source, target = (
            (self.undone, self.steps) if redo else (self.steps, self.undone)
        )
        if source:
            target.append((self.data_rows(), self.selected()))
            self.restore(*source.pop())

    def remove(self):
        selected = set(self.selected())
        if selected and len(selected) < self.count():
            rows = [row for i, row in enumerate(self.data_rows()) if i not in selected]
            self.apply_edit(rows, [min(min(selected), len(rows) - 1)])

    def duplicate(self):
        selected = set(self.selected())
        rows, copies = [], []
        for i, row in enumerate(self.data_rows()):
            rows.append(row)
            if i in selected:
                copies.append(len(rows))
                rows.append(row)
        self.apply_edit(rows, copies)

    def rotate(self):
        rows = self.data_rows()
        selected = self.selected()
        for i in selected:
            source, index, angle = rows[i]
            rows[i] = (source, index, (angle + 90) % 360)
        self.apply_edit(rows, selected)

    def shift(self, delta):
        selected = self.selected()
        if (
            not selected
            or min(selected) + delta < 0
            or max(selected) + delta >= self.count()
        ):
            return
        rows = self.data_rows()
        for i in selected if delta < 0 else reversed(selected):
            rows[i], rows[i + delta] = rows[i + delta], rows[i]
        self.apply_edit(rows, [i + delta for i in selected])

    def insert_selection(self, slot):
        selected = set(self.selected())
        rows = self.data_rows()
        moving = [row for i, row in enumerate(rows) if i in selected]
        rest = [row for i, row in enumerate(rows) if i not in selected]
        start = slot - sum(i < slot for i in selected)
        rest[start:start] = moving
        self.apply_edit(rest, list(range(start, start + len(moving))))

    def mousePressEvent(self, event):
        self.end_drag()
        item = self.itemAt(event.position().toPoint())
        if item and event.button() == Qt.LeftButton and not event.modifiers():
            self.anchor = event.position().toPoint()
            if item.isSelected() and len(self.selectedItems()) > 1:
                event.accept()
                return
        super().mousePressEvent(event)

    def mouseMoveEvent(self, event):
        if self.anchor is None or not event.buttons() & Qt.LeftButton:
            return super().mouseMoveEvent(event)
        self.pointer = event.position().toPoint()
        if (
            self.pointer - self.anchor
        ).manhattanLength() >= QApplication.startDragDistance():
            self.viewport().setCursor(Qt.ClosedHandCursor)
            self.mark()
            if not self.scroller.isActive():
                self.scroller.start(35)
        event.accept()

    def mark(self):
        # Use the nearest cell in the wrapped grid, including the empty last row.
        target = min(
            range(self.count()),
            key=lambda i: (
                self.visualItemRect(self.item(i)).center() - self.pointer
            ).manhattanLength(),
        )
        rect = self.visualItemRect(self.item(target))
        after = self.pointer.x() >= rect.center().x()
        self.marked = target + int(after)
        x = rect.right() - 2 if after else rect.left() + 1
        self.marker.setGeometry(x, rect.top() + 4, 3, rect.height() - 8)
        self.marker.show()
        self.marker.raise_()

    def auto_scroll(self):
        y = self.pointer.y()
        delta = -18 if y < 26 else 18 if y > self.viewport().height() - 26 else 0
        if delta:
            bar = self.verticalScrollBar()
            bar.setValue(bar.value() + delta)
            self.mark()

    def end_drag(self):
        self.scroller.stop()
        self.anchor = self.marked = None
        self.marker.hide()
        self.viewport().unsetCursor()

    def mouseReleaseEvent(self, event):
        slot = self.marked
        anchor = self.anchor
        self.end_drag()
        if slot is None:
            if anchor is not None and (item := self.itemAt(anchor)):
                self.setCurrentRow(self.row(item), QItemSelectionModel.ClearAndSelect)
            return super().mouseReleaseEvent(event)
        if event.button() == Qt.LeftButton and self.viewport().rect().contains(
            event.position().toPoint()
        ):
            self.insert_selection(slot)
        self.setState(QAbstractItemView.NoState)
        event.accept()

    def keyPressEvent(self, event):
        if event.key() == Qt.Key_Escape and self.anchor is not None:
            self.end_drag()
            event.accept()
        else:
            super().keyPressEvent(event)

    def resizeEvent(self, event):
        super().resizeEvent(event)
        self.schedule()

    def schedule(self, *_):
        if self.loader.running is None and not self.timer.isActive():
            self.timer.start(12)

    def decorate(self, item):
        source, _, angle = item.data(Qt.UserRole)
        change = angle - self.angles[source]
        pix = self.thumbnails[source]
        if change:
            pix = pix.transformed(QTransform().rotate(change), Qt.SmoothTransformation)
        item.setIcon(QIcon(pix))

    def thumbnail(self):
        # Visible and adjacent rows first. Do not decode all 500 pages on open.
        self.timer.stop()
        bounds = self.viewport().rect().adjusted(0, -190, 0, 190)
        for i in range(self.count()):
            item = self.item(i)
            if not item.icon().isNull() or not bounds.intersects(
                self.visualItemRect(item)
            ):
                continue
            source, _, _ = item.data(Qt.UserRole)
            if source not in self.thumbnails:
                self.loader.request(source)
                return
            self.decorate(item)

    def loaded(self, source, pix):
        if not self.isVisible():
            return
        if not pix or pix.isNull():
            pix = QApplication.windowIcon().pixmap(self.iconSize())
        self.thumbnails[source] = pix
        # Rows may have moved, disappeared or been duplicated and rotated.
        # Resolve their current source IDs, never a captured list item.
        self.thumbnail()


def arrange(app):
    from ui import button, column, label, line

    product = app.product
    if not product or app.job:
        return
    if product.count > LIMIT:
        app.set_status(f"请先用页码范围选取不超过 {LIMIT} 页。")
        return
    ids = (
        selection(app.pages.text(), 3000)
        if app.pages.text().strip()
        else list(range(product.count))
    )
    if len(ids) != product.count:
        return
    dialog = QDialog(app)
    dialog.setWindowTitle("整理页面")
    dialog.resize(814, 570)
    layout = column(dialog)
    view = PageBoard(app, ids)
    undo = button("撤销", view.undo)
    redo = button("重做", lambda: view.undo(True))
    front = button("前移", lambda: view.shift(-1))
    back = button("后移", lambda: view.shift(1))
    rotate = button("右转", view.rotate)
    copy = button("复制", view.duplicate)
    remove = button("移除", view.remove)
    status = label("", "small")

    def refresh():
        selected = view.selected()
        count = view.count()
        undo.setEnabled(bool(view.steps))
        redo.setEnabled(bool(view.undone))
        front.setEnabled(bool(selected) and min(selected) > 0)
        back.setEnabled(bool(selected) and max(selected) < count - 1)
        rotate.setEnabled(bool(selected))
        copy.setEnabled(bool(selected) and count + len(selected) <= LIMIT)
        remove.setEnabled(0 < len(selected) < count)
        status.setText(f"已选 {len(selected)} 页  /  共 {count} 页")

    for command, key in (
        (undo, "Ctrl+Z"),
        (redo, "Ctrl+Y"),
        (front, "Alt+Left"),
        (back, "Alt+Right"),
        (remove, "Delete"),
        (copy, "Ctrl+D"),
        (rotate, "Ctrl+R"),
    ):
        command.setToolTip(key)
        QShortcut(QKeySequence(key), dialog).activated.connect(command.click)
    view.state_changed.connect(refresh)
    refresh()
    layout.addLayout(
        line(label("拖动排序，按住 Ctrl 多选", "info"), status, None, undo, redo)
    )
    layout.addWidget(view, 1)
    layout.addLayout(
        line(
            front,
            back,
            rotate,
            copy,
            remove,
            None,
            button("取消", dialog.reject),
            button("应用", dialog.accept, "primary"),
        )
    )
    accepted = dialog.exec()
    view.loader.request(None)
    view.timer.stop()
    view.end_drag()
    if accepted and view.steps:
        data = view.data_rows()
        app.pages.setText(",".join(str(index + 1) for _, index, _ in data))
        app.rotations = tuple(angle for _, _, angle in data)
        app.page = max(0, view.currentRow())
        app.changed()
    dialog.deleteLater()
