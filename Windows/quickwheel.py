"""Explorer shortcut wheel. Only a validated native drop supplies file paths."""

import ctypes
import math
import sys
import time
from pathlib import Path

from engine import IMAGES, OFFICE, TYPES
from PySide6.QtCore import QPoint, QRectF, Qt, QTimer, Signal
from PySide6.QtGui import QColor, QCursor, QPainter, QPen
from PySide6.QtWidgets import QApplication, QWidget

RING = ("pdf", "merge", "crop", "join", "split", "png", "compress", "text")
NAMES = ("转 PDF", "合并", "裁剪", "拼接", "拆分", "转图片", "压缩", "OCR")
SVG_RING = ("pdf", "jpg", "png", "resize", "join", "long", "cutout", "text")
SVG_NAMES = ("转 PDF", "转 JPG", "转 PNG", "改尺寸", "拼接", "转长图", "抠图", "OCR")

IDLE_MS = 44
DRAG_MS = 24


def dropped(mime):
    if not mime.hasUrls():
        return []
    # Windows can translate CF_HDROP on every urls() call. Do it once per
    # enter/drop, never on drag moves, and keep file IO out of pointer tracking.
    urls = mime.urls()
    if not 1 <= len(urls) <= 200:
        return []
    result = []
    for url in urls:
        if not url.isLocalFile() or url.host():
            return []
        path = Path(url.toLocalFile())
        if path.suffix[1:].lower() not in TYPES:
            return []
        result.append(path)
    return result


def svg_only(files):
    return bool(files) and all(f.suffix.lower() == ".svg" for f in files)


def auto_tool(files):
    if svg_only(files):
        return "jpg"
    types = {f.suffix[1:].lower() for f in files}
    return (
        "pdf" if types <= IMAGES or (len(files) == 1 and types <= OFFICE) else "merge"
    )


def sector(x, y):
    if not 49 <= math.hypot(x, y) <= 158:
        return None
    return math.floor(math.atan2(x, -y) * 4 / math.pi + 0.5) % 8


