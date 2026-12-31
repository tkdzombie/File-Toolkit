import sys
import time
from dataclasses import replace
from functools import partial
from pathlib import Path

import word_pdf
from artwork import DocumentStack, Picker, symbol
from board import arrange
from catalog import pinned_tools, search_tools
from delivery import ELIGIBLE, Delivery, finish
from engine import (
    OFFICE,
    PLAIN,
    ROOT,
    TOOLS,
    TYPES,
    Options,
    Receipt,
    Revision,
    SourceChanged,
    Workspace,
    check_paths,
    output_name,
    publish,
)
from features import BOX, DIRECT, FIELDS, GROUPS, NOTES, TEXT, VARIANTS
from feedback import failure_message, size_summary
from PySide6.QtCore import (
    QMimeData,
    QRect,
    QSettings,
    QSize,
    QStandardPaths,
    Qt,
    QThreadPool,
    QTimer,
    QUrl,
    Signal,
    Slot,
)
from PySide6.QtGui import (
    QActionGroup,
    QDesktopServices,
    QFont,
    QIcon,
    QImage,
    QKeySequence,
    QPainter,
    QPixmap,
    QShortcut,
)
from PySide6.QtWidgets import (
    QApplication,
    QCheckBox,
    QDialog,
    QFileDialog,
    QFrame,
    QGridLayout,
    QHBoxLayout,
    QLabel,
    QLineEdit,
    QListWidget,
    QListWidgetItem,
    QMenu,
    QMessageBox,
    QPlainTextEdit,
    QPushButton,
    QRubberBand,
    QScrollArea,
    QSizePolicy,
    QSpinBox,
    QStackedWidget,
    QSystemTrayIcon,
    QVBoxLayout,
    QWidget,
)
from quickwheel import Wheel, auto_tool, dropped
from rendering import Job, pixmap_for

EDITABLE = TEXT - {"searchable"}


def proof_key(versions, options):
    """Bind corrections to the same source pages, independently of export layout."""
    if options.tool not in EDITABLE or (options.tool, options.choice) in {
        ("pptx", 0),
        ("docx", 1),
    }:
        return None
    mode = options.choice if options.tool == "text" else int(options.force)
    return versions, options.pages.strip(), options.regions, mode


STYLE = """
QWidget { color:#20243b; font-size:14px; }
QWidget#paper {background:#ffffff;}
QLabel#title {font-weight:700; font-size:19px; }
QLabel#small {color:#6a718b; font-size:12px;}
QLabel#info {color:#52559d; font-size:13px;}
QPushButton {background:#f2f3f9; border:1px solid transparent; padding:7px 12px;
             border-radius:8px; font-weight:500;}
QPushButton:hover {background:#ebecff; color:#4345be; border-color:#c3c5fa;}
QPushButton:pressed, QPushButton:checked {background:#e3e4ff; color:#4548c4;}
QPushButton:disabled {color:#999db3; background:#f4f5f9;}
QPushButton#primary {background:#5557d9; color:white; font-weight:600; padding:9px 17px;}
QPushButton#primary:hover {background:#4446c3;}
QPushButton#primary:disabled {background:#afb2da;}
QPushButton#tile {background:white; border:1px solid #e4e6f0; padding:10px 12px;
                   border-radius:12px; text-align:left; font-weight:600;}
QPushButton#tile:hover, QPushButton#tile[over="true"] {background:#f4f4ff; border-color:#8587ea;}
QFrame#hero {border:1px dashed #adb2f6; border-radius:16px; background:#f1f3ff;}
QFrame#hero[over="true"] {background:#e7e9ff; border-color:#5254d3;}
QFrame#canvas {background:#eef0f7; border-radius:13px;}
QPlainTextEdit, QLineEdit, QSpinBox, QListWidget, QComboBox {border:1px solid #dfe1ed;
    border-radius:7px; background:#fff; padding:6px; selection-background-color:#5356d7; }
QComboBox::drop-down { border:none; width:22px; }
QComboBox:hover, QLineEdit:focus, QPlainTextEdit:focus, QSpinBox:focus {border-color:#8587ea;}
QPushButton:focus, QPushButton#tile:focus {border:1px solid #8587ea;}
QPushButton#category {background:transparent; color:#616981; padding:6px 10px; }
QPushButton#category:checked, QPushButton#category:hover {background:#ebeaff; color:#494ac8;}
QPushButton#quickTool {padding:3px 22px 3px 6px; background:transparent; text-align:left;
                       font-size:18px; font-weight:600; color:#20243b;}
QPushButton#quickTool:hover {background:#f1f3fe; color:#4345be;}
QPushButton#quickTool:disabled {background:transparent; color:#20243b;}
QPushButton#quickTool::menu-indicator {subcontrol-position: right center; right: 4px;}
QListWidget::item {padding:5px; border-radius:5px;}
QListWidget::item:selected {background:#e6e7ff; color:#37399d;}
QToolTip, QMenu, QComboBox QAbstractItemView {background:white; color:#242843;}
QMenu::item {padding:7px 18px;}
QMenu::item:selected {background:#edefff;}
QCheckBox {font-size:13px; color:#5c617b;}
QScrollBar:vertical {width:10px; border:0; background:transparent; margin:0;}
QScrollBar::handle:vertical {background:#c6c9da; border-radius:4px; min-height:29px;}
QScrollBar::handle:vertical:hover {background:#9096ad;}
QScrollBar::add-line:vertical, QScrollBar::sub-line:vertical {height:0;}
QScrollBar::add-page:vertical, QScrollBar::sub-page:vertical {background:transparent;}
"""


def button(text, action, style=""):
    item = QPushButton(text)
    item.setObjectName(style)
    item.setCursor(Qt.PointingHandCursor)
    item.clicked.connect(lambda checked=False: action())
    return item


def label(text, style=""):
    item = QLabel(text)
    item.setTextFormat(Qt.PlainText)
    item.setObjectName(style)
    return item


def line(*items, gap=8):
    row = QHBoxLayout()
    row.setSpacing(gap)
    for item in items:
        if item is None:
            row.addStretch()
        else:
            row.addWidget(item)
    return row


def column(parent, margin=18, gap=12):
    layout = QVBoxLayout(parent)
    layout.setContentsMargins(margin, margin, margin, margin)
    layout.setSpacing(gap)
    return layout


def tint(widget, over):
    widget.setProperty("over", over)
    widget.style().unpolish(widget)
    widget.style().polish(widget)


class Tile(QPushButton):
    def __init__(self, tool, app):
        super().__init__(symbol(tool), "  " + TOOLS[tool])
        self.setIconSize(QSize(35, 35))
        self.setMinimumHeight(62)
        self.setSizePolicy(QSizePolicy.Expanding, QSizePolicy.Expanding)
        self.setCursor(Qt.PointingHandCursor)
        self.setObjectName("tile")
        self.setAcceptDrops(True)
        self.app, self.tool = app, tool
        self.setContextMenuPolicy(Qt.ActionsContextMenu)
        self.pin = self.addAction("固定到常用")
        self.pin.triggered.connect(lambda: app.toggle_pin(tool))
        self.update_pin()
        self.clicked.connect(lambda: app.pick(tool))

    def update_pin(self):
        self.pin.setText("取消固定" if self.tool in self.app.pinned else "固定到常用")
        self.setToolTip(f"拖入文件或点击选择  ·  右键{self.pin.text()}")
        self.update()

    def paintEvent(self, event):
        super().paintEvent(event)
        if self.tool in self.app.pinned:
            painter = QPainter(self)
            painter.setRenderHint(QPainter.Antialiasing)
            painter.setPen(Qt.NoPen)
            painter.setBrush(self.palette().highlight())
            painter.drawEllipse(self.width() - 16, 10, 6, 6)
            painter.end()

    def dragEnterEvent(self, event):
        if dropped(event.mimeData()) and event.possibleActions() & Qt.CopyAction:
            tint(self, True)
            event.setDropAction(Qt.CopyAction)
            event.accept()

    def dragLeaveEvent(self, event):
        tint(self, False)

    def dropEvent(self, event):
        tint(self, False)
        self.app.receive_drop(event, self.tool)


class CanvasLabel(QLabel):
    def __init__(self, app):
        super().__init__()
        self.app = app
        self.anchor = None
        self.band = QRubberBand(QRubberBand.Rectangle, self)
        self.setTextFormat(Qt.PlainText)

    def paintEvent(self, event):
        # Draw just the visible part. A cached four-times full-screen pixmap
        # would consume hundreds of megabytes on high-DPI displays.
        if not self.pixmap():
            return super().paintEvent(event)
        painter = QPainter(self)
        painter.setRenderHint(QPainter.SmoothPixmapTransform)
        painter.drawPixmap(self.rect(), self.pixmap())
        painter.end()

    def mousePressEvent(self, event):
        if (
            self.app.job
            or self.app.tools.currentData() not in BOX
            or not self.pixmap()
            or event.button() != Qt.LeftButton
        ):
            return
        view = self.rect()
        pos = event.position().toPoint()
        if view.contains(pos):
            self.anchor = pos
            self.view = view
            self.band.setGeometry(QRect(pos, pos))
            self.band.show()

    def mouseMoveEvent(self, event):
        if self.anchor is not None:
            self.band.setGeometry(
                QRect(self.anchor, event.position().toPoint())
                .normalized()
                .intersected(self.view)
            )

    def mouseReleaseEvent(self, event):
        if self.anchor is None:
            return
        self.mouseMoveEvent(event)
        self.anchor = None
        rect = self.band.geometry()
        self.band.hide()
        if min(rect.width(), rect.height()) < 4:
            return
        x = (rect.left() - self.view.left()) / self.view.width()
        y = (rect.top() - self.view.top()) / self.view.height()
        self.app.add_region(
            (
                x,
                y,
                min(1, x + rect.width() / self.view.width()),
                min(1, y + rect.height() / self.view.height()),
            )
        )


class PageScroll(QScrollArea):
    def __init__(self, preview):
        super().__init__()
        self.preview = preview
        self.setFrameShape(QFrame.NoFrame)
        self.setAlignment(Qt.AlignCenter)
        self.setStyleSheet("QScrollArea {background:transparent; border:0;}")
        self.viewport().setAutoFillBackground(False)
        self.setMinimumHeight(38)
        self.last_wheel = 0
        self.fraction = 0
        self.turned = False

    def wheelEvent(self, event):
        if event.modifiers() & Qt.ControlModifier and event.angleDelta().y():
            self.preview.zoom(1 if event.angleDelta().y() > 0 else -1)
            event.accept()
        elif (
            event.modifiers() == Qt.NoModifier
            and self.preview.step == 0
            and self.preview.jump.isEnabled()
        ):
            # Accumulate partial notches. Precision trackpads deliver many
            # updates for one swipe, including momentum after finger lift.
            phase, now = event.phase(), time.monotonic()
            if phase == Qt.ScrollBegin or now - self.last_wheel > 0.4:
                self.fraction = 0
                self.turned = False
            self.last_wheel = now
            if phase in (Qt.ScrollEnd, Qt.ScrollMomentum):
                self.fraction = 0
                event.accept()
                return
            pixels = event.pixelDelta()
            delta = pixels if not pixels.isNull() else event.angleDelta()
            if abs(delta.y()) <= abs(delta.x()):
                return super().wheelEvent(event)
            if phase == Qt.NoScrollPhase:
                self.turned = False
            if not self.turned:
                step = -delta.y() / (40 if not pixels.isNull() else 120)
                if self.fraction * step < 0:
                    self.fraction = 0
                self.fraction += step
                if abs(self.fraction) >= 1:
                    self.preview.app.turn(1 if self.fraction > 0 else -1)
                    self.fraction -= int(self.fraction)
                    self.turned = True
            event.accept()
        else:
            self.fraction = 0
            super().wheelEvent(event)

    def resizeEvent(self, event):
        super().resizeEvent(event)
        QTimer.singleShot(0, self.preview.fit)


