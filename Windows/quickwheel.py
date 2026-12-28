"""Explorer shortcut wheel. Only a native drop supplies file paths."""

import ctypes
import math
from pathlib import Path
import sys
import time

from PySide6.QtCore import QPoint, QRectF, Qt, QTimer, Signal
from PySide6.QtGui import QColor, QCursor, QPainter, QPen
from PySide6.QtWidgets import QApplication, QWidget

from engine import IMAGES, OFFICE, TYPES

RING = ["pdf", "merge", "crop", "join", "split", "png", "compress", "text"]
NAMES = ["转 PDF", "合并", "裁剪", "拼接", "拆分", "转图片", "压缩", "OCR"]


def dropped(mime):
    if not mime.hasUrls() or not 1 <= len(mime.urls()) <= 200:
        return []
    result = []
    for url in mime.urls():
        path = Path(url.toLocalFile())
        if not url.isLocalFile() or url.host() or path.suffix[1:].lower() not in TYPES:
            return []
        result.append(path)
    return result


def auto_tool(files):
    types = {f.suffix[1:].lower() for f in files}
    return (
        "pdf" if types <= IMAGES or (len(files) == 1 and types <= OFFICE) else "merge"
    )


def sector(x, y):
    if not 49 <= math.hypot(x, y) <= 158:
        return None
    return math.floor(math.atan2(x, -y) * 4 / math.pi + 0.5) % 8


class Wheel(QWidget):
    chosen = Signal(object, str)

    def __init__(self, available):
        super().__init__(
            None,
            Qt.Tool
            | Qt.FramelessWindowHint
            | Qt.WindowStaysOnTopHint
            | Qt.WindowDoesNotAcceptFocus,
        )
        self.setAttribute(Qt.WA_TranslucentBackground)
        self.setAttribute(Qt.WA_ShowWithoutActivating)
        self.setAcceptDrops(True)
        self.setFixedSize(324, 324)
        self.available = available
        self.armed = False
        self.pressed = False
        self.selected = None
        self.start = None
        self.timer = QTimer(self)
        self.timer.timeout.connect(self.poll)
        if sys.platform == "win32":
            self.user = ctypes.windll.user32
            self.user.GetForegroundWindow.restype = ctypes.c_void_p
            self.user.GetClassNameW.argtypes = (
                ctypes.c_void_p,
                ctypes.c_wchar_p,
                ctypes.c_int,
            )

    def enable(self, on):
        if on and sys.platform == "win32":
            self.timer.start(35)
        else:
            self.timer.stop()
            self.dismiss()
            self.pressed = False

    def dismiss(self):
        self.hide()
        self.start = None
        self.selected = None
        self.armed = False

    def poll(self):
        now = time.monotonic()
        if not self.user.GetAsyncKeyState(1) & 0x8000:
            self.pressed = False
            if self.isVisible():
                # OLE can dispatch Drop after the physical release.
                QTimer.singleShot(240, self.after_release)
            self.start = None
            return
        pos = QCursor.pos()
        if not self.pressed:
            self.pressed = True
            if not self.available():
                return
            name = ctypes.create_unicode_buffer(128)
            self.user.GetClassNameW(self.user.GetForegroundWindow(), name, len(name))
            if name.value not in {
                "CabinetWClass",
                "ExploreWClass",
                "Progman",
                "WorkerW",
            }:
                return
            self.start = self.anchor = pos
            self.since = now
            return
        if self.isVisible():
            if (
                not self.rect()
                .adjusted(-14, -14, 14, 14)
                .contains(self.mapFromGlobal(pos))
            ):
                self.dismiss()
            return
        if (
            self.start is None
            or not self.available()
            or (pos - self.start).manhattanLength() < 12
        ):
            return
        if (pos - self.anchor).manhattanLength() > 6:
            self.anchor, self.since = pos, now
        if now - self.since < 0.48 and not self.user.GetAsyncKeyState(0x12) & 0x8000:
            return
        screen = QApplication.screenAt(pos)
        if not screen:
            return
        area = screen.availableGeometry()
        center = QPoint(
            min(max(pos.x(), area.left() + 162), area.right() - 162),
            min(max(pos.y(), area.top() + 162), area.bottom() - 162),
        )
        self.move(center - QPoint(162, 162))
        self.origin = pos - self.pos()
        self.armed = False
        self.selected = None
        self.show()
        self.raise_()

    def after_release(self):
        if not self.pressed:
            self.dismiss()

    def track(self, point):
        if (point - self.origin).manhattanLength() >= 10:
            self.armed = True
        self.selected = sector(point.x() - 162, point.y() - 162) if self.armed else None
        self.update()

    def dragEnterEvent(self, event):
        if dropped(event.mimeData()) and event.possibleActions() & Qt.CopyAction:
            self.dragMoveEvent(event)
        else:
            self.dismiss()

    def dragMoveEvent(self, event):
        self.track(event.position().toPoint())
        event.setDropAction(Qt.CopyAction)
        event.accept()

    def dropEvent(self, event):
        self.track(event.position().toPoint())
        paths, index = dropped(event.mimeData()), self.selected
        self.dismiss()
        if (
            paths
            and index is not None
            and event.possibleActions() & Qt.CopyAction
            and self.available()
        ):
            event.setDropAction(Qt.CopyAction)
            event.accept()
            self.chosen.emit(paths, RING[index])
        else:
            event.ignore()

    def paintEvent(self, event):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        p.translate(162, 162)
        p.setPen(QPen(QColor("#d6daec"), 1))
        for i in range(8):
            p.setBrush(QColor("#5557d9" if self.selected == i else "#ffffff"))
            p.drawPie(QRectF(-157, -157, 314, 314), int((112.5 - i * 45) * 16), -720)
        p.setBrush(QColor("#f0f1fa"))
        p.drawEllipse(QRectF(-49, -49, 98, 98))
        font = p.font()
        font.setPixelSize(14)
        font.setBold(True)
        p.setFont(font)
        for i, label in enumerate(NAMES):
            x, y = 105 * math.sin(i * math.pi / 4), -105 * math.cos(i * math.pi / 4)
            p.setPen(QColor("#ffffff" if self.selected == i else "#25293d"))
            p.drawText(QRectF(x - 40, y - 15, 80, 30), Qt.AlignCenter, label)
        p.setPen(QColor("#5255c9"))
        p.drawText(
            QRectF(-48, -28, 96, 56),
            Qt.AlignCenter,
            "松开预览"
            if self.selected is not None
            else ("松开取消" if self.armed else "拖向工具"),
        )
        p.end()
