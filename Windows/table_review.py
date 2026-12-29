"""Review the visible document and its editable table side by side."""

from artwork import Picker
from PySide6.QtCore import QAbstractTableModel, QModelIndex, Qt
from PySide6.QtGui import QKeySequence
from PySide6.QtWidgets import (
    QApplication,
    QDialog,
    QLabel,
    QScrollArea,
    QSplitter,
    QTableView,
)
from recognition import cell_rows, safe_cell
from rendering import PageLoader


class Cells(QAbstractTableModel):
    def __init__(self, rows, parent):
        super().__init__(parent)
        self.rows = rows or [[""]]
        self.width = max(map(len, self.rows))
        self.initial = list(self.rows)
        self.history, self.future = [], []

    @property
    def edited(self):
        return self.rows != self.initial

    def rowCount(self, parent=None):
        return 0 if parent is not None and parent.isValid() else len(self.rows)

    def columnCount(self, parent=None):
        return 0 if parent is not None and parent.isValid() else self.width

    def flags(self, index):
        return super().flags(index) | Qt.ItemIsEditable

    def headerData(self, section, orientation, role=Qt.DisplayRole):
        if role != Qt.DisplayRole:
            return None
        if orientation == Qt.Vertical:
            return str(section + 1)
        name = ""
        n = section + 1
        while n:
            n, rem = divmod(n - 1, 26)
            name = chr(65 + rem) + name
        return name

    def data(self, index, role=Qt.DisplayRole):
        if not index.isValid() or role not in (
            Qt.DisplayRole,
            Qt.EditRole,
            Qt.ToolTipRole,
        ):
            return None
        row, column = self.rows[index.row()], index.column()
        return row[column] if column < len(row) else ""

    def setData(self, index, value, role=Qt.EditRole):
        if role != Qt.EditRole or not index.isValid():
            return False
        value = str(value).replace("\t", " ").replace("\n", " ").replace("\r", " ")
        if self.data(index) == value:
            return True
        row, column = self.rows[index.row()].copy(), index.column()
        row.extend([""] * max(0, column + 1 - len(row)))
        row[column] = value
        self.replace(index.row(), row)
        return True

    def replace(self, row, values, record=True):
        if record:
            self.history.append((row, self.rows[row], values))
            self.history = self.history[-60:]
            self.future.clear()
        if len(values) > self.width:
            self.beginInsertColumns(QModelIndex(), self.width, len(values) - 1)
            self.width = len(values)
            self.endInsertColumns()
        self.rows[row] = values
        self.dataChanged.emit(self.index(row, 0), self.index(row, self.width - 1))

    def undo(self, redo=False):
        source, target = (
            (self.future, self.history) if redo else (self.history, self.future)
        )
        if source:
            row, old, new = source.pop()
            target.append((row, old, new))
            self.replace(row, new if redo else old, False)

    def shift(self, index, right):
        if not index.isValid():
            return
        row, col = index.row(), index.column()
        values = self.rows[row].copy()
        if col >= len(values):
            return
        if right and len(values) < 150:
            values.insert(col, "")
        elif not right and not values[col] and len(values) > 1:
            values.pop(col)
        else:
            return
        self.replace(row, values)

    def text(self):
        return "\n".join("\t".join(row) for row in self.rows)


class Grid(QTableView):
    def copy_cells(self, entire=False):
        model = self.model()
        ranges = self.selectionModel().selection()
        if entire:
            rows = model.rows
        elif len(ranges) == 1:
            area = ranges[0]
            rows = [
                [
                    model.data(model.index(r, c))
                    for c in range(area.left(), area.right() + 1)
                ]
                for r in range(area.top(), area.bottom() + 1)
            ]
        else:
            return
        text = "\n".join("\t".join(safe_cell(v) for v in row) for row in rows)
        if text.strip():
            QApplication.clipboard().setText(text)

    def keyPressEvent(self, event):
        if event.matches(QKeySequence.StandardKey.Copy):
            self.copy_cells()
        elif event.matches(QKeySequence.StandardKey.Undo):
            self.model().undo()
        elif event.matches(QKeySequence.StandardKey.Redo):
            self.model().undo(redo=True)
        else:
            super().keyPressEvent(event)


class Original(QScrollArea):
    def __init__(self, app):
        super().__init__()
        self.app = app
        self.image = QLabel()
        self.image.setAlignment(Qt.AlignCenter)
        self.image.setTextFormat(Qt.PlainText)
        self.setWidget(self.image)
        self.setAlignment(Qt.AlignCenter)
        self.setStyleSheet(
            "QScrollArea{background:#eef0f7; border:none; border-radius:9px;}"
        )
        self.pix = None
        self.zoom = 1
        self.loader = PageLoader(self, app.pool, app.product.render)
        self.loader.ready.connect(self.loaded)

    def page(self, index):
        self.zoom = 1
        self.loader.request(None)
        self.image.clear()
        self.pix = self.app.recent_pages.get(index)
        if self.pix:
            self.fit()
            return
        self.image.setText("正在载入原稿…")
        self.image.adjustSize()
        self.loader.request(index)

    def loaded(self, index, pix):
        self.pix = pix
        if self.pix:
            self.app.remember_page(index, pix)
            self.fit()
        else:
            self.image.setText("原稿预览不可用")
            self.image.adjustSize()

    def closeEvent(self, event):
        self.loader.request(None)
        super().closeEvent(event)

    def resizeEvent(self, event):
        super().resizeEvent(event)
        self.fit()

    def fit(self, zoom=None):
        if zoom is not None:
            self.zoom = zoom
        if self.pix:
            area = self.size() * self.zoom
            self.image.setPixmap(
                self.pix.scaled(
                    area.width() - 12,
                    area.height() - 12,
                    Qt.KeepAspectRatio,
                    Qt.SmoothTransformation,
                )
            )
            self.image.adjustSize()