class Preview(QFrame):
    scales = (1, 1.5, 2, 3, 4)

    def __init__(self, app):
        super().__init__()
        self.app = app
        self.step = 0
        self.index = -1
        self.pixmap = None
        self.setObjectName("canvas")
        self.picture = CanvasLabel(app)
        self.picture.setAlignment(Qt.AlignCenter)
        self.picture.setWordWrap(True)
        self.scroll = PageScroll(self)
        self.scroll.setWidget(self.picture)
        self.picture.setAutoFillBackground(False)
        self.back = button("‹", lambda: app.turn(-1))
        self.forward = button("›", lambda: app.turn(1))
        self.jump = QLineEdit()
        self.jump.setFixedWidth(42)
        self.jump.setAlignment(Qt.AlignCenter)
        self.jump.setMaxLength(6)
        self.jump.setStyleSheet("padding:3px; font-size:13px;")
        self.jump.setAccessibleName("跳转页码")
        self.jump.setToolTip("输入页码后按回车  ·  Ctrl+G")
        self.jump.returnPressed.connect(self.go)
        self.jump.editingFinished.connect(self.restore_number)
        self.number = label("", "small")
        self.minus = button("−", lambda: self.zoom(-1))
        self.plus = button("+", lambda: self.zoom(1))
        self.fit_button = button("适应", lambda: self.zoom(-self.step))
        for item, name, key in (
            (self.back, "上一页", "PgUp"),
            (self.forward, "下一页", "PgDown"),
            (self.minus, "缩小", "Ctrl+-"),
            (self.plus, "放大", "Ctrl++"),
            (self.fit_button, "整页预览", "Ctrl+0"),
        ):
            item.setAccessibleName(name)
            item.setToolTip(f"{name}  ·  {key}")
            item.setStyleSheet("padding:3px 5px; font-size:13px;")
            item.setFixedWidth(50 if item is self.fit_button else 28)
            shortcut = QShortcut(QKeySequence(key), self)
            shortcut.activated.connect(item.click)
        QShortcut(QKeySequence("Ctrl+="), self).activated.connect(self.plus.click)
        QShortcut(QKeySequence("Ctrl+G"), self).activated.connect(self.focus_page)
        self.copy_image = button("", app.copy_preview_image)
        self.copy_image.setAccessibleName("复制当前页为图片")
        self.copy_image.setToolTip("复制当前预览整页为图片  ·  Ctrl+Shift+C")
        self.copy_image.setFixedSize(28, 28)
        self.copy_image.setIcon(symbol("copy-page"))
        self.copy_image.setIconSize(QSize(28, 28))
        self.copy_image.setStyleSheet("padding:0; border:0;")
        QShortcut(QKeySequence("Ctrl+Shift+C"), self).activated.connect(
            self.copy_image.click
        )
        box = column(self, 12, 8)
        box.addWidget(self.scroll, 1)
        self.transcript = QPlainTextEdit()
        self.transcript.setReadOnly(True)
        self.transcript.setStyleSheet(
            "background:white;border:1px solid #dfe1ed;border-radius:7px;padding:6px;"
        )
        self.transcript.setMaximumHeight(112)
        self.transcript.setPlaceholderText("本页没有识别到文字")
        self.transcript.hide()
        box.addWidget(self.transcript)
        box.addLayout(
            line(
                None,
                self.back,
                self.jump,
                self.number,
                self.forward,
                None,
                self.minus,
                self.fit_button,
                self.plus,
                None,
                self.copy_image,
                gap=4,
            )
        )

    def focus_page(self):
        self.jump.setFocus()
        self.jump.selectAll()

    def restore_number(self):
        self.jump.setText(str(self.index + 1) if self.index >= 0 else "")

    def go(self):
        try:
            page = int(self.jump.text()) - 1
        except ValueError:
            page = -1
        self.restore_number()
        if page >= 0:
            self.app.show_page(page)

    def draw(self, image, n=0, count=0, message=""):
        if image is None:
            self.scroll.fraction = 0
            self.scroll.turned = False
        reset = n != self.index
        self.index = n if count and image else -1
        self.pixmap = image
        self.picture.anchor = None
        self.picture.band.hide()
        self.picture.setText(message)
        if image:
            self.picture.setPixmap(image)
        self.restore_number()
        self.number.setText(f"/ {count}" if count and image else "—")
        self.jump.setEnabled(bool(image) and count > 1)
        self.enable_turns(n, count if image else 0)
        self.fit()
        if reset:
            self.scroll.verticalScrollBar().setValue(0)

    def enable_turns(self, page, count):
        self.back.setEnabled(0 < page < count)
        self.forward.setEnabled(0 <= page < count - 1)

    def zoom(self, delta):
        if not self.pixmap or self.picture.anchor is not None:
            return
        step = max(0, min(len(self.scales) - 1, self.step + delta))
        if self.step == step:
            return
        ratio = self.scales[step] / self.scales[self.step]
        self.step = step
        self.fit()
        for bar in (self.scroll.horizontalScrollBar(), self.scroll.verticalScrollBar()):
            center = bar.pageStep() / 2
            bar.setValue(round((bar.value() + center) * ratio - center))

    def match_view(self, other):
        self.step = other.step
        self.fit()
        for scrollbar in ("horizontalScrollBar", "verticalScrollBar"):
            before = getattr(other.scroll, scrollbar)()
            after = getattr(self.scroll, scrollbar)()
            fraction = (before.value() + before.pageStep() / 2) / max(
                1, before.maximum() + before.pageStep()
            )
            after.setValue(
                round(
                    fraction * (after.maximum() + after.pageStep())
                    - after.pageStep() / 2
                )
            )

    def fit(self):
        size = self.scroll.maximumViewportSize()
        if self.pixmap:
            size = (
                self.pixmap.size().scaled(size, Qt.KeepAspectRatio)
                * self.scales[self.step]
            )
        self.picture.setFixedSize(size.expandedTo(QSize(1, 1)))
        self.minus.setEnabled(bool(self.pixmap) and self.step > 0)
        self.fit_button.setEnabled(self.minus.isEnabled())
        self.plus.setEnabled(bool(self.pixmap) and self.step + 1 < len(self.scales))
        self.fit_button.setText(f"{self.scales[self.step]:g}×" if self.step else "适应")


class OutputName(QWidget):
    """Inline rename with a fixed format, shared by the card and editor."""

    def __init__(self, app):
        super().__init__()
        self.title = label("名称", "small")
        self.field = QLineEdit()
        self.field.setMinimumWidth(60)
        self.field.setStyleSheet("padding:5px 8px; font-size:13px;")
        self.field.setToolTip("可直接改名，重名自动编号  ·  Ctrl+Shift+S")
        self.field.returnPressed.connect(app.confirm)
        self.suffix = label("", "small")
        row = line(self.title, self.field, self.suffix, gap=6)
        row.setContentsMargins(0, 0, 0, 0)
        self.setLayout(row)
        self.hide()

    def suggest(self, product):
        folder = product.source.is_dir()
        self.title.setText("文件夹" if folder else "文件名")
        self.field.setAccessibleName(self.title.text())
        self.suffix.setText("" if folder else Path(product.name).suffix)
        self.field.setText(product.name.removesuffix(self.suffix.text()))
        self.field.setCursorPosition(0)

    def edit(self):
        if self.isVisible() and self.isEnabled():
            self.field.setFocus()
            self.field.selectAll()


class SaveRow(QWidget):
    def __init__(self, app):
        super().__init__()
        self.setAcceptDrops(True)
        self.app = app
        self.buttons = []
        row = line(label("保存到", "small"), gap=4)
        for i, title in enumerate(["原文件夹", "桌面", "下载", "其他…"]):
            b = button(title, partial(app.destination, i))
            b.setCheckable(True)
            b.setStyleSheet("padding:6px 8px; font-size:13px;")
            self.buttons.append(b)
            row.addWidget(b, 2 if i == 3 else 1)
        self.recent = QPushButton()
        self.recent.setIcon(symbol("history"))
        self.recent.setIconSize(QSize(28, 28))
        self.recent.setFixedSize(29, 29)
        self.recent.setCursor(Qt.PointingHandCursor)
        self.recent.setStyleSheet(
            "QPushButton {padding:0; border:0;} QPushButton::menu-indicator {width:0;}"
        )
        self.recent.setAccessibleName("最近使用的保存位置")
        self.recent.setToolTip(self.recent.accessibleName())
        self.recent.setMenu(QMenu(self.recent))
        self.recent.menu().setToolTipsVisible(True)
        self.recent.hide()
        row.addWidget(self.recent)
        row.setContentsMargins(0, 0, 0, 0)
        self.setLayout(row)

    def folder_candidate(self, event):
        if (
            not self.app.product
            or self.app.job
            or not self.app.can_choose_destination()
            or not event.possibleActions() & Qt.CopyAction
        ):
            return None
        urls = event.mimeData().urls()
        if len(urls) != 1 or not urls[0].isLocalFile() or urls[0].host():
            return None
        path = Path(urls[0].toLocalFile())
        # Let ordinary document drops bubble up to the document window.
        if not path.is_absolute() or path.suffix[1:].lower() in TYPES:
            return None
        return path

    def dragEnterEvent(self, event):
        if self.folder_candidate(event) is None:
            event.ignore()
            return
        self.buttons[-1].setText("松开选择")
        event.setDropAction(Qt.CopyAction)
        event.accept()

    def dragLeaveEvent(self, event):
        self.refresh()

    def dropEvent(self, event):
        self.refresh()
        folder = self.folder_candidate(event)
        if folder is None:
            event.ignore()
            return
        event.setDropAction(Qt.CopyAction)
        event.accept()
        root = self.app.work.root

        def validate():
            if not folder.is_dir() or folder.resolve().is_relative_to(root.resolve()):
                raise ValueError("请拖入一个可用的保存文件夹。")
            return folder

        self.app.run("folder", validate)

    def update_recent(self, folders):
        menu = self.recent.menu()
        menu.clear()
        self.recent.setVisible(bool(folders))
        if not folders:
            return
        for path in folders:
            title = str(path)
            title = menu.fontMetrics().elidedText(title, Qt.ElideMiddle, 420)
            action = menu.addAction(title.replace("&", "&&"))
            action.setToolTip(str(path))
            action.triggered.connect(
                lambda checked=False, p=path: self.app.choose_recent(p)
            )
        menu.addSeparator()
        menu.addAction("清空最近位置", self.app.clear_recent)

    def refresh(self):
        app = self.app
        original = app.original_folder()
        self.buttons[0].setEnabled(original is not None)
        self.buttons[0].setToolTip(
            str(original)
            if original is not None
            else "截图没有原文件夹，请选择其他位置"
        )
        for i, b in enumerate(self.buttons):
            b.setChecked(i == app.place)
        text = app.directory.name if app.place == 3 else "其他…"
        last = self.buttons[-1]
        last.setText(
            last.fontMetrics().elidedText(
                text or str(app.directory), Qt.ElideMiddle, 88
            )
        )
        self.setToolTip(f"{app.directory}\n可直接拖入文件夹更改保存位置")