class Gesture:
    """One press. A normal move permanently disarms automatic activation."""

    def __init__(self, start, now, hold_enabled):
        self.start = start
        self.last = self.began = now
        self.hold_enabled = hold_enabled
        self.ready = self.finished = False

    def trigger(self, pos, now, alt):
        if self.finished:
            return False
        delta = pos - self.start
        distance = math.hypot(delta.x(), delta.y())
        if self.hold_enabled:
            # Require observed stationary samples before moving. A late first
            # sample, a jump to a folder or a pause there must not count.
            if alt or now - self.last > 0.14 or distance > 56:
                self.finished = True
                return False
            self.last = now
            if distance <= 5:
                self.ready = now - self.began >= 0.46
                return False
            if not self.ready:
                self.finished = True
                return False
        elif not alt:
            return False
        if distance < 10:
            return False
        self.finished = True
        return True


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
        self.hold_enabled = True
        self.armed = False
        self.pressed = False
        self.selected = None
        self.gesture = None
        self.files = []
        self.origin = QPoint(162, 162)
        self.timer = QTimer(self)
        self.timer.timeout.connect(self.poll)
        self.release = QTimer(self)
        self.release.setSingleShot(True)
        self.release.timeout.connect(self.dismiss)
        if sys.platform == "win32":
            from ctypes import wintypes

            self.user = ctypes.windll.user32
            self.user.GetForegroundWindow.restype = wintypes.HWND
            self.user.GetClassNameW.argtypes = (
                wintypes.HWND,
                wintypes.LPWSTR,
                ctypes.c_int,
            )
            self.user.WindowFromPoint.argtypes = (wintypes.POINT,)
            self.user.WindowFromPoint.restype = wintypes.HWND

    def set_hold_enabled(self, enabled):
        if self.hold_enabled != enabled:
            self.hold_enabled = enabled
            self.dismiss()

    def enable(self, on):
        if on and sys.platform == "win32":
            self.timer.start(IDLE_MS)
        else:
            self.timer.stop()
            self.dismiss()
            self.pressed = False

    def dismiss(self):
        self.release.stop()
        self.timer.setInterval(IDLE_MS)
        self.hide()
        self.gesture = None
        self.files = []
        self.selected = None
        self.armed = False

    def explorer_source(self):
        from ctypes import wintypes

        name = ctypes.create_unicode_buffer(128)
        self.user.GetClassNameW(self.user.GetForegroundWindow(), name, len(name))
        if name.value not in {"CabinetWClass", "ExploreWClass", "Progman", "WorkerW"}:
            return False
        # Don't activate when moving a window, editing a name or dragging
        # the navigation tree. Use native screen coordinates for mixed DPI.
        point = wintypes.POINT()
        if not self.user.GetCursorPos(ctypes.byref(point)):
            return False
        hwnd = self.user.WindowFromPoint(point)
        if not hwnd or not self.user.GetClassNameW(hwnd, name, len(name)):
            return False
        return name.value in {"DirectUIHWND", "SysListView32", "SHELLDLL_DefView"}

    def poll(self):
        down = self.user.GetAsyncKeyState
        pressed = bool(down(1) & 0x8000)
        if not pressed:
            if self.pressed:
                self.pressed = False
                self.gesture = None
                self.timer.setInterval(IDLE_MS)
                if self.isVisible():
                    # OLE may dispatch Drop just after the physical release.
                    self.release.start(240)
            return
        if self.pressed and self.gesture is None and not self.isVisible():
            return
        first = not self.pressed
        if first:
            self.pressed = True
            self.dismiss()
        alt = bool(down(0x12) & 0x8000)
        # Give Explorer its normal Shift, Ctrl, Alt, Win and Escape gestures.
        if (
            (alt and self.hold_enabled)
            or any(down(k) & 0x8000 for k in (0x10, 0x11, 0x5B, 0x5C, 0x1B))
            or not self.available()
        ):
            self.dismiss()
            return
        if first:
            if self.explorer_source():
                self.gesture = Gesture(
                    QCursor.pos(), time.monotonic(), self.hold_enabled
                )
                self.timer.setInterval(DRAG_MS)
            return
        if self.isVisible():
            if (
                not self.rect()
                .adjusted(-14, -14, 14, 14)
                .contains(self.mapFromGlobal(QCursor.pos()))
            ):
                self.dismiss()
            return
        if not self.hold_enabled and not alt:
            return
        pos = QCursor.pos()
        if self.gesture.trigger(pos, time.monotonic(), alt):
            self.gesture = None
            self.reveal(pos)
        elif self.gesture.finished:
            self.gesture = None
            self.timer.setInterval(IDLE_MS)

    def reveal(self, pos):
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
        self.show()
        self.raise_()

    def track(self, point):
        armed = self.armed or (point - self.origin).manhattanLength() >= 10
        selected = sector(point.x() - 162, point.y() - 162) if armed else None
        if self.armed != armed or self.selected != selected:
            self.armed, self.selected = armed, selected
            self.update()

    def allowed(self, event):
        blocked = Qt.ShiftModifier | Qt.ControlModifier | Qt.MetaModifier
        if self.hold_enabled:
            blocked |= Qt.AltModifier
        return (
            event.possibleActions() & Qt.CopyAction
            and not event.modifiers() & blocked
            and self.available()
        )

    def dragEnterEvent(self, event):
        paths = dropped(event.mimeData()) if self.allowed(event) else []
        if not paths:
            event.ignore()
            self.dismiss()
            return
        if svg_only(self.files) != svg_only(paths):
            self.update()
        self.files = paths
        self.dragMoveEvent(event)

    def dragMoveEvent(self, event):
        if not self.files or not self.allowed(event):
            event.ignore()
            self.dismiss()
            return
        self.track(event.position().toPoint())
        event.setDropAction(Qt.CopyAction)
        event.accept()

    def dropEvent(self, event):
        self.track(event.position().toPoint())
        paths, index = self.files, self.selected
        valid = (
            paths
            and index is not None
            and self.allowed(event)
            and dropped(event.mimeData()) == paths
        )
        self.dismiss()
        if valid:
            event.setDropAction(Qt.CopyAction)
            event.accept()
            self.chosen.emit(paths, (SVG_RING if svg_only(paths) else RING)[index])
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
        for i, label in enumerate(SVG_NAMES if svg_only(self.files) else NAMES):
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
