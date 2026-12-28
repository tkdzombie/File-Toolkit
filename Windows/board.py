"""A temporary thumbnail board; apply changes only when the dialog is accepted."""

from PySide6.QtCore import Qt, QSize, QTimer
from PySide6.QtGui import QIcon, QPixmap, QImage, QTransform
from PySide6.QtWidgets import (
    QDialog,
    QListWidget,
    QListWidgetItem,
    QAbstractItemView,
    QListView,
)
from engine import page_image, selection


def arrange(app):
    from ui import line, column, button, label

    product = app.product
    if not product or app.job:
        return
    if product.count > 500:
        app.set_status("请先用页码范围选取不超过 500 页。")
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
    dialog.resize(780, 570)
    layout = column(dialog)
    view = QListWidget()
    view.setViewMode(QListView.IconMode)
    view.setMovement(QListView.Snap)
    view.setResizeMode(QListView.Adjust)
    view.setDragDropMode(QAbstractItemView.InternalMove)
    view.setDefaultDropAction(Qt.MoveAction)
    view.setSelectionMode(QAbstractItemView.ExtendedSelection)
    view.setIconSize(QSize(126, 150))
    view.setGridSize(QSize(151, 190))
    view.setWrapping(True)
    layout.addLayout(
        line(
            label("拖动排序，按住 Ctrl 多选", "info"),
            None,
            label("取消可放弃本次调整", "small"),
        )
    )
    layout.addWidget(view, 1)
    for i, index in enumerate(ids):
        item = QListWidgetItem(f"原页 {index + 1}")
        item.setData(Qt.UserRole, (i, index, app.rotations[i] if app.rotations else 0))
        item.setTextAlignment(Qt.AlignCenter)
        view.addItem(item)
    view.setCurrentRow(app.page)

    def remove():
        if len(view.selectedItems()) < view.count():
            for item in view.selectedItems():
                view.takeItem(view.row(item))

    def duplicate():
        for item in sorted(view.selectedItems(), key=view.row, reverse=True):
            view.insertItem(view.row(item) + 1, item.clone())

    def rotate():
        for item in view.selectedItems():
            n, index, angle = item.data(Qt.UserRole)
            item.setData(Qt.UserRole, (n, index, (angle + 90) % 360))
            item.setIcon(
                QIcon(
                    item.icon()
                    .pixmap(view.iconSize())
                    .transformed(QTransform().rotate(90))
                )
            )

    layout.addLayout(
        line(
            button("右转", rotate),
            button("复制", duplicate),
            button("移除", remove),
            None,
            button("取消", dialog.reject),
            button("应用", dialog.accept, "primary"),
        )
    )
    timer = QTimer(dialog)

    def thumbnail():
        for i in range(view.count()):
            item = view.item(i)
            if item.icon().isNull():
                n, index, angle = item.data(Qt.UserRole)
                try:
                    image = page_image(product.views[0], n, 220)
                    pix = QPixmap.fromImage(
                        QImage(
                            image.tobytes(),
                            image.width,
                            image.height,
                            image.width * 3,
                            QImage.Format_RGB888,
                        )
                    )
                    change = angle - (app.rotations[n] if app.rotations else 0)
                    item.setIcon(QIcon(pix.transformed(QTransform().rotate(change))))
                except Exception:
                    item.setIcon(app.windowIcon())
                return
        timer.stop()

    timer.timeout.connect(thumbnail)
    timer.start(10)
    accepted = dialog.exec()
    timer.stop()
    if accepted and view.count():
        data = [view.item(i).data(Qt.UserRole) for i in range(view.count())]
        app.pages.setText(",".join(str(index + 1) for _, index, _ in data))
        app.rotations = tuple(angle for _, _, angle in data)
        app.changed()
    dialog.deleteLater()