def batch_mode(app):
    selector = Picker()
    selector.setAccessibleName("PDF 输出方式")
    selector.addItems(["合并为一份 PDF", "每个文件单独转 PDF"])
    selector.activated.connect(app.choose_batch)
    selector.hide()
    return selector


class Card(QWidget):
    def __init__(self, app):
        super().__init__(
            None, Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
        )
        self.setAttribute(Qt.WA_ShowWithoutActivating)
        self.app = app
        self.setObjectName("paper")
        self.setFixedSize(390, 492)
        box = column(self, 16, 10)
        self.heading = QPushButton()
        self.heading.setObjectName("quickTool")
        self.heading.setCursor(Qt.PointingHandCursor)
        self.heading.setToolTip("直接更换工具，不用重新拖入")
        self.choices = QMenu(self.heading)
        for key in (
            "pdf",
            "text",
            "docx",
            "xlsx",
            "pptx",
            "jpg",
            "png",
            "long",
            "compress",
            "searchable",
            "split",
        ):
            entry = self.choices.addAction(symbol(key), TOOLS[key])
            entry.setData(key)
        self.choices.triggered.connect(
            lambda action: app.change_quick_tool(action.data())
        )
        self.heading.setMenu(self.choices)
        self.name = label("", "small")
        self.batch = batch_mode(app)
        self.preview = Preview(app)
        self.output = OutputName(app)
        self.refresh = button("刷新预览", app.prepare)
        self.refresh.hide()
        self.save = SaveRow(app)
        self.confirm = button("确认导出", app.confirm, "primary")
        self.copy_page = button("复制本页", lambda: app.copy_text(current_only=True))
        self.copy_page.hide()
        self.copy = button("复制文字", app.copy_text)
        for action in (self.copy_page, self.copy):
            action.setStyleSheet("padding:7px 8px")
        self.share = button("复制文件", app.copy_result)
        self.details = button("详细编辑", app.detail)
        self.close_button = button("×", app.request_home)
        self.close_button.setToolTip("取消预览")
        self.volume = label("", "small")
        box.addLayout(line(self.heading, None, self.volume, self.close_button))
        box.addWidget(self.name)
        box.addWidget(self.batch)
        box.addWidget(self.preview, 1)
        box.addWidget(self.refresh)
        box.addWidget(self.output)
        box.addWidget(self.save)
        box.addLayout(
            line(
                self.details, self.copy_page, self.copy, self.share, self.confirm, gap=6
            )
        )

    def describe(self, text):
        self.name.setToolTip(text)
        self.name.setText(self.name.fontMetrics().elidedText(text, Qt.ElideMiddle, 350))

    def present(self):
        screen = (
            QApplication.screenAt(self.app.tray.geometry().center())
            or QApplication.primaryScreen()
        )
        area = screen.availableGeometry()
        self.setFixedHeight(min(492, max(390, area.height() - 24)))
        self.preview.transcript.setMaximumHeight(77 if self.height() < 465 else 112)
        self.move(area.right() - self.width() - 12, area.bottom() - self.height() - 12)
        self.show()
        self.raise_()

    def closeEvent(self, event):
        event.ignore()
        self.hide()


