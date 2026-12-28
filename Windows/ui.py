from pathlib import Path
import sys
from functools import partial

from PySide6.QtCore import (QObject, Qt, QSize, QStandardPaths, QThreadPool, QRunnable, Signal,
                            Slot, QTimer, QUrl)
from PySide6.QtGui import (QColor, QDesktopServices, QFont, QIcon, QImage, QPainter,
                           QPixmap, QShortcut, QKeySequence)
from PySide6.QtSvg import QSvgRenderer
from PySide6.QtWidgets import (QApplication, QCheckBox, QComboBox, QFileDialog, QFrame, QGridLayout,
                               QHBoxLayout, QLabel, QLineEdit, QListWidget, QMenu, QPushButton,
                               QSizePolicy, QSpinBox, QStackedWidget, QSystemTrayIcon, QVBoxLayout,
                               QWidget)

from engine import ROOT, TOOLS, TYPES, Options, Workspace, check_files, publish
from quickwheel import Wheel, auto_tool, dropped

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
QFrame#hero {border:1px dashed #b3b7eb; border-radius:16px; background:#f6f7ff;}
QFrame#hero[over="true"] {background:#e7e9ff; border-color:#5254d3;}
QFrame#canvas {background:#eef0f7; border-radius:13px;}
QLineEdit, QSpinBox, QListWidget, QComboBox {border:1px solid #dfe1ed;
    border-radius:7px; background:#fff; padding:6px; selection-background-color:#5356d7; }
QListWidget::item {padding:5px; border-radius:5px;}
QListWidget::item:selected {background:#e6e7ff; color:#37399d;}
QToolTip, QMenu, QComboBox QAbstractItemView {background:white; color:#242843;}
QMenu::item {padding:7px 18px;}
QMenu::item:selected {background:#edefff;}
QCheckBox {font-size:13px; color:#5c617b;}
"""

PATHS = [
    "M5 3h9l5 5v13H5z M14 3v6h5 M9 15h6 M12 12v6",
    "M8 3h12v14H8z M4 7v14h12 M11 8h6 M11 12h4",
    "M6 3v15h15 M3 6h15v15 M13 11l7-7",
    "M3 4h18v6H3z M3 14h18v6H3z",
    "M3 4h6v16H3z M15 4h6v16h-6z M12 3v3 M12 10v4 M12 18v3",
    "M4 10a8 8 0 1 1 1 7 M4 4v6h6 M9 10h6v6H9z",
    "M4 4h6v6H4z M14 4h6v6h-6z M4 14h6v6H4z M14 14h6v6h-6z",
    "M4 4l6 6 M5 10h5V5 M20 20l-6-6 M14 19v-5h5 M4 17v3h3 M17 4h3v3",
    "M3 4h18v16H3z M4 17l5-5 4 4 3-3 5 5 M15 8h1",
    "M4 5h16v14H4z M5 18l6-7 4 5 2-2 3 4 M15 9h1",
    "M6 3h12v18H6z M9 8l3-3 3 3 M9 16l3 3 3-3 M12 6v12",
    "M4 8V4h16v4 M12 5v15 M8 20h8",
    "M12 3a9 9 0 1 1 0 18 9 9 0 1 1 0-18 M12 3v18 M15 5v14 M18 8v8",
    "M5 3h10v7 M5 3v18h10v-7 M10 12h11 M18 9l3 3-3 3",
    "M7 20V4 M3 8l4-4 4 4 M17 4v16 M13 16l4 4 4-4",
    "M4 7h16 M6 7l1 14h10l1-14 M9 7V4h6v3 M10 11v6 M14 11v6",
]
COLORS = ["#d74752","#5355ce","#df762b","#118c84","#5770de","#9756cf","#087f72","#d65454",
          "#21815f","#437aca","#9b52bd","#5256bf","#717995","#266ccb","#d06a27","#20836f"]


def symbol(i):
    color = COLORS[i]
    xml = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 36 36">
    <rect width="36" height="36" rx="10" fill="{color}" fill-opacity=".10"/>
    <path transform="translate(6 6)" d="{PATHS[i]}" fill="none" stroke="{color}"
          stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></svg>'''
    pix = QPixmap(108, 108)
    pix.fill(Qt.transparent)
    painter = QPainter(pix)
    QSvgRenderer(xml.encode()).render(painter)
    painter.end()
    return QIcon(pix)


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
    def __init__(self, tool, index, app):
        super().__init__(symbol(index), "  " + TOOLS[tool])
        self.setIconSize(QSize(35, 35))
        self.setMinimumHeight(62)
        self.setSizePolicy(QSizePolicy.Expanding, QSizePolicy.Expanding)
        self.setCursor(Qt.PointingHandCursor)
        self.setObjectName("tile")
        self.setAcceptDrops(True)
        self.app, self.tool = app, tool
        self.clicked.connect(lambda: app.pick(tool))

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


class JobSignal(QObject):
    done = Signal(object, str)


class Job(QRunnable):
    def __init__(self, fn):
        super().__init__()
        self.fn = fn
        self.signals = JobSignal()

    def run(self):
        try:
            data = self.fn()
        except Exception as exc:
            self.signals.done.emit(None, str(exc)[:300] or type(exc).__name__)
        else:
            self.signals.done.emit(data, "")


class Preview(QFrame):
    def __init__(self, app):
        super().__init__()
        self.setObjectName("canvas")
        self.picture = label("")
        self.picture.setAlignment(Qt.AlignCenter)
        self.picture.setWordWrap(True)
        self.picture.setSizePolicy(QSizePolicy.Ignored, QSizePolicy.Ignored)
        self.back = button("‹", lambda: app.turn(-1))
        self.forward = button("›", lambda: app.turn(1))
        self.back.setAccessibleName("上一页")
        self.forward.setAccessibleName("下一页")
        self.number = label("", "small")
        box = column(self, 12, 8)
        box.addWidget(self.picture, 1)
        box.addLayout(line(None, self.back, self.number, self.forward, None))
        self.pixmap = None

    def draw(self, image, n=0, count=0, message=""):
        self.pixmap = image
        self.picture.setText(message)
        self.number.setText(f"{n+1} / {count}" if count else "—")
        self.back.setEnabled(n > 0)
        self.forward.setEnabled(n + 1 < count)
        self.fit()

    def fit(self):
        if self.pixmap and not self.picture.size().isEmpty():
            self.picture.setPixmap(self.pixmap.scaled(self.picture.size(), Qt.KeepAspectRatio, Qt.SmoothTransformation))

    def resizeEvent(self, event):
        super().resizeEvent(event)
        QTimer.singleShot(0, self.fit)


class SaveRow(QWidget):
    def __init__(self, app):
        super().__init__()
        self.app = app
        self.buttons = []
        row = line(label("保存到", "small"), gap=4)
        for i, title in enumerate(["原文件夹", "桌面", "下载", "其他…"]):
            b = button(title, partial(app.destination, i))
            b.setCheckable(True)
            b.setStyleSheet("padding:6px 8px; font-size:13px;")
            self.buttons.append(b)
            row.addWidget(b, 2 if i == 3 else 1)
        row.setContentsMargins(0, 0, 0, 0)
        self.setLayout(row)

    def refresh(self):
        app = self.app
        for i, b in enumerate(self.buttons):
            b.setChecked(i == app.place)
        text = app.directory.name if app.place == 3 else "其他…"
        last = self.buttons[-1]
        last.setText(last.fontMetrics().elidedText(text or str(app.directory), Qt.ElideMiddle, 88))
        self.setToolTip(str(app.directory))


class Card(QWidget):
    def __init__(self, app):
        super().__init__(None, Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint)
        self.setAttribute(Qt.WA_ShowWithoutActivating)
        self.app = app
        self.setObjectName("paper")
        self.setFixedSize(390, 492)
        box = column(self, 16, 10)
        self.heading = label("", "title")
        self.name = label("", "small")
        self.preview = Preview(app)
        self.save = SaveRow(app)
        self.confirm = button("确认导出", app.confirm, "primary")
        self.details = button("详细编辑", app.detail)
        self.close_button = button("×", app.home)
        self.close_button.setToolTip("取消预览")
        box.addLayout(line(self.heading, None, self.close_button))
        box.addWidget(self.name)
        box.addWidget(self.preview, 1)
        box.addWidget(self.save)
        box.addLayout(line(self.details, self.confirm))

    def present(self):
        screen = QApplication.screenAt(self.app.tray.geometry().center()) or QApplication.primaryScreen()
        area = screen.availableGeometry()
        self.move(area.right()-self.width()-12, area.bottom()-self.height()-12)
        self.show()
        self.raise_()

    def closeEvent(self, event):
        event.ignore()
        self.hide()


VARIANTS = {"rotate": ["向右 90°", "旋转 180°", "向左 90°"],
            "join": ["纵向拼接", "横向拼接"], "grid": ["每张 2 页", "每张 4 页", "每张 6 页"],
            "compress": ["标准", "小文件", "高清"], "gray": ["标准", "小文件", "高清"],
            "png": ["标准 · 2200 px", "高清 · 3400 px", "小图 · 1400 px"]}
VARIANTS["jpg"] = VARIANTS["png"]


class Toolkit(QWidget):
    def __init__(self):
        super().__init__()
        self.setObjectName("paper")
        self.setWindowTitle("File Toolkit")
        self.setMinimumSize(830, 598)
        self.resize(936, 657)
        self.setAcceptDrops(True)
        self.files = []
        self.place = 0
        self.directory = Path.home()
        self.job = None
        self.work = None
        self.product = self.saved = None
        self.quick = False
        self.page = 0
        self.pool = QThreadPool(self)
        self.pool.setMaxThreadCount(1)
        self.timer = QTimer(self)
        self.timer.setSingleShot(True)
        self.timer.timeout.connect(self.prepare)
        self.stack = QStackedWidget()
        column(self, 0, 0).addWidget(self.stack)
        self.make_home()
        self.make_editor()
        self.card = Card(self)
        self.tray = QSystemTrayIcon(QApplication.windowIcon(), self)
        self.tray.setToolTip("File Toolkit")
        menu = QMenu(self)
        menu.addAction("查看当前任务", self.restore)
        menu.addAction("退出", self.quit)
        self.tray.setContextMenu(menu)
        self.tray.activated.connect(self.tray_click)
        self.wheel = Wheel(lambda: not self.files and self.job is None)
        self.wheel.chosen.connect(lambda files, tool: self.start(files, tool, True))
        self.wheel_check.toggled.connect(self.wheel.enable)
        self.wheel_check.setChecked(sys.platform == "win32" and QSystemTrayIcon.isSystemTrayAvailable())
        self.tray.show()
        for key, fn in [("Ctrl+O", self.pick), ("Ctrl+S", self.confirm), ("Esc", self.home)]:
            shortcut = QShortcut(QKeySequence(key), self)
            shortcut.activated.connect(fn)

    def make_home(self):
        home = QWidget()
        self.stack.addWidget(home)
        box = column(home, 26, 16)
        logo = label("")
        logo.setPixmap(QApplication.windowIcon().pixmap(36, 36))
        self.wheel_check = QCheckBox("资源管理器快捷盘")
        self.wheel_check.setToolTip("拖起文件停半秒，或按住 Alt 拖动。关闭窗口后仍可使用。")
        box.addLayout(line(logo, label("File Toolkit", "title"), None, self.wheel_check))
        self.hero = QFrame()
        self.hero.setObjectName("hero")
        self.hero.setMinimumHeight(124)
        box.addWidget(self.hero)
        hero = column(self.hero, 16, 10)
        heading = label("拖入文件", "title")
        heading.setStyleSheet("font-size:25px")
        hero.addLayout(line(None, heading, button("选择文件", self.pick, "primary"), None, gap=18))
        self.hint = label("PDF、图片、Word、Excel、PPT   ·   也可以直接拖到下方工具", "small")
        self.hint.setAlignment(Qt.AlignCenter)
        hero.addWidget(self.hint)
        box.addLayout(line(label("文档工具", "title"), None, label("本地处理   ·   保留原件", "small")))
        grid = QGridLayout()
        grid.setSpacing(11)
        self.tiles = {}
        for i, tool in enumerate(TOOLS):
            self.tiles[tool] = Tile(tool, i, self)
            grid.addWidget(self.tiles[tool], i//4, i%4)
        box.addLayout(grid, 1)

    def make_editor(self):
        editor = QWidget()
        self.stack.addWidget(editor)
        box = column(editor, 20, 12)
        self.status = label("", "info")
        self.status.setMinimumWidth(0)
        self.status.setSizePolicy(QSizePolicy.Ignored, QSizePolicy.Preferred)
        self.reveal = button("打开文件夹", self.reveal_file)
        back = button("‹  返回", self.home)
        back.setFixedWidth(88)
        top = line(back, label("File Toolkit", "title"), self.status, self.reveal)
        top.setStretch(2, 1)
        self.status.setAlignment(Qt.AlignVCenter | Qt.AlignRight)
        box.addLayout(top)
        body = QHBoxLayout()
        body.setSpacing(18)
        box.addLayout(body, 1)
        left = QWidget()
        left.setFixedWidth(284)
        body.addWidget(left)
        settings = column(left, 0, 9)
        self.tools = QComboBox()
        for i, (key, text) in enumerate(TOOLS.items()):
            self.tools.addItem(symbol(i), text, key)
        settings.addWidget(self.tools)
        self.inputs = QListWidget()
        self.inputs.setMinimumHeight(90)
        self.inputs.setTextElideMode(Qt.ElideMiddle)
        settings.addWidget(self.inputs, 1)
        self.actions = QWidget()
        actions = line(button("添加", self.add), button("↑", lambda: self.shift(-1)),
                       button("↓", lambda: self.shift(1)), button("移除", self.remove))
        actions.setContentsMargins(0, 0, 0, 0)
        self.actions.setLayout(actions)
        settings.addWidget(self.actions)
        self.pages = QLineEdit()
        self.pages.setPlaceholderText("全部页面，或输入 1,3-5")
        settings.addWidget(label("页码范围", "small"))
        settings.addWidget(self.pages)
        self.variant = QComboBox()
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
        self.note = label("", "small")
        self.note.setWordWrap(True)
        settings.addWidget(self.note)
        self.preview = Preview(self)
        body.addWidget(self.preview, 1)
        self.save = SaveRow(self)
        self.confirm_button = button("确认导出", self.confirm, "primary")
        box.addLayout(line(self.save, None, self.confirm_button))
        self.tools.currentIndexChanged.connect(self.tool_changed)
        self.pages.textChanged.connect(self.changed)
        self.variant.currentIndexChanged.connect(self.changed)

    def dragEnterEvent(self, event):
        if not self.job and dropped(event.mimeData()) and event.possibleActions() & Qt.CopyAction:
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
            if self.files:
                self.append_files(paths)
            else:
                self.start(paths, tool or auto_tool(paths))
        else:
            event.ignore()

    def choose(self):
        mask = "文档和图片 (" + " ".join("*."+t for t in sorted(TYPES)) + ")"
        paths, _ = QFileDialog.getOpenFileNames(self, "选择文件", "", mask)
        return [Path(f) for f in paths]

    def pick(self, tool=None):
        if self.job:
            return
        if self.files:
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
            check_files(self.files + paths)
        except ValueError as error:
            self.set_status(str(error))
            return
        self.files.extend(paths)
        self.sync_inputs(len(self.files)-1)
        self.pages.clear()
        self.changed()

    def sync_inputs(self, index=0):
        self.inputs.clear()
        for f in self.files:
            self.inputs.addItem(f.name)
            self.inputs.item(self.inputs.count()-1).setToolTip(str(f))
        self.inputs.setCurrentRow(index)
        if self.place == 0:
            self.destination(0)

    def shift(self, delta):
        i = self.inputs.currentRow()
        if self.job or not 0 <= i+delta < len(self.files) or i < 0:
            return
        self.files[i], self.files[i+delta] = self.files[i+delta], self.files[i]
        self.sync_inputs(i+delta)
        self.changed()

    def remove(self):
        i = self.inputs.currentRow()
        if self.job or i < 0:
            return
        self.files.pop(i)
        if not self.files:
            self.home()
            return
        self.pages.clear()
        self.sync_inputs(min(i, len(self.files)-1))
        self.changed()

    def start(self, files, tool, quick=False):
        if self.job or self.files:
            return
        try:
            check_files(files)
        except ValueError as error:
            self.hint.setText(str(error))
            if quick:
                self.tray.showMessage("File Toolkit", str(error))
            return
        self.work = Workspace()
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
            name = files[0].name
            if len(files) > 1:
                name += f" 等 {len(files)} 份文件"
            self.card.name.setText(self.card.name.fontMetrics().elidedText(name, Qt.ElideMiddle, 350))
            self.card.present()
        else:
            self.stack.setCurrentIndex(1)
            self.show()
        self.prepare()

    def tool_changed(self):
        tool = self.tools.currentData()
        self.variant.blockSignals(True)
        self.variant.clear()
        self.variant.addItems(VARIANTS.get(tool, []))
        self.variant.blockSignals(False)
        self.variant.setVisible(tool in VARIANTS)
        self.crop.setVisible(tool == "crop")
        note = {"crop": "调整四边的可见范围，原内容仍保留。", "compress": "压缩有效时页面转为图片，文字不可选。",
                "gray": "页面转为灰度图片，文字不可选。", "text": "预览原稿，导出已有文字层。", "split": "每页一份 PDF。",
                "extract": "输入页码即可按指定顺序提取。", "clean": "移除文档和页面元数据，不用于隐私遮盖。",
                "pdf": "多份文件按列表顺序合为一份 PDF。"}.get(tool, "")
        self.note.setText(note)
        self.note.setVisible(bool(note))
        self.changed()

    def changed(self):
        if self.files and not self.job:
            self.product = self.saved = None
            self.controls()
            self.timer.start(420)

    def prepare(self):
        if self.job or not self.files:
            return
        self.timer.stop()
        self.page = 0
        self.product = self.saved = None
        options = Options(self.tools.currentData(), self.pages.text(),
                          tuple(s.value() for s in self.margins), max(self.variant.currentIndex(), 0))
        files = list(self.files)
        work = self.work

        def build():
            product = work.build(files, options)
            return product, product.render(0)

        self.draw(None, "正在准备预览…")
        self.run("build", build)

    def turn(self, delta):
        product = self.product
        page = self.page + delta
        if self.job or not product or not 0 <= page < product.count:
            return
        self.run("turn", lambda: (page, product.render(page)))

    def set_status(self, text):
        self.status.setToolTip(text)
        self.status.setText(text)

    def draw(self, image, message=""):
        pixmap = None
        if image is not None:
            data = image.tobytes()
            pixmap = QPixmap.fromImage(QImage(data, image.width, image.height, image.width*3, QImage.Format_RGB888))
        for preview in (self.preview, self.card.preview):
            preview.draw(pixmap, self.page, self.product.count if self.product else 0, message)

    def controls(self):
        idle = not self.job
        self.actions.setEnabled(idle)
        self.tools.setEnabled(idle)
        self.variant.setEnabled(idle)
        self.pages.setEnabled(idle)
        self.crop.setEnabled(idle)
        self.reveal.setVisible(bool(self.saved))
        self.card.close_button.setEnabled(idle)
        self.card.details.setEnabled(idle)
        self.card.details.setText("完成" if self.saved else "详细编辑")
        for save in (self.save, self.card.save):
            save.setEnabled(idle and not self.saved)
        for b in (self.confirm_button, self.card.confirm):
            b.setEnabled(idle and bool(self.product))
            b.setText("打开文件夹" if self.saved else ("正在导出…" if self.job == "save" else "确认导出"))

    def run(self, kind, function):
        self.job = kind
        self.controls()
        self.set_status({"build": "正在准备预览…", "turn": "正在翻页…", "save": "正在导出…"}[kind])
        self.worker = Job(function)
        self.worker.signals.done.connect(self.finished, Qt.QueuedConnection)
        self.pool.start(self.worker)

    @Slot(object, str)
    def finished(self, data, error):
        kind, self.job = self.job, None
        if error:
            self.set_status(error)
            if kind == "build":
                self.product = None
            if kind != "turn":
                self.draw(None, error)
        elif kind == "save":
            self.saved = data
            self.set_status("已导出  " + data.name)
            self.card.heading.setText("已导出")
            self.card.name.setText(self.card.name.fontMetrics().elidedText(str(data), Qt.ElideMiddle, 350))
            if self.quick:
                self.card.preview.draw(None, message="已保存到\n" + str(data.parent))
        else:
            if kind == "build":
                self.product, image = data
            else:
                self.page, image = data
            self.draw(image)
            self.set_status(("已导出  " + self.saved.name) if self.saved else self.product.name)
        self.controls()

    def destination(self, i):
        if not self.files or self.job:
            return
        if i == 3:
            parent = self.card if self.quick else self
            chosen = QFileDialog.getExistingDirectory(parent, "选择保存位置", str(self.directory))
            if chosen:
                self.place, self.directory = i, Path(chosen)
        else:
            self.place = i
            if i == 0:
                self.directory = self.files[0].parent
            else:
                kind = QStandardPaths.DesktopLocation if i == 1 else QStandardPaths.DownloadLocation
                value = QStandardPaths.writableLocation(kind)
                if value:
                    self.directory = Path(value)
                else:
                    self.place, self.directory = 0, self.files[0].parent
        self.save.refresh()
        self.card.save.refresh()

    def confirm(self):
        if self.saved:
            self.reveal_file()
        elif self.product and not self.job and not self.timer.isActive():
            product, directory = self.product, self.directory
            self.run("save", lambda: publish(product, directory))

    def reveal_file(self):
        if self.saved:
            folder = self.saved if self.saved.is_dir() else self.saved.parent
            QDesktopServices.openUrl(QUrl.fromLocalFile(str(folder)))

    def detail(self):
        if self.saved:
            self.home()
            return
        self.quick = False
        self.card.hide()
        self.stack.setCurrentIndex(1)
        self.restore()

    def home(self):
        if self.job:
            self.set_status("任务进行中，请稍候。")
            return
        self.timer.stop()
        self.card.hide()
        self.stack.setCurrentIndex(0)
        self.draw(None)
        self.files = []
        self.inputs.clear()
        self.product = self.saved = None
        if self.work:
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
        self.home()
        self.wheel.enable(False)
        self.tray.hide()
        QApplication.quit()

    def closeEvent(self, event):
        event.ignore()
        if self.job:
            self.set_status("任务进行中，请稍候。")
            return
        if self.wheel_check.isChecked() and QSystemTrayIcon.isSystemTrayAvailable():
            self.home()
            self.hide()
        else:
            self.quit()


def create_app():
    app = QApplication([sys.argv[0]])
    app.setApplicationName("File Toolkit")
    app.setQuitOnLastWindowClosed(False)
    app.setStyle("Fusion")
    app.setFont(QFont("Microsoft YaHei UI" if sys.platform == "win32" else "PingFang SC", 10))
    icon = ROOT / "icon.png" if getattr(sys, "frozen", False) else ROOT.parent / "Site/media/icon.png"
    app.setWindowIcon(QIcon(str(icon)))
    app.setStyleSheet(STYLE)
    return app