def review_table(app):
    """Return the proof on cancel, None to use the plain-text fallback on very large pages."""
    from ui import button, column, label, line

    original = app.product.proof
    corrected = bool(app.corrections and app.corrected_key == app.preview_key)
    if sum(map(len, original)) > 4_000_000:
        return None
    tables = [cell_rows(body, corrected) for body in original]
    if any(len(rows) > 5000 or max(map(len, rows), default=0) > 150 for rows in tables):
        return None
    dialog = QDialog(app)
    dialog.setObjectName("paper")
    dialog.setWindowTitle("校对表格")
    dialog.resize(1000, 585)
    dialog.setMinimumSize(690, 400)
    box = column(dialog)
    picker = Picker()
    picker.setAccessibleName("校对页面")
    picker.addItems([f"第 {i + 1} 页" for i in range(len(tables))])
    picker.setCurrentIndex(min(app.page, len(tables) - 1))
    source = Original(app)
    grid = Grid()
    grid.setSelectionMode(QTableView.ContiguousSelection)
    grid.setAccessibleName("识别的表格")
    grid.setAlternatingRowColors(True)
    grid.setWordWrap(False)
    grid.setStyleSheet("""
        QTableView {border:1px solid #dfe1ed; gridline-color:#e4e6f0; background:white;
          alternate-background-color:#f8f9fc; selection-background-color:#e6e7ff; selection-color:#292b89;}
        QHeaderView::section {color:#5c617b; background:#eef0f7; border:none;
          border-right:1px solid #dfe1ed; border-bottom:1px solid #dfe1ed; padding:6px; font-size:12px;}
        QTableView::item {padding:4px;}
        QTableView QLineEdit {padding:1px; border-radius:0; border:1px solid #5356d7;}
    """)
    grid.verticalHeader().setDefaultSectionSize(34)
    models = [Cells(rows, dialog) for rows in tables]
    stats = label("", "small")
    blank = button("补空格", lambda: grid.model().shift(grid.currentIndex(), True))
    blank.setToolTip("在当前格插入空白，本行后面的内容向右移")
    left = button("左移", lambda: grid.model().shift(grid.currentIndex(), False))
    left.setToolTip("移除当前空格，本行后面的内容向左移")
    undo = button("撤销", lambda: grid.model().undo())
    undo.setToolTip("撤销本页修改  Ctrl+Z")

    def controls(*_):
        model = grid.model()
        index = grid.currentIndex()
        row = model.rows[index.row()] if index.isValid() else []
        can_shift = 0 <= index.column() < len(row)
        blank.setEnabled(can_shift and len(row) < 150)
        left.setEnabled(can_shift and not model.data(index) and len(row) > 1)
        undo.setEnabled(bool(model.history))
        stats.setText(f"{model.rowCount()} 行  ·  {model.columnCount()} 列")

    for model in models:
        model.dataChanged.connect(controls)

    def show_page(index):
        model = models[index]
        grid.setModel(model)
        for c in range(model.columnCount()):
            longest = max(
                (
                    grid.fontMetrics().horizontalAdvance(row[c][:32])
                    for row in model.rows[:80]
                    if c < len(row)
                ),
                default=0,
            )
            grid.setColumnWidth(c, min(240, max(97, longest + 28)))
        grid.selectionModel().currentChanged.connect(controls)
        grid.setCurrentIndex(model.index(0, 0))
        controls()
        source.page(index)

    box.addLayout(
        line(
            picker,
            button("适合窗口", lambda: source.fit(1)),
            button("放大原稿", lambda: source.fit(min(4, source.zoom + 1))),
            None,
            blank,
            left,
            undo,
            stats,
        )
    )
    split = QSplitter()
    split.addWidget(source)
    split.addWidget(grid)
    split.setSizes([445, 530])
    split.setChildrenCollapsible(False)
    split.setHandleWidth(9)
    box.addWidget(split, 1)
    picker.currentIndexChanged.connect(show_page)
    show_page(picker.currentIndex())
    hint = "双击改单元格，Tab 移到下一格"
    if app.corrections and not corrected:
        hint = "应用新修改会替换上次校对"
    box.addLayout(
        line(
            label(hint, "small"),
            None,
            button("复制表格", lambda: grid.copy_cells(entire=True)),
            button("取消", dialog.reject),
            button("应用", dialog.accept, "primary"),
        )
    )
    try:
        if dialog.exec() and any(model.edited for model in models):
            return tuple(model.text() for model in models)
        return original
    finally:
        source.loader.request(None)
        dialog.deleteLater()