class Toolkit(QWidget):
    progress = Signal(int, int)
    rendering = Signal(int, int)
    converting = Signal(int, int, int)

    def __init__(self, preferences=None):
        super().__init__()
        self.preferences = (
            preferences
            if preferences is not None
            else QSettings("File Toolkit", "File Toolkit")
        )
        self.setObjectName("paper")
        self.setWindowTitle("File Toolkit")
        self.compact = None
        self.setMinimumSize(780, 432)
        available = self.screen().availableGeometry()
        self.resize(min(936, available.width() - 24), min(657, available.height() - 44))
        self.setAcceptDrops(True)
        self.files = []
        self.batch_choice = None
        self.place = 0
        self.recent_folders = []
        self.regions = []
        self.rotations = ()
        self.corrections = ()
        self.unsaved_proof = False
        self.corrected_key = self.preview_key = self.last_tool = None
        self.draft = None
        self.directory = Path.home()
        self.job = None
        self.work = None
        self.product = self.saved = None
        self.receipt = None
        self.quick = False
        self.page = 0
        self.turn_target = None
        self.recent_pages = {}
        self.pool = QThreadPool(self)
        self.pool.setMaxThreadCount(1)
        self.timer = QTimer(self)
        self.timer.setSingleShot(True)
        self.timer.timeout.connect(self.prepare)
        # On native Windows a height-for-width constraint from wrapped labels on
        # an inactive page can prevent the resize event that enables compact mode.
        # The stack is our only child, so size it directly to the client area.
        self.stack = QStackedWidget(self)
        self.stack.setGeometry(self.rect())
        self.progress.connect(self.recognition_progress, Qt.QueuedConnection)
        self.rendering.connect(self.page_progress, Qt.QueuedConnection)
        self.converting.connect(self.office_progress, Qt.QueuedConnection)
        self.make_home()
        self.make_editor()
        self.card = Card(self)
        self.suggestion = None
        self.output_names = {}
        self.output.field.textChanged.connect(self.card.output.field.setText)
        self.card.output.field.textChanged.connect(self.output.field.setText)
        for host in (self, self.card):
            shortcut = QShortcut(QKeySequence("Ctrl+Shift+S"), host)
            shortcut.activated.connect(host.output.edit)
        self.tray = QSystemTrayIcon(QApplication.windowIcon(), self)
        self.tray.setToolTip("File Toolkit")
        menu = QMenu(self)
        menu.addAction("查看当前任务", self.restore)
        menu.addSeparator()
        menu.addAction("粘贴并识别文字", lambda: self.paste_clipboard("text", True))
        menu.addAction("粘贴转 PDF", lambda: self.paste_clipboard("pdf", True))
        menu.addSeparator()
        menu.addAction("退出", self.quit)
        self.tray.setContextMenu(menu)
        self.tray.activated.connect(self.tray_click)
        self.wheel = Wheel(self.can_start)
        self.wheel.chosen.connect(lambda files, tool: self.start(files, tool, True))
        index = self.wheel_mode.findData(self.preferences.value("wheelMode", "hold"))
        self.wheel_mode.setCurrentIndex(max(0, index))
        self.apply_wheel()
        self.wheel_mode.currentIndexChanged.connect(self.apply_wheel)
        self.tray.show()
        for key, fn in [
            ("Ctrl+K", self.find_tool),
            ("Ctrl+O", self.pick),
            ("Ctrl+S", self.confirm),
            ("Esc", self.request_home),
        ]:
            shortcut = QShortcut(QKeySequence(key), self)
            shortcut.activated.connect(fn)

    def apply_wheel(self, index=None):
        mode = self.wheel_mode.currentData()
        if index is not None:
            self.preferences.setValue("wheelMode", mode)
        self.wheel.set_hold_enabled(mode == "hold")
        self.wheel.enable(
            mode in {"hold", "alt"}
            and sys.platform == "win32"
            and QSystemTrayIcon.isSystemTrayAvailable()
        )

    def resizeEvent(self, event):
        super().resizeEvent(event)
        if not hasattr(self, "stack"):
            return
        self.stack.setGeometry(self.rect())
        compact = self.height() < 590 or self.width() < 811
        if compact == self.compact or not hasattr(self, "tiles"):
            return
        self.compact = compact
        for i, normal, spacing in ((0, 26, 16), (1, 20, 12)):
            layout = self.stack.widget(i).layout()
            edge = 12 if compact else normal
            layout.setContentsMargins(edge, edge, edge, edge)
            layout.setSpacing(7 if compact else spacing)
        self.hero.setMinimumHeight(94 if compact else 136)
        self.grid.setSpacing(6 if compact else 10)
        for tile in self.tiles.values():
            tile.setMinimumHeight(43 if compact else 62)
            side = 29 if compact else 35
            tile.setIconSize(QSize(side, side))
            tile.setStyleSheet("padding:5px 9px;" if compact else "")
        self.preview.transcript.setMaximumHeight(78 if compact else 112)
        self.inputs.setMinimumHeight(55 if compact else 90)
        self.settings_scroll.widget().layout().setSpacing(5 if compact else 9)
        self.settings_scroll.verticalScrollBar().setValue(0)

    def make_home(self):
        home = QWidget()
        self.stack.addWidget(home)
        box = column(home, 26, 16)
        logo = label("")
        logo.setPixmap(QApplication.windowIcon().pixmap(36, 36))
        available = word_pdf.installed()
        saved = self.preferences.value("wordPDFEngine")
        self.word_engine = (
            saved
            if saved in (word_pdf.WORD, word_pdf.LIBRE)
            else (word_pdf.WORD if available else word_pdf.LIBRE)
        )
        self.word_button = QPushButton("Word 排版")
        self.word_button.setCursor(Qt.PointingHandCursor)
        menu = QMenu(self.word_button)
        choices = QActionGroup(menu)
        for name, hint in (
            (word_pdf.WORD, "核对页数" if available else "未安装"),
            (word_pdf.LIBRE, "请核对分页"),
        ):
            option = menu.addAction(f"{name} · {hint}")
            option.setCheckable(True)
            option.setChecked(name == self.word_engine)
            option.setEnabled(name != word_pdf.WORD or available)
            option.setData(name)
            choices.addAction(option)
        choices.triggered.connect(self.choose_word_engine)
        self.word_button.setMenu(menu)
        self.word_button.setToolTip("DOC 和 DOCX 转 PDF · " + self.word_engine)
        self.wheel_mode = Picker()
        self.wheel_mode.setAccessibleName("资源管理器快捷盘")
        self.wheel_mode.addItem("原地按住半秒再拖", "hold")
        self.wheel_mode.addItem("仅按 Alt 拖动", "alt")
        self.wheel_mode.addItem("仅保留托盘", "tray")
        self.wheel_mode.addItem("关闭快捷盘", "off")
        self.wheel_mode.setToolTip(
            "先按住文件再拖起。普通拖动中途停留不会弹出。开启后关闭窗口仍可使用。"
        )
        box.addLayout(
            line(
                logo,
                label("File Toolkit", "title"),
                None,
                button("粘贴  Ctrl+V", self.paste_clipboard),
                self.word_button,
                label("快捷盘", "small"),
                self.wheel_mode,
            )
        )
        self.hero = QFrame()
        self.hero.setObjectName("hero")
        self.hero.setMinimumHeight(136)
        box.addWidget(self.hero)
        hero = QHBoxLayout(self.hero)
        hero.setContentsMargins(36, 4, 36, 4)
        intro = QVBoxLayout()
        intro.setSpacing(10)
        heading = label("拖入文件", "title")
        heading.setStyleSheet("font-size:25px")
        intro.addStretch()
        intro.addWidget(heading)
        self.hint = label("也可直接拖到下方工具", "small")
        self.hint.setSizePolicy(QSizePolicy.Ignored, QSizePolicy.Preferred)
        self.hint.setWordWrap(True)
        choose = button("选择文件   Ctrl+O", self.pick, "primary")
        choose.setFixedWidth(158)
        intro.addLayout(line(choose, self.hint, gap=16))
        intro.addStretch()
        hero.addLayout(intro, 1)
        hero.addWidget(DocumentStack())
        self.hero.setToolTip(
            "支持 PDF、图片、SVG、Word、Excel 和 PowerPoint 等本地文件"
        )
        self.categories = {}
        self.search = QLineEdit()
        self.search.setPlaceholderText("搜索工具  Ctrl+K")
        self.search.setClearButtonEnabled(True)
        self.search.setMaximumWidth(190)
        row = line()
        row.setSpacing(3)
        for title in GROUPS:
            tab = button(title, partial(self.category, title), "category")
            tab.setCheckable(True)
            row.addWidget(tab)
            self.categories[title] = tab
        row.addStretch()
        self.previous_tools = button("‹", lambda: self.show_hits(self.hit_page - 1))
        self.next_tools = button("›", lambda: self.show_hits(self.hit_page + 1))
        self.match_page = label("", "small")
        for arrow, name in (
            (self.previous_tools, "上页工具"),
            (self.next_tools, "下页工具"),
        ):
            arrow.setAccessibleName(name)
            arrow.setToolTip(name)
            arrow.setFixedWidth(28)
            arrow.setStyleSheet("padding:5px;")
        row.addWidget(self.previous_tools)
        row.addWidget(self.match_page)
        row.addWidget(self.next_tools)
        row.addWidget(self.search)
        box.addLayout(row)
        self.search.textChanged.connect(self.filter)
        self.search.returnPressed.connect(self.first_hit)
        self.grid = QGridLayout()
        self.grid.setSpacing(10)
        self.pinned = pinned_tools(self.preferences)
        self.tiles = {key: Tile(key, self) for key in TOOLS}
        self.empty = label("找不到工具，试试 PDF、文字或 OCR", "small")
        self.empty.setAlignment(Qt.AlignCenter)
        box.addWidget(self.empty)
        box.addLayout(self.grid, 1)
        self.category("常用")

    def choose_word_engine(self, action):
        self.word_engine = action.data()
        self.preferences.setValue("wordPDFEngine", self.word_engine)
        self.word_button.setToolTip("DOC 和 DOCX 转 PDF · " + self.word_engine)

    def category(self, title):
        self.group = title
        self.search.clear()
        self.filter("")

    def first_hit(self):
        if self.matches:
            self.pick(self.matches[self.hit_page * 16])

    def toggle_pin(self, tool):
        if tool in self.pinned:
            self.pinned.remove(tool)
        else:
            self.pinned = [tool, *self.pinned[:15]]
        self.preferences.setValue("pinned", " ".join(self.pinned))
        for tile in self.tiles.values():
            tile.update_pin()
        if self.group == "常用" and not self.search.text().strip():
            self.filter("")

    def filter(self, query):
        query = query.strip().lower()
        for title, b in self.categories.items():
            b.setChecked(not query and title == self.group)
        keys = GROUPS[self.group].split()
        if query:
            keys = search_tools(query)
        elif self.group == "常用":
            keys = list(dict.fromkeys(self.pinned + keys))[:16]
        self.matches = keys
        self.show_hits(0)

    def show_hits(self, page):
        pages = max(1, (len(self.matches) + 15) // 16)
        self.hit_page = max(0, min(page, pages - 1))
        for item in (self.previous_tools, self.next_tools, self.match_page):
            item.setVisible(pages > 1)
        self.match_page.setText(f"{self.hit_page + 1}/{pages}")
        self.previous_tools.setEnabled(self.hit_page > 0)
        self.next_tools.setEnabled(self.hit_page + 1 < pages)
        keys = self.matches[self.hit_page * 16 :][:16]
        for tile in self.tiles.values():
            self.grid.removeWidget(tile)
            tile.hide()
        self.empty.setVisible(not keys)
        for i in range(4):
            self.grid.setRowStretch(i, 1)
            self.grid.setColumnStretch(i, 1)
        for i, key in enumerate(keys):
            tile = self.tiles[key]
            self.grid.addWidget(tile, i // 4, i % 4)
            tile.show()

    def find_tool(self):
        if self.job:
            return
        if not self.files:
            self.search.setFocus()
            self.search.selectAll()
            return
        dialog = QDialog(self)
        dialog.setWindowTitle("切换工具")
        dialog.resize(390, min(426, self.height() - 48))
        field = QLineEdit()
        field.setPlaceholderText("搜索工具，如 PDF 转 Word")
        field.setClearButtonEnabled(True)
        results = QListWidget()
        results.setIconSize(QSize(26, 26))
        empty = label("没有匹配的工具", "small")
        empty.setAlignment(Qt.AlignCenter)
        layout = column(dialog, 14, 9)
        layout.addWidget(field)
        layout.addWidget(results)
        layout.addWidget(empty, 1)

        def refresh(query):
            keys = (
                search_tools(query)
                if query.strip()
                else list(dict.fromkeys(self.pinned + list(TOOLS)))
            )
            results.clear()
            for key in keys:
                item = QListWidgetItem(self.tiles[key].icon(), TOOLS[key])
                item.setData(Qt.UserRole, key)
                results.addItem(item)
            if keys:
                results.setCurrentRow(0)
            results.setVisible(bool(keys))
            empty.setVisible(not keys)

        def step(delta):
            results.setCurrentRow(
                max(0, min(results.count() - 1, results.currentRow() + delta))
            )

        for key, delta in (("Up", -1), ("Down", 1)):
            QShortcut(QKeySequence(key), field).activated.connect(partial(step, delta))
        field.textChanged.connect(refresh)
        field.returnPressed.connect(
            lambda: dialog.accept() if results.currentItem() else None
        )
        results.itemClicked.connect(dialog.accept)
        results.itemActivated.connect(dialog.accept)
        refresh("")
        field.setFocus()
        if dialog.exec() and results.currentItem():
            tool = results.currentItem().data(Qt.UserRole)
            self.tools.setCurrentIndex(self.tools.findData(tool))
        dialog.deleteLater()

    def make_editor(self):
        editor = QWidget()
        self.stack.addWidget(editor)
        box = column(editor, 20, 12)
        self.status = label("", "info")
        self.status.setMinimumWidth(0)
        self.status.setSizePolicy(QSizePolicy.Ignored, QSizePolicy.Preferred)
        self.share = button("复制文件", self.copy_result)
        self.cancel = button("停止", self.stop_preview)
        self.cancel.hide()
        self.refresh = button("刷新预览", self.prepare)
        self.refresh.hide()
        self.output = OutputName(self)
        self.output.setMaximumWidth(355)
        back = button("‹  返回", self.request_home)
        back.setFixedWidth(88)
        top = line(
            back,
            label("File Toolkit", "title"),
            self.status,
            self.output,
            self.cancel,
            self.refresh,
            self.share,
        )
        top.setStretch(2, 1)
        self.status.setAlignment(Qt.AlignVCenter | Qt.AlignRight)
        box.addLayout(top)
        body = QHBoxLayout()
        body.setSpacing(18)
        box.addLayout(body, 1)
        left = QWidget()
        self.settings_scroll = QScrollArea()
        self.settings_scroll.setFrameShape(QFrame.NoFrame)
        self.settings_scroll.setWidgetResizable(True)
        self.settings_scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarAlwaysOff)
        self.settings_scroll.setFixedWidth(296)
        self.settings_scroll.setWidget(left)
        self.settings_scroll.viewport().setAutoFillBackground(False)
        left.setAutoFillBackground(False)
        body.addWidget(self.settings_scroll)
        settings = column(left, 0, 9)
        self.tools = Picker()
        for key, text in TOOLS.items():
            self.tools.addItem(symbol(key), text, key)
        self.locate = button("", self.find_tool)
        self.locate.setAccessibleName("搜索工具")
        self.locate.setToolTip("搜索工具  ·  Ctrl+K")
        self.locate.setIcon(self.tiles["find"].icon())
        self.locate.setIconSize(QSize(27, 27))
        self.locate.setFixedSize(35, 35)
        self.locate.setStyleSheet("padding:2px;")
        tool_row = line(self.tools, self.locate, gap=5)
        tool_row.setStretch(0, 1)
        settings.addLayout(tool_row)
        self.inputs = QListWidget()
        self.inputs.setSizePolicy(QSizePolicy.Expanding, QSizePolicy.Ignored)
        self.inputs.setMinimumHeight(90)
        self.inputs.setTextElideMode(Qt.ElideMiddle)
        settings.addWidget(self.inputs, 1)
        self.actions = QWidget()
        actions = line(
            button("添加", self.add),
            button("↑", lambda: self.shift(-1)),
            button("↓", lambda: self.shift(1)),
            button("移除", self.remove),
        )
        actions.setContentsMargins(0, 0, 0, 0)
        self.actions.setLayout(actions)
        settings.addWidget(self.actions)
        self.batch = batch_mode(self)
        self.pages = QLineEdit()
        self.pages.setPlaceholderText("全部页面，或输入 1,3-5")
        self.page_title = label("页码范围", "small")
        self.arrange = button("整理页面", lambda: arrange(self))
        self.arrange.setStyleSheet("padding:3px 8px;font-size:12px;")
        settings.addLayout(line(self.page_title, None, self.arrange))
        settings.addWidget(self.pages)
        self.variant = Picker()
        settings.addWidget(self.variant)
        self.crop = QWidget()
        group = column(self.crop, 0, 5)
        self.margins = []
        for a, b in [("左", "上"), ("右", "下")]:
            row = QHBoxLayout()
            for title in (a, b):
                amount = QSpinBox()
                amount.setRange(0, 95)
                amount.setValue(5)
                amount.setSuffix(" %")
                self.margins.append(amount)
                row.addWidget(label(title))
                row.addWidget(amount, 1)
                amount.valueChanged.connect(self.changed)
            group.addLayout(row)
        settings.addWidget(self.crop)
        self.value = QLineEdit()
        self.more = QPlainTextEdit()
        self.more.setMaximumHeight(80)
        self.browse = button("选择图片…", self.select_image)
        self.new_value = QLineEdit()
        self.new_value.setPlaceholderText("新文字或批注")
        self.force = QCheckBox("强制 OCR")
        for control in (self.value, self.more, self.browse, self.new_value, self.force):
            settings.addWidget(control)
        self.value.textChanged.connect(self.changed)
        self.new_value.textChanged.connect(self.changed)
        self.more.textChanged.connect(self.changed)
        self.force.toggled.connect(self.changed)
        self.delivery = Delivery()
        self.delivery_button = button("导出选项", self.configure_delivery)
        self.pen = button("手写签名…", self.handwrite)
        self.pen.hide()
        settings.addWidget(self.pen)
        self.undo = button("撤销框选", self.undo_region)
        self.review = button("校对", self.proofread)
        self.copy_page = button("复制本页", lambda: self.copy_text(current_only=True))
        self.copy_page.hide()
        self.copy = button("复制文字", self.copy_text)
        self.undo.hide()
        self.review.hide()
        self.copy.hide()
        self.note = label("", "small")
        self.note.setWordWrap(True)
        settings.addWidget(self.note)
        self.copy_previous = button("本次未使用上次校对 · 复制旧稿", self.copy_draft)
        self.copy_previous.setToolTip(
            "还原原件、页码、选区和识别方式可恢复。返回首页会清除校对。"
        )
        self.copy_previous.hide()
        settings.addWidget(self.copy_previous)
        self.preview = Preview(self)
        body.addWidget(self.preview, 1)
        self.save = SaveRow(self)
        self.confirm_button = button("确认导出", self.confirm, "primary")
        box.addLayout(
            line(
                self.save,
                None,
                self.undo,
                self.copy_page,
                self.copy,
                self.review,
                self.delivery_button,
                self.confirm_button,
            )
        )
        self.tools.currentIndexChanged.connect(self.tool_changed)
        self.pages.textChanged.connect(self.reset_selection)
        self.variant.currentIndexChanged.connect(self.update_fields)

    def dragEnterEvent(self, event):
        if (
            not self.job
            and dropped(event.mimeData())
            and event.possibleActions() & Qt.CopyAction
        ):
            tint(self.hero, True)
            event.setDropAction(Qt.CopyAction)
            event.accept()

    def dragLeaveEvent(self, event):
        tint(self.hero, False)

    def dropEvent(self, event):
        tint(self.hero, False)
        self.receive_drop(event)

    def receive_drop(self, event, tool=None):
        paths = dropped(event.mimeData())
        if paths and not self.job and event.possibleActions() & Qt.CopyAction:
            event.setDropAction(Qt.CopyAction)
            event.accept()
            if self.files and self.saved is None:
                self.append_files(paths)
            else:
                self.start(paths, tool or auto_tool(paths))
        else:
            event.ignore()

    def keyPressEvent(self, event):
        # Native text editors consume paste first. Only handle unclaimed events.
        if event.matches(QKeySequence.StandardKey.Paste):
            self.paste_clipboard()
            event.accept()
            return
        super().keyPressEvent(event)

    def paste_clipboard(self, tool=None, quick=False):
        self.paste_input(QApplication.clipboard().mimeData(), tool, quick)

    def paste_input(self, mime, tool=None, quick=False):
        starting = self.can_start()
        if not starting and (quick or self.job or not self.files or self.quick):
            if quick:
                self.tray.showMessage("File Toolkit", "请先完成或关闭当前任务。")
            return
        created = None
        try:
            paths = dropped(mime) if mime is not None else []
            if not paths:
                if not mime or mime.hasUrls() or not mime.hasImage():
                    raise ValueError("请先复制本地文件或截图。")
                image = mime.imageData()
                if isinstance(image, QPixmap):
                    image = image.toImage()
                if not isinstance(image, QImage) or image.isNull():
                    raise ValueError("无法读取图片，请重新截图。")
                if image.width() * image.height() > 90_000_000:
                    raise ValueError("截图过大，请缩小后重试。")
                if starting:
                    created = Workspace(word_engine=self.word_engine)
                work = created or self.work
                image_file = work.root / "剪贴板.png"
                n = 1
                while image_file.exists():
                    n += 1
                    image_file = work.root / f"剪贴板 {n}.png"
                if not image.save(str(image_file), "PNG"):
                    raise ValueError("未能准备截图，请检查磁盘空间。")
                paths = [image_file]
                tool = tool or "text"
            if starting:
                self.start(paths, tool or auto_tool(paths), quick, workspace=created)
            else:
                self.append_files(paths)
        except (OSError, ValueError) as exc:
            message = str(exc)
            if quick:
                self.tray.showMessage("File Toolkit", message)
            elif self.files:
                self.set_status(message)
            else:
                self.hint.setText(message)
        finally:
            if created and self.work is not created:
                created.close()

    def choose(self):
        mask = "文档和图片 (" + " ".join("*." + t for t in sorted(TYPES)) + ")"
        paths, _ = QFileDialog.getOpenFileNames(self, "选择文件", "", mask)
        return [Path(f) for f in paths]

    def pick(self, tool=None):
        if self.job:
            return
        if self.files and self.saved is None:
            self.add()
            return
        files = self.choose()
        if files:
            self.start(files, tool or auto_tool(files))

    def add(self):
        if not self.job:
            self.append_files(self.choose())

    def append_files(self, paths):
        if not paths or self.job:
            return
        try:
            check_paths(self.files + paths)
        except ValueError as error:
            self.set_status(str(error))
            return
        if not self.can_change_inputs():
            return
        self.files.extend(paths)
        self.sync_inputs(len(self.files) - 1)
        self.pages.clear()
        self.changed()

    def sync_inputs(self, index=0):
        self.page = 0
        self.regions.clear()
        self.rotations = ()
        self.inputs.clear()
        for f in self.files:
            self.inputs.addItem(f.name)
            self.inputs.item(self.inputs.count() - 1).setToolTip(str(f))
        self.inputs.setCurrentRow(index)
        if self.place == 0:
            self.destination(0)
        else:
            self.save.refresh()
            self.card.save.refresh()
        self.update_fields()

    def shift(self, delta):
        i = self.inputs.currentRow()
        if self.job or not 0 <= i + delta < len(self.files) or i < 0:
            return
        if not self.can_change_inputs():
            return
        self.files[i], self.files[i + delta] = self.files[i + delta], self.files[i]
        self.sync_inputs(i + delta)
        self.changed()

    def remove(self):
        i = self.inputs.currentRow()
        if self.job or i < 0:
            return
        if len(self.files) == 1:
            self.request_home()
            return
        if not self.can_change_inputs():
            return
        self.files.pop(i)
        self.pages.clear()
        self.sync_inputs(min(i, len(self.files) - 1))
        self.changed()

    def can_start(self):
        return (
            self.job is None
            and (not self.files or self.saved is not None)
            and QApplication.activeModalWidget() is None
        )

    def start(self, files, tool, quick=False, workspace=None):
        if not self.can_start():
            return
        try:
            check_paths(files)
        except ValueError as error:
            if self.files:
                self.set_status(str(error))
            else:
                self.hint.setText(str(error))
            if quick:
                self.tray.showMessage("File Toolkit", str(error))
            return
        # A fresh drop after export must never silently merge the previous job
        # or reuse its destination. Explicit "添加" still extends that job.
        if self.saved is not None:
            if not self.can_leave():
                return
            self.home()
        self.work = workspace or Workspace(word_engine=self.word_engine)
        self.hint.setText("也可直接拖到下方工具")
        self.batch_choice = None
        self.work.ocr.progress = self.progress.emit
        self.work.file_progress = self.converting.emit
        self.work.page_progress = self.rendering.emit
        self.quick = quick
        self.place = self.page = 0
        self.files = list(files)
        self.sync_inputs()
        self.tools.blockSignals(True)
        self.tools.setCurrentIndex(self.tools.findData(tool))
        self.tools.blockSignals(False)
        self.pages.clear()
        for spin in self.margins:
            spin.setValue(5)
        self.tool_changed()
        self.timer.stop()
        if quick:
            self.hide()
            self.card.heading.setText(TOOLS[tool])
            self.card.heading.setMenu(self.card.choices)
            self.card.describe(self.input_title())
            self.card.present()
        else:
            self.stack.setCurrentIndex(1)
            self.show()
        self.prepare()

    def input_title(self):
        if len(self.files) == 1:
            return self.files[0].name
        return f"{self.files[0].name} 等 {len(self.files)} 份文件"

    def change_quick_tool(self, key):
        if not self.quick or self.saved or self.job or self.regions or not self.files:
            return
        if key == self.tools.currentData() or key not in TOOLS:
            return
        self.card.heading.setText(TOOLS[key])
        self.card.describe(self.input_title())
        self.tools.setCurrentIndex(self.tools.findData(key))
        self.prepare()

    def configure_delivery(self):
        dialog = QDialog(self)
        dialog.setWindowTitle("PDF 导出选项")
        dialog.setMinimumWidth(370)
        box = column(dialog)
        preset = self.delivery
        stamp = QLineEdit(preset.watermark)
        stamp.setPlaceholderText("文字水印（可选）")
        password = QLineEdit(preset.password)
        password.setEchoMode(QLineEdit.Password)
        password.setPlaceholderText("打开密码（仅本次任务）")
        box.addWidget(stamp)
        toggles = []
        for name, state in [
            ("连续页码", preset.number),
            ("水印和页码跳过封面", preset.skip),
            ("移除文档属性", preset.clean),
            ("压缩插图", preset.optimize),
            ("转为扫描版（无法选字）", preset.flat),
        ]:
            check = QCheckBox(name)
            check.setChecked(state)
            box.addWidget(check)
            toggles.append(check)
        box.addWidget(password)

        def clear():
            for item in toggles:
                item.setChecked(False)
            stamp.clear()
            password.clear()

        box.addLayout(
            line(
                button("重置", clear),
                None,
                button("取消", dialog.reject),
                button("应用", dialog.accept, "primary"),
            )
        )
        if dialog.exec():
            self.delivery = Delivery(
                stamp.text(), *(item.isChecked() for item in toggles), password.text()
            )
            self.delivery_button.setText(
                "导出选项 ✓" if self.delivery != Delivery() else "导出选项"
            )
            self.changed()

    def handwrite(self):
        from PySide6.QtGui import QColor, QPen

        class Pad(QLabel):
            def __init__(self):
                super().__init__()
                self.setFixedSize(540, 230)
                self.setStyleSheet("background:white;border:1px solid #dfe1ed;")
                self.setCursor(Qt.CrossCursor)
                self.clear()

            def clear(self):
                self.sheet = QPixmap(self.size())
                self.sheet.fill(Qt.transparent)
                self.setPixmap(self.sheet)
                self.bounds = QRect()

            def mousePressEvent(self, event):
                self.point = event.position().toPoint()

            def mouseMoveEvent(self, event):
                if event.buttons() & Qt.LeftButton:
                    point = event.position().toPoint()
                    painter = QPainter(self.sheet)
                    painter.setRenderHint(QPainter.Antialiasing)
                    painter.setPen(
                        QPen(QColor("#152543"), 3, Qt.SolidLine, Qt.RoundCap)
                    )
                    painter.drawLine(self.point, point)
                    painter.end()
                    self.setPixmap(self.sheet)
                    self.bounds = self.bounds.united(
                        QRect(self.point, point).normalized().adjusted(-5, -5, 5, 5)
                    )
                    self.point = point

        dialog = QDialog(self)
        dialog.setWindowTitle("手写签名")
        box = column(dialog)
        pad = Pad()
        box.addWidget(pad)
        box.addLayout(
            line(
                button("重写", pad.clear),
                None,
                button("取消", dialog.reject),
                button("使用签名", dialog.accept, "primary"),
            )
        )
        if dialog.exec() and not pad.bounds.isEmpty():
            path = self.work.root / "signature.png"
            if pad.sheet.copy(pad.bounds.intersected(pad.rect())).save(str(path)):
                self.value.setText(str(path))
                self.changed()

    def tool_changed(self):
        tool = self.tools.currentData()
        keep_scope = (
            (self.corrections or self.regions)
            and self.last_tool in EDITABLE
            and tool in EDITABLE
        )
        if (
            self.last_tool
            and self.last_tool != tool
            and not self.saved
            and (
                self.rotations
                or (self.regions and not keep_scope)
                or self.custom_edits()
            )
            and not self.confirm_discard(
                "切换工具？", "切换会清除当前工具的页面调整和填写内容。"
            )
        ):
            self.tools.blockSignals(True)
            self.tools.setCurrentIndex(self.tools.findData(self.last_tool))
            self.tools.blockSignals(False)
            return
        self.delivery = Delivery()
        self.delivery_button.setText("导出选项")
        force = (
            self.variant.currentIndex() == 1
            if self.last_tool == "text"
            else self.force.isChecked()
        )
        self.last_tool = tool
        self.variant.blockSignals(True)
        self.variant.clear()
        self.variant.addItems(VARIANTS.get(tool, []))
        if keep_scope and (tool == "pptx" or (tool == "text" and force)):
            self.variant.setCurrentIndex(1)
        self.variant.blockSignals(False)
        self.variant.setVisible(tool in VARIANTS)
        if not keep_scope:
            self.regions.clear()
        self.rotations = ()
        self.value.clear()
        self.new_value.clear()
        self.more.clear()
        self.force.setChecked(bool(keep_scope and force))
        self.update_fields()

    def choose_batch(self, index):
        if self.job:
            return
        self.batch_choice = bool(index)
        self.update_fields()

    def update_fields(self):
        tool = self.tools.currentData()
        v = self.variant.currentIndex()
        can_separate = tool == "pdf" and len(self.files) > 1
        individual = self.batch_choice
        if individual is None:
            individual = all(f.suffix[1:].lower() in OFFICE | PLAIN for f in self.files)
        for control in (self.batch, self.card.batch):
            control.setVisible(can_separate)
            control.setCurrentIndex(int(can_separate and individual))
        separate = can_separate and individual
        self.arrange.setVisible(
            not separate
            and (tool in {"pdf", "extract"} or (tool == "merge" and v == 0))
        )
        self.delivery_button.setVisible(tool in ELIGIBLE)
        self.pen.setVisible(tool == "sign" and v == 3)
        self.crop.setVisible(tool == "crop" and v != 1)
        has_pages = (
            tool
            not in DIRECT
            | {
                "compare",
                "visual",
                "form",
                "outline",
            }
            and not (tool == "merge" and v in (1, 2))
            and not separate
        )
        self.pages.setVisible(has_pages)
        self.page_title.setVisible(has_pages)
        multi = tool in {"outline", "form"}
        required = tool in FIELDS and not multi
        if tool in {"split", "compress", "sheets", "mark", "sign", "assembly"}:
            required = (
                v
                in {
                    "split": (1, 4, 5, 6),
                    "compress": (4,),
                    "sheets": (2, 3, 4, 5),
                    "mark": (1, 2, 3, 4),
                    "sign": (0, 3),
                    "assembly": (1,),
                }[tool]
            )
        self.value.setVisible(required)
        self.more.setVisible(multi)
        self.value.setEchoMode(
            QLineEdit.Password if tool == "protect" else QLineEdit.Normal
        )
        self.value.setPlaceholderText(FIELDS.get(tool, ""))
        self.more.setPlaceholderText(FIELDS.get(tool, ""))
        self.new_value.setVisible(
            (tool == "find" and v in (0, 1, 3, 4, 5, 6)) or (tool == "edit" and not v)
        )
        self.browse.setVisible((tool, v) in {("mark", 4), ("sign", 3), ("edit", 1)})
        self.force.setVisible(
            tool in TEXT - {"text", "searchable"}
            and (tool, v) not in {("pptx", 0), ("docx", 1)}
        )
        note = NOTES.get(tool, "")
        self.note.setText(note)
        self.note.setVisible(bool(note))
        if tool == "edit" and v == 2:
            self.value.setPlaceholderText("要插入的文字")
        if tool == "split":
            self.value.setPlaceholderText(
                {
                    1: "每份页数",
                    4: "每份上限 KB",
                    5: "分成几份",
                    6: "分组，如 1-3;4,6",
                }.get(v, "")
            )
        self.preview.picture.setCursor(
            Qt.CrossCursor if tool in BOX else Qt.ArrowCursor
        )
        self.changed()

    def select_image(self):
        path, _ = QFileDialog.getOpenFileName(
            self, "选择图片", "", "图片 (*.png *.jpg *.jpeg *.bmp *.webp)"
        )
        if path:
            self.value.setText(path)

    def reset_selection(self):
        self.page = 0
        self.regions.clear()
        self.rotations = ()
        self.changed()

    def add_region(self, area):
        if self.job:
            return
        if self.tools.currentData() == "crop":
            prior = dict(self.regions).get(self.page)
            if not prior and (
                not self.regions and self.variant.currentIndex() in (0, 2, 3)
            ):
                a, b, c, d = [item.value() / 100 for item in self.margins]
                if self.page % 2 and self.variant.currentIndex() == 2:
                    a, c = c, a
                prior = (a, b, 1 - c, 1 - d)
            if prior:
                a, b, c, d = prior
                area = (
                    a + area[0] * (c - a),
                    b + area[1] * (d - b),
                    a + area[2] * (c - a),
                    b + area[3] * (d - b),
                )
        if self.tools.currentData() not in {"redact", "sign", "edit"}:
            self.regions = [item for item in self.regions if item[0] != self.page]
        self.regions.append((self.page, area))
        self.changed()

    def undo_region(self):
        if self.regions:
            self.regions.pop()
            self.changed()

    def copy_preview_image(self):
        product, index = self.product, self.page
        if self.job or not product or self.timer.isActive():
            return

        def image_for_paste():
            product.validate()
            # Use the page on display, including its position inside an
            # individual PDF. Never copy the scaled viewport or selection UI.
            image = product.render(index, edge=2400).convert("RGBA")
            data = image.tobytes()
            raster = QImage(
                data, image.width, image.height, image.width * 4, QImage.Format_RGBA8888
            ).copy()
            if raster.isNull():
                raise ValueError("这页无法复制，请尝试另存为图片。")
            product.validate()
            return raster

        self.run("copy", image_for_paste)

    def copy_text(self, current_only=False):
        product = self.product
        if self.job or not product or not product.proof:
            return
        index = self.page
        if current_only and not (
            0 <= index < len(product.proof) and product.proof[index].strip()
        ):
            return

        def validated_text():
            if current_only:
                text, message = product.proof[index], f"已复制第 {index + 1} 页文字"
            else:
                text = "\n\n".join(product.proof)
                message = "已复制全文" if len(product.proof) > 1 else "已复制文字"
            product.validate()
            if not text.strip():
                raise ValueError("没有可复制的文字。")
            return text, message

        self.run("copy", validated_text)

    @Slot()
    def clipboard_updated(self):
        self.copy_superseded = True

    def copy_draft(self):
        if self.corrections:
            QApplication.clipboard().setText("\n\n".join(self.corrections))
            self.set_status("已复制上次校对")

    def proofread(self):
        if not self.product or not self.product.proof:
            return
        if self.tools.currentData() in {"xlsx", "csv"} and self.preview_key:
            from table_review import review_table

            corrected = review_table(self)
            if corrected is not None:
                if corrected != self.product.proof:
                    self.corrections = corrected
                    self.corrected_key = self.preview_key
                    self.unsaved_proof = True
                    self.changed()
                return
        dialog = QDialog(self)
        dialog.setWindowTitle("校对识别结果")
        dialog.resize(680, 540)
        box = column(dialog)
        pages = list(self.product.proof)
        editable = self.preview_key is not None
        pick = Picker()
        pick.addItems([f"第 {n + 1} 页" for n in range(len(pages))])
        edit = QPlainTextEdit()
        edit.setReadOnly(not editable)
        current = min(self.page, len(pages) - 1)
        edit.setPlainText(pages[current])
        pick.setCurrentIndex(current)

        def switch(index):
            nonlocal current
            pages[current] = edit.toPlainText()
            current = index
            edit.setPlainText(pages[index])

        pick.currentIndexChanged.connect(switch)
        box.addLayout(
            line(
                pick,
                None,
                button(
                    "复制本页",
                    lambda: QApplication.clipboard().setText(edit.toPlainText()),
                ),
            )
        )
        box.addWidget(edit)
        hint = "用 Tab 分列，修改后点应用" if editable else "只读预览"
        if editable and self.corrections and self.preview_key != self.corrected_key:
            hint = "应用新修改会替换上次校对"
        box.addLayout(
            line(
                label(hint, "small"),
                None,
                button("取消", dialog.reject),
                button("应用" if editable else "完成", dialog.accept, "primary"),
            )
        )
        if dialog.exec() and editable:
            pages[current] = edit.toPlainText()
            if tuple(pages) != self.product.proof:
                self.corrections = tuple(pages)
                self.corrected_key = self.preview_key
                self.unsaved_proof = True
                self.changed()

    def changed(self):
        if not self.files:
            return
        delay = (
            750
            if any(
                field.hasFocus()
                for field in (self.value, self.new_value, self.more, self.pages)
            )
            else 350
        )
        if self.job == "build":
            # Fields stay editable. An old preview must never enable Confirm,
            # even if its completion is already queued on the GUI thread.
            if self.work.ocr.cancelled and self.rebuild_at is None:
                return
            self.rebuild_at = time.monotonic() + delay / 1000
            self.work.ocr.cancelled = True
            self.set_status("正在更新预览…")
        elif not self.job:
            self.draft = None
            self.product = self.saved = None
            self.controls()
            self.timer.start(delay)

    def prepare(self):
        if self.job or not self.files:
            return
        self.refresh.hide()
        self.card.refresh.hide()
        self.discard_after_stop = False
        self.rebuild_at = None
        self.work.ocr.cancelled = False
        self.timer.stop()
        current = self.page
        self.preview_key = None
        self.product = self.saved = self.draft = None
        tool = self.tools.currentData()
        value = (
            self.more.toPlainText()
            if not self.more.isHidden()
            else (self.value.text() if not self.value.isHidden() else "")
        )
        options = Options(
            tool,
            "" if self.pages.isHidden() else self.pages.text(),
            tuple(s.value() for s in self.margins),
            max(self.variant.currentIndex(), 0),
            value,
            self.new_value.text() if not self.new_value.isHidden() else "",
            tuple(self.regions),
            not self.force.isHidden() and self.force.isChecked(),
            rotations=self.rotations if not self.arrange.isHidden() else (),
        )
        files = list(self.files)
        work = self.work
        delivery = self.delivery
        separate = self.batch.currentIndex() == 1
        draft, draft_key = self.corrections, self.corrected_key

        def build():
            work.checkpoint()
            issue = ""
            versions = tuple(Revision.read(f) for f in files)
            key = proof_key(versions, options)
            use_draft = key is not None and key == draft_key
            try:
                if separate:
                    product = work.individual_pdfs(files, delivery)
                else:
                    product = work.build(
                        files, replace(options, proof=draft) if use_draft else options
                    )
                    if tool in ELIGIBLE:
                        product = finish(product, delivery, work.latest)
            except SourceChanged:
                raise
            except ValueError as exc:
                if tool not in BOX | {"mark", "outline", "form", "protect", "find"}:
                    raise
                issue = str(exc)
                product = work.build(files, Options("pdf", options.pages))
            work.checkpoint()
            product = replace(product, originals=versions)
            product.validate()
            index = min(current, product.count - 1)
            return (
                product,
                product.render(index),
                issue,
                index,
                key if not issue else None,
                size_summary(product, tool) if not issue else ("", ""),
            )

        self.draw(None, "正在准备预览…")
        self.run("build", build)

    def turn(self, delta):
        current = self.page if self.turn_target is None else self.turn_target
        self.show_page(current + delta)

    def show_page(self, page):
        product = self.product or self.draft
        if (
            self.job not in (None, "turn")
            or not product
            or not 0 <= page < product.count
        ):
            return
        if self.job is None and page == self.page:
            return
        # Keep one renderer and one destination, even on key auto-repeat.
        self.turn_target = page
        for preview in (self.preview, self.card.preview):
            preview.enable_turns(page, product.count)
        if self.job == "turn":
            return
        if page in self.recent_pages:
            self.turn_target = None
            self.page = page
            self.draw(self.recent_pages.pop(page))
            self.page_status()
            self.controls()
            return
        self.run("turn", lambda: (page, product.render(page)))

    def set_status(self, text):
        self.status.setToolTip(text)
        self.status.setText(text)

    def remember_page(self, index, pixmap):
        # Share the exact displayed raster with table review. Neither zoom
        # nor switching dialogs should retain another full decoded copy.
        self.recent_pages.pop(index, None)
        self.recent_pages[index] = pixmap
        while (
            len(self.recent_pages) > 6
            or sum(
                frame.width() * frame.height() for frame in self.recent_pages.values()
            )
            > 6_000_000
        ):
            del self.recent_pages[next(iter(self.recent_pages))]

    def draw(self, image, message=""):
        pixmap = pixmap_for(image)
        if image is None:
            # A new build owns a new set of renders, even with identical page numbers.
            self.recent_pages.clear()
        if pixmap:
            self.remember_page(self.page, pixmap)
        for preview in (self.preview, self.card.preview):
            show = bool(
                image
                and self.product
                and self.product.proof
                and self.tools.currentData() in TEXT | {"codes"}
            )
            preview.transcript.setVisible(show)
            preview.transcript.setPlainText(
                self.product.proof[min(self.page, len(self.product.proof) - 1)]
                if show
                else ""
            )
            preview.draw(
                pixmap,
                self.page,
                (self.product or self.draft).count if self.product or self.draft else 0,
                message,
            )

    def controls(self):
        idle = not self.job
        building = self.job == "build"
        self.card.heading.setEnabled(idle and not self.saved and not self.regions)
        for preview in (self.preview, self.card.preview):
            preview.jump.setReadOnly(not idle)
            preview.copy_image.setEnabled(idle and bool(self.product))
        self.arrange.setEnabled(idle and bool(self.product))
        self.delivery_button.setEnabled(idle)
        self.pen.setEnabled(idle)
        for control in (self.value, self.new_value, self.more, self.pages):
            control.setEnabled(idle or building)
        for control in (self.browse, self.force, self.undo):
            control.setEnabled(idle)
        self.undo.setVisible(bool(self.regions))
        self.copy_previous.setVisible(
            bool(idle and self.corrections and self.preview_key != self.corrected_key)
        )
        proof = self.product.proof if self.product else ()
        multiple = len(proof) > 1 and len(proof) == self.product.count
        self.review.setVisible(bool(proof))
        self.review.setEnabled(idle)
        for panel in (self, self.card):
            visible = bool(proof) and (panel is self or not self.saved)
            panel.copy.setVisible(visible)
            panel.copy.setText("复制全文" if multiple else "复制文字")
            panel.copy.setEnabled(idle)
            panel.copy_page.setVisible(visible and multiple)
            panel.copy_page.setEnabled(
                idle
                and multiple
                and 0 <= self.page < len(proof)
                and bool(proof[self.page].strip())
            )
        self.review.setText(
            "校对" if self.tools.currentData() in TEXT - {"searchable"} else "查看文字"
        )
        self.actions.setEnabled(idle)
        self.batch.setEnabled(idle)
        self.card.batch.setEnabled(idle and not self.saved)
        self.tools.setEnabled(idle)
        self.locate.setEnabled(idle)
        self.variant.setEnabled(idle)
        self.crop.setEnabled(idle)
        for share in (self.share, self.card.share):
            share.setVisible(bool(self.saved and self.receipt))
            share.setEnabled(idle)
            share.setText(
                "复制文件夹"
                if self.saved and self.product.source.is_dir()
                else "复制文件"
            )
        self.card.close_button.setEnabled(idle or building)
        self.card.close_button.setToolTip("停止处理" if building else "取消预览")
        self.cancel.setVisible(building)
        self.cancel.setEnabled(not (building and self.work.ocr.cancelled))
        self.card.details.setEnabled(idle)
        self.card.details.setText("完成" if self.saved else "详细编辑")
        for save in (self.save, self.card.save):
            save.setEnabled(self.can_choose_destination())
        for output in (self.output, self.card.output):
            output.setVisible(bool(self.product and not self.saved))
            output.setEnabled(idle)
        for b in (self.confirm_button, self.card.confirm):
            b.setEnabled(idle and bool(self.product))
            b.setText(
                "打开文件夹"
                if self.saved
                else ("正在导出…" if self.job == "save" else "确认导出")
            )

    def run(self, kind, function):
        self.job = kind
        if kind == "copy":
            # Observe only notifications, only while a requested copy is pending.
            self.copy_superseded = False
            QApplication.clipboard().dataChanged.connect(self.clipboard_updated)
        if kind == "build":
            self.card.volume.clear()
            self.card.volume.setToolTip("")
        self.controls()
        self.set_status(
            {
                "build": "正在准备预览…",
                "turn": "正在翻页…",
                "save": "正在导出…",
                "copy": "正在核对文件…",
                "folder": "正在检查保存位置…",
            }[kind]
        )
        self.worker = Job(function)
        self.worker.signals.done.connect(self.finished, Qt.QueuedConnection)
        self.pool.start(self.worker)

    def stale_preview(self, message):
        self.product = self.draft = self.preview_key = None
        self.card.volume.clear()
        self.set_status(message)
        self.draw(None, message)
        self.refresh.show()
        self.card.refresh.show()

    @Slot(object, object)
    def finished(self, data, error):
        kind, self.job = self.job, None
        if kind == "copy":
            QApplication.clipboard().dataChanged.disconnect(self.clipboard_updated)
        if kind == "turn":
            target, self.turn_target = self.turn_target, None
            if not error and target != data[0] and target != self.page:
                self.show_page(target)
                return
            if error or target == self.page:
                product = self.product or self.draft
                for preview in (self.preview, self.card.preview):
                    preview.enable_turns(self.page, product.count)
                if not error:
                    self.page_status()
                    self.controls()
                    return
        if self.work and self.work.ocr.cancelled:
            self.work.ocr.cancelled = False
            if self.discard_after_stop:
                self.home()
            elif self.rebuild_at is not None:
                self.timer.start(
                    max(0, round((self.rebuild_at - time.monotonic()) * 1000))
                )
                self.rebuild_at = None
                self.controls()
            else:
                self.stale_preview("已停止，调整设置或刷新预览即可继续。")
                self.controls()
            return
        if isinstance(error, SourceChanged):
            self.stale_preview(str(error))
        elif error:
            message = failure_message(error, kind)
            if kind == "build":
                self.stale_preview(message)
            else:
                self.set_status(message)
                self.card.describe(message)
            self.status.setToolTip(f"{message}\n{type(error).__name__}")
        elif kind == "folder":
            self.place, self.directory = 3, data
            self.save.refresh()
            self.card.save.refresh()
            self.page_status()
        elif kind == "copy":
            if self.copy_superseded:
                message = "剪贴板已更新，保留了新内容"
                self.set_status(message)
                self.card.describe(message)
            elif isinstance(data, QImage):
                QApplication.clipboard().setImage(data)
                self.set_status("已复制本页图片")
                self.card.describe("已复制本页图片，可直接粘贴")
            elif isinstance(data, tuple):
                text, message = data
                QApplication.clipboard().setText(text)
                self.set_status(message)
                self.card.describe(message)
            else:
                mime = QMimeData()
                mime.setUrls([QUrl.fromLocalFile(str(data))])
                QApplication.clipboard().setMimeData(mime)
                self.set_status("已复制  " + data.name)
                self.card.describe("已复制，可直接粘贴")
        elif kind == "save":
            if self.preview_key and self.corrected_key == self.preview_key:
                self.unsaved_proof = False
            self.receipt = data
            self.saved = data = self.receipt.path
            self.remember_folder(data.parent)
            self.set_status("已导出  " + data.name)
            self.card.heading.setMenu(None)
            self.card.heading.setText("已导出")
            self.card.name.setText(
                self.card.name.fontMetrics().elidedText(str(data), Qt.ElideMiddle, 350)
            )
            if self.quick:
                self.card.preview.transcript.hide()
                self.card.preview.draw(None, message="已保存到\n" + str(data.parent))
        else:
            if kind == "build":
                self.product, image, issue, self.page, self.preview_key, volume = data
                self.card.volume.setText(volume[0])
                self.card.volume.setToolTip(volume[1])
                if issue:
                    self.draft, self.product = self.product, None
                    self.draw(image)
                    self.set_status(issue)
                    self.card.name.setText(issue)
                    self.note.setText(issue)
                    self.note.show()
                    self.controls()
                    return
                self.note.setText(NOTES.get(self.tools.currentData(), ""))
                self.note.setVisible(bool(self.note.text()))
                suggestion = (
                    self.tools.currentData(),
                    self.product.name,
                    self.product.source.is_dir(),
                )
                if self.suggestion != suggestion:
                    if self.suggestion:
                        self.output_names[self.suggestion] = self.output.field.text()
                    self.suggestion = suggestion
                    self.output.suggest(self.product)
                    self.card.output.suggest(self.product)
                    if suggestion in self.output_names:
                        self.output.field.setText(self.output_names[suggestion])
            else:
                self.page, image = data
            self.draw(image)
            self.page_status()
        self.controls()

    def page_status(self):
        if self.draft:
            self.set_status(self.note.text())
        if self.product:
            title = self.input_title()
            sources = self.files
            if self.product.documents:
                n, name, page, count = self.product.document(self.page)
                sources = [self.files[n]]
                title = f"{n + 1}/{len(self.product.documents)}  {name}"
                self.note.setText("分别保存到新文件夹，遇重名自动编号。")
            mode = ""
            if self.tools.currentData() == "pdf" and any(
                path.suffix.lower() in word_pdf.EXTENSIONS for path in sources
            ):
                mode = (
                    "Microsoft Word · 已核对页数"
                    if self.work.word_engine == word_pdf.WORD
                    else "LibreOffice · 请核对分页"
                )
                title += "  ·  " + mode
            if self.product.documents:
                title += f"  ·  第 {page + 1}/{count} 页"
            if self.quick:
                self.card.describe(title)
            self.set_status(
                ("已导出  " + self.saved.name)
                if self.saved
                else title
                if self.product.documents
                else (mode + "  ·  " if mode else "") + self.card.volume.text()
            )
            if not self.saved and not self.product.documents:
                self.status.setToolTip(
                    (mode + "\n" if mode else "") + self.card.volume.toolTip()
                )

    def remember_folder(self, folder):
        # A menu shortcut, never a new default. Paths stay in this session.
        self.recent_folders = [folder] + [
            p for p in self.recent_folders if p != folder
        ][:5]
        for row in (self.save, self.card.save):
            row.update_recent(self.recent_folders)

    def clear_recent(self):
        self.recent_folders.clear()
        for row in (self.save, self.card.save):
            row.update_recent([])

    def can_choose_destination(self):
        # A build only writes to its own workspace. Snapshot the user's
        # destination later, when the preview is confirmed.
        return (
            bool(self.files) and not self.saved and self.job in (None, "build", "turn")
        )

    def choose_recent(self, folder):
        if not self.can_choose_destination() or folder not in self.recent_folders:
            return
        self.place, self.directory = 3, folder
        self.save.refresh()
        self.card.save.refresh()

    def original_folder(self):
        if self.work:
            for path in self.files:
                if not path.is_relative_to(self.work.root):
                    return path.parent
        return None

    def destination(self, i):
        if not self.can_choose_destination():
            return
        original = self.original_folder()
        if i == 0 and original is None:
            i = 2
        if i == 3:
            parent = self.card if self.quick else self
            work = self.work
            chosen = QFileDialog.getExistingDirectory(
                parent, "选择保存位置", str(self.directory)
            )
            if work is not self.work or not self.can_choose_destination():
                return
            if chosen:
                self.place, self.directory = i, Path(chosen)
        else:
            self.place = i
            if i == 0:
                self.directory = original
            else:
                kind = (
                    QStandardPaths.DesktopLocation
                    if i == 1
                    else QStandardPaths.DownloadLocation
                )
                value = QStandardPaths.writableLocation(kind)
                if value:
                    self.directory = Path(value)
                else:
                    self.place, self.directory = (
                        (0, original) if original else (3, Path.home())
                    )
        self.save.refresh()
        self.card.save.refresh()

    def confirm(self):
        if self.saved:
            self.reveal_file()
        elif self.product and not self.job and not self.timer.isActive():
            product, directory, root = self.product, self.directory, self.work.root
            text, suffix = self.output.field.text(), self.output.suffix.text()

            def save():
                if directory.resolve().is_relative_to(root.resolve()):
                    raise ValueError("此临时目录会自动清理，请换一个保存位置。")
                path = publish(
                    replace(product, name=output_name(text, suffix)), directory
                )
                return Receipt.record(path, product.source)

            self.run("save", save)

    def copy_result(self):
        if self.saved and self.receipt and not self.job:
            self.run("copy", self.receipt.reference)

    def reveal_file(self):
        if self.saved:
            folder = self.saved if self.saved.is_dir() else self.saved.parent
            QDesktopServices.openUrl(QUrl.fromLocalFile(str(folder)))

    def detail(self):
        if self.saved:
            self.request_home()
            return
        self.quick = False
        self.card.hide()
        self.stack.setCurrentIndex(1)
        self.restore()
        self.preview.match_view(self.card.preview)

    @Slot(int, int, int)
    def office_progress(self, first, last, total):
        if self.job == "build" and self.work and not self.work.ocr.cancelled:
            span = str(first) if first == last else f"{first}–{last}"
            message = f"正在转换文档  {span} / {total}"
            self.draw(None, message)
            self.set_status(message)

    @Slot(int, int)
    def page_progress(self, n, count):
        if self.job == "build" and self.work and not self.work.ocr.cancelled:
            message = f"正在处理页面  {n} / {count}"
            self.draw(None, message)
            self.set_status(message)

    @Slot(int, int)
    def recognition_progress(self, n, count):
        if self.job == "build" and self.work and not self.work.ocr.cancelled:
            self.draw(None, f"正在读取文字  {n} / {count}")
            self.set_status(f"正在读取文字  {n} / {count}")

    def stop_preview(self, discard=False):
        if self.job == "build":
            self.discard_after_stop = discard
            self.rebuild_at = None
            self.work.ocr.cancelled = True
            self.cancel.setEnabled(False)
            self.set_status("正在停止…")
            self.draw(None, "正在停止…")

    def custom_edits(self):
        return bool(
            self.more.toPlainText()
            or self.new_value.text()
            or self.delivery != Delivery()
            or (
                self.last_tool in {"edit", "sign", "mark", "protect", "form", "outline"}
                and self.value.text()
            )
        )

    def can_change_inputs(self):
        if self.saved or not (self.regions or self.rotations):
            return True
        return self.confirm_discard(
            "更改文件列表？",
            "更改后原有的框选、页序或旋转可能对应错误的页面，需要重新设置。",
        )

    def can_leave(self):
        if not self.files or not (
            self.unsaved_proof
            or (
                not self.saved
                and (self.regions or self.rotations or self.custom_edits())
            )
        ):
            return True
        return self.confirm_discard(
            "结束本次编辑？", "还有未导出的修改。结束后将清除本次修改，原文件不受影响。"
        )

    def confirm_discard(self, title, message):
        pending = self.timer.isActive()
        self.timer.stop()
        parent = self.card if self.quick else self
        prompt = QMessageBox(parent)
        prompt.setWindowTitle("File Toolkit")
        prompt.setText(title)
        prompt.setInformativeText(message)
        keep = prompt.addButton("继续编辑", QMessageBox.RejectRole)
        discard = prompt.addButton("放弃修改", QMessageBox.DestructiveRole)
        prompt.setDefaultButton(keep)
        prompt.setEscapeButton(keep)
        prompt.exec()
        allowed = prompt.clickedButton() is discard
        prompt.deleteLater()
        if pending and not allowed:
            self.timer.start(350)
        return allowed

    def request_home(self):
        if self.job == "build":
            self.stop_preview()
        elif not self.files:
            self.search.clear()
        elif not self.job and self.can_leave():
            self.home()

    def home(self):
        if self.job == "build":
            self.stop_preview(discard=True)
            return
        if self.job:
            self.set_status("任务进行中，请稍候。")
            return
        self.timer.stop()
        self.card.hide()
        self.suggestion = None
        self.output_names.clear()
        self.receipt = None
        self.output.field.clear()
        self.stack.setCurrentIndex(0)
        self.preview.step = self.card.preview.step = 0
        self.draw(None)
        self.files = []
        self.delivery = Delivery()
        self.draft = None
        self.corrections = ()
        self.unsaved_proof = False
        self.corrected_key = self.preview_key = self.last_tool = None
        self.copy_previous.hide()
        self.regions.clear()
        self.rotations = ()
        self.value.clear()
        self.more.clear()
        self.inputs.clear()
        self.product = self.saved = None
        if self.work:
            # A dismissed dialog can still be decoding a page. On Windows a
            # file open in PDFium prevents deletion of the temporary folder.
            if self.pool.activeThreadCount():
                self.pool.start(self.work.close)
            else:
                self.work.close()
            self.work = None
        if self.quick and not self.tray.isSystemTrayAvailable():
            self.show()
        self.quick = False

    def restore(self):
        if self.quick:
            self.card.present()
        else:
            self.showNormal()
            self.raise_()
            self.activateWindow()

    def tray_click(self, reason):
        if reason == QSystemTrayIcon.Trigger:
            if self.quick and self.card.isVisible():
                self.card.hide()
            else:
                self.restore()

    def quit(self):
        if self.job:
            self.restore()
            return
        if not self.can_leave():
            self.restore()
            return
        self.home()
        self.wheel.enable(False)
        self.tray.hide()
        QApplication.quit()

    def closeEvent(self, event):
        event.ignore()
        if self.job:
            self.set_status("任务进行中，请稍候。")
            return
        if (
            self.wheel_mode.currentData() != "off"
            and QSystemTrayIcon.isSystemTrayAvailable()
        ):
            if not self.can_leave():
                return
            self.home()
            self.hide()
        else:
            self.quit()


def create_app():
    app = QApplication([sys.argv[0]])
    app.setApplicationName("File Toolkit")
    app.setQuitOnLastWindowClosed(False)
    app.setStyle("Fusion")
    app.setFont(
        QFont("Microsoft YaHei UI" if sys.platform == "win32" else "PingFang SC", 10)
    )
    icon = (
        ROOT / "icon.png"
        if getattr(sys, "frozen", False)
        else ROOT.parent / "Site/media/icon.png"
    )
    app.setWindowIcon(QIcon(str(icon)))
    app.setStyleSheet(STYLE)
    return app
