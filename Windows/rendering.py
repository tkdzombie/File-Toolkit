"""Serialize document work and transfer finished pixels to the Qt thread."""

from functools import partial

from PySide6.QtCore import QObject, QRunnable, Qt, Signal, Slot
from PySide6.QtGui import QImage, QPixmap


class JobSignal(QObject):
    done = Signal(object, object)


class Job(QRunnable):
    def __init__(self, fn):
        super().__init__()
        self.fn = fn
        self.signals = JobSignal()

    def run(self):
        try:
            data = self.fn()
        except Exception as exc:  # noqa: BLE001 - send all worker errors to the UI
            self.signals.done.emit(None, exc.with_traceback(None))
        else:
            self.signals.done.emit(data, None)


def pixmap_for(image):
    if image is None or isinstance(image, QPixmap):
        return image
    data = image.tobytes()
    return QPixmap.fromImage(
        QImage(data, image.width, image.height, image.width * 3, QImage.Format_RGB888)
    )


class PageLoader(QObject):
    """At most one outstanding decode per dialog, always on the PDF worker."""

    ready = Signal(int, object)

    def __init__(self, parent, pool, render):
        super().__init__(parent)
        self.pool = pool
        self.render = render
        self.target = self.running = self.worker = None

    def request(self, index):
        self.target = index
        if self.running is not None or index is None:
            return
        self.running = index
        # Only immutable document information goes to the worker. The receiver
        # is a QObject child, so a closed dialog cannot receive a late frame.
        self.worker = Job(partial(self.render, index))
        self.worker.signals.done.connect(self.finished, Qt.QueuedConnection)
        self.pool.start(self.worker)

    @Slot(object, object)
    def finished(self, image, error):
        index, self.running, self.worker = self.running, None, None
        if self.target != index:
            self.request(self.target)
            return
        self.target = None
        self.ready.emit(index, pixmap_for(image) if error is None else None)
