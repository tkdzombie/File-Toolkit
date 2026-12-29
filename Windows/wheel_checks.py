"""Offline regression checks for Explorer gesture intent and the Qt drop target."""

from pathlib import Path

from PySide6.QtCore import QMimeData, QPoint, QPointF, Qt, QUrl
from PySide6.QtGui import QDragEnterEvent, QDropEvent
from quickwheel import Gesture, Wheel, auto_tool


def run_wheel_checks(app, passed):
    origin = QPoint(130, 210)
    folder = origin + QPoint(38, 0)

    def hold():
        gesture = Gesture(origin, 0, True)
        for step in range(1, 22):
            assert not gesture.trigger(
                origin + QPoint(step % 3, 1), step * 0.024, False
            )
        return gesture

    normal = Gesture(origin, 0, True)
    assert not normal.trigger(folder, 0.04, False)
    for step in range(1, 101):
        assert not normal.trigger(folder, 0.04 + step * 0.024, False)
    assert not normal.trigger(origin, 2.5, False)
    assert not normal.trigger(folder, 2.6, False)
    assert not Gesture(origin, 0, True).trigger(folder, 0.8, False)
    assert not hold().trigger(folder, 1.2, False)
    assert not hold().trigger(origin + QPoint(120, 0), 0.53, False)
    long_press = hold()
    assert long_press.trigger(folder, 0.53, False)
    assert not long_press.trigger(folder, 0.57, False)
    manual = Gesture(origin, 0, False)
    assert not manual.trigger(folder, 0.03, False)
    assert not manual.trigger(folder, 2, False)
    assert manual.trigger(folder, 2.1, True)
    passed(
        "hold only at origin, no folder dwell, jump or stalled timer trigger, explicit Alt mode"
    )

    class Keys:
        def __init__(self):
            self.active = set()

        def GetAsyncKeyState(self, key):
            return 0x8000 if key in self.active else 0

    class TestWheel(Wheel):
        redraws = 0

        def explorer_source(self):
            return True

        def update(self, *args):
            self.redraws += 1
            super().update(*args)

    wheel = TestWheel(lambda: True)
    keys = wheel.user = Keys()
    for key in (0x10, 0x11, 0x12, 0x5B, 0x5C, 0x1B):
        keys.active = {1}
        wheel.poll()
        assert wheel.gesture is not None
        keys.active.add(key)
        wheel.poll()
        keys.active.remove(key)
        wheel.poll()
        assert wheel.gesture is None and not wheel.isVisible()
        keys.active.clear()
        wheel.poll()
    wheel.set_hold_enabled(False)
    keys.active = {1, 0x12}
    wheel.poll()
    assert wheel.gesture and not wheel.gesture.hold_enabled
    wheel.dismiss()
    wheel.poll()
    assert wheel.gesture is None
    keys.active.clear()
    wheel.poll()
    wheel.set_hold_enabled(True)
    passed("Explorer modifier shortcuts, Esc and exit disarm until next press")

    center = QPoint(162, 162)
    wheel.track(QPoint(236, 88))
    before = wheel.redraws
    for n in range(250):
        wheel.track(QPoint(236 + n % 7, 88))
    assert wheel.redraws == before and wheel.selected == 1
    wheel.track(center)
    assert wheel.redraws == before + 1 and wheel.selected is None
    wheel.dismiss()
    passed("250 moves in the same wheel sector do not request repaint")

    svg = Path.cwd() / "示例 文件.SVG"
    assert auto_tool([svg]) == "jpg"
    assert auto_tool([svg, svg.with_suffix(".png")]) == "pdf"
    chosen = []
    wheel.chosen.connect(lambda paths, key: chosen.append((paths, key)))
    mime = QMimeData()
    mime.setUrls([QUrl.fromLocalFile(str(svg))])
    for point, tool in [
        (QPoint(162, 52), "pdf"),
        (QPoint(236, 88), "jpg"),
        (QPoint(272, 162), "png"),
        (center, None),
    ]:
        wheel.show()
        enter = QDragEnterEvent(
            center, Qt.CopyAction, mime, Qt.LeftButton, Qt.NoModifier
        )
        app.sendEvent(wheel, enter)
        assert enter.isAccepted()
        wheel.pressed = True
        keys.active.clear()
        wheel.poll()
        timer_id = wheel.release.timerId()
        wheel.poll()
        assert wheel.release.isActive() and wheel.release.timerId() == timer_id
        count = len(chosen)
        drop = QDropEvent(
            QPointF(point), Qt.CopyAction, mime, Qt.LeftButton, Qt.NoModifier
        )
        app.sendEvent(wheel, drop)
        assert not wheel.release.isActive()
        if tool:
            assert drop.isAccepted() and drop.dropAction() == Qt.CopyAction
            assert chosen[count:] == [([svg], tool)]
        else:
            assert not drop.isAccepted() and len(chosen) == count
    wheel.enable(False)
    wheel.deleteLater()
    passed("SVG PDF/JPG/PNG wheel routes, center cancel and native drop after release")
