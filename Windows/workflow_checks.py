"""End-to-end tasks from the editor and tray, run against the packaged app."""

import os

from engine import page_image
from PIL import Image
from pypdf import PdfReader
from quickwheel import auto_tool


def check_workflow(window, root, wait, passed):
    check_catalogue(window, passed)
    check_fast_navigation(window, root, wait, passed)
    check_board_loading(window, root, wait, passed)
    check_original_loading(window, root, wait, passed)
    check_live_edits(window, root, wait, passed)
    check_page_progress(window, root, wait, passed)
    check_pending_file(window, root, wait, passed)
    check_copy_race(window, root, wait, passed)
    check_copy_preview(window, root, wait, passed)
    check_page_text_copy(window, root, wait, passed)
    check_recent_destinations(window, root, wait, passed)
    check_save_drop(window, root, wait, passed)
    documents = root / "连续任务"
    documents.mkdir()
    out = documents / "交付"
    out.mkdir()
    file = documents / "原稿.bmp"
    Image.new("RGB", (132, 97), "red").save(file)
    window.start([file], "pdf")
    wait()
    assert window.product
    window.directory = out
    # Replacing a file through a sync client may preserve size and modified time.
    before = file.stat()
    newer = documents / "修订.bmp"
    Image.new("RGB", (132, 97), "blue").save(newer)
    os.utime(newer, ns=(before.st_atime_ns, before.st_mtime_ns))
    newer.replace(file)
    window.confirm_button.click()
    wait()
    assert not window.saved and not list(out.iterdir()), "exported stale preview"
    assert "原稿.bmp" in window.status.toolTip() and window.refresh.isVisible()
    window.refresh.click()
    wait()
    assert window.product and window.directory == out
    window.confirm_button.click()
    wait()
    assert window.saved and window.saved.parent == out
    assert page_image(window.saved).getpixel((8, 8))[2] > 220
    window.home()
    check_mixed_input(window, file, wait, passed)
    passed(
        "replaced original blocks export, refresh retains destination and shows the latest pixels"
    )
    left, right = documents / "甲", documents / "乙"
    left.mkdir()
    right.mkdir()
    for folder, text in ((left, "Alpha"), (right, "Beta")):
        (folder / "合同.txt").write_text(text, encoding="utf-8")
    files = [left / "合同.txt", right / "合同.txt"]
    check_board(window, files, wait, passed)
    check_table_review(window, files, out, wait, passed)
    window.start(files, "pdf")
    assert window.cancel.isVisible(), "no way to interrupt batch conversions"
    window.directory = out
    window.cancel.click()
    wait()
    assert not window.saved and not window.product
    assert window.files == files and window.refresh.isVisible()
    window.refresh.click()
    wait()
    assert window.product and window.product.count == 2 and window.directory == out
    preview = window.preview
    original = preview.picture.size()
    for _ in range(2):
        preview.plus.click()
    wait()
    assert preview.picture.width() > original.width()
    assert preview.scroll.verticalScrollBar().maximum() > 0
    preview.jump.setText("2")
    preview.jump.returnPressed.emit()
    wait()
    assert window.page == 1 and preview.picture.width() > original.width()
    preview.jump.setText("20")
    preview.jump.returnPressed.emit()
    wait()
    assert window.page == 1 and preview.jump.text() == "2"
    preview.fit_button.click()
    wait()
    assert preview.picture.size() == original and not window.saved
    passed("zoom, jump, invalid jump and fit keep the same unsaved preview")
    window.home()
    passed("batch stop and resume retains the source list and destination")
    window.start(files, auto_tool(files), True)
    wait()
    assert window.product and window.product.source.is_dir(), "separate by default"
    assert window.product.count == 2 and window.card.batch.isVisible()
    window.card.preview.forward.click()
    wait()
    assert "合同 (1).pdf" in window.card.name.text()
    window.directory = out
    window.card.confirm.click()
    wait()
    assert window.saved and window.saved.parent == out
    for name, expected in (("合同.pdf", "Alpha"), ("合同 (1).pdf", "Beta")):
        reader = PdfReader(window.saved / name)
        assert (
            len(reader.pages) == 1
            and reader.pages[0].extract_text().strip() == expected
        )
    assert window.card.share.isVisible()
    assert window.receipt.reference() == window.saved
    (window.saved / "另一个客户.txt").write_text("not in this delivery")
    window.card.share.click()
    wait()
    assert "变化" in window.card.name.text()
    window.home()
    passed(
        "same-name documents export independently with the right file in each preview"
    )
    passed("folder copy refuses unrelated files added after export")
    window.start(files, "pdf", True)
    wait()
    window.card.batch.activated.emit(0)
    wait()
    assert window.product.count == 2 and window.product.source.is_file()
    window.directory = out
    window.card.output.field.setText("发给客户 · 定稿")
    window.card.preview.forward.click()
    wait()
    menu = window.card.heading.menu()
    choices = {item.data(): item for item in menu.actions()}
    choices["text"].trigger()
    wait()
    assert window.quick and not window.isVisible() and window.page == 1
    assert window.directory == out and window.product.proof[1].strip() == "Beta"
    assert window.card.copy.isVisible() and window.card.output.suffix.text() == ".txt"
    choices["pdf"].trigger()
    wait()
    assert window.card.output.field.text() == "发给客户 · 定稿"
    assert window.directory == out and window.page == 1 and not window.saved
    assert window.product.source.is_file() and window.card.batch.currentIndex() == 0
    passed(
        "switch between PDF and OCR in the tray, retaining page, name, merge choice and destination"
    )
    window.card.preview.plus.click()
    window.card.details.click()
    assert window.preview.step == window.card.preview.step == 1
    assert window.output.field.text() == "发给客户 · 定稿"
    check_finder(window, wait, passed)
    expected = out / "发给客户 · 定稿.pdf"
    expected.write_text("preserve", encoding="utf-8")
    window.output.field.setText("../未授权")
    window.confirm_button.click()
    wait()
    assert not window.saved and not (out.parent / "未授权.pdf").exists()
    assert window.preview.pixmap and window.output.field.text() == "../未授权"
    window.output.field.setText("发给客户 · 定稿.pdf")
    window.confirm_button.click()
    wait()
    assert window.saved == out / "发给客户 · 定稿 (1).pdf"
    assert expected.read_text(encoding="utf-8") == "preserve"
    assert len(PdfReader(window.saved).pages) == 2
    assert window.share.isVisible() and window.receipt.reference() == window.saved
    source = window.saved
    duplicate = documents / "裁剪稿.pdf"
    duplicate.write_bytes(source.read_bytes())
    window.saved.write_bytes(b"new edition")
    window.share.click()
    wait()
    assert "变化" in window.status.toolTip()
    window.home()
    passed(
        "tray to editor rename, path rejection, no duplicate extension and no overwrite"
    )
    check_zoom_crop(window, duplicate, wait, passed)
    invalid = documents / "暂未同步.pdf"
    invalid.write_bytes(b"")
    window.start([invalid], "compress", True)
    wait()
    assert not window.product and window.card.refresh.isVisible()
    assert (
        "PDF" in window.card.preview.picture.text()
        and "刷新" in window.card.preview.picture.text()
    )
    invalid.write_bytes(duplicate.read_bytes())
    window.card.refresh.click()
    wait()
    assert window.product and not window.saved and not window.card.refresh.isVisible()
    assert "→" in window.card.volume.text()
    assert str(window.product.source.stat().st_size) in window.card.volume.toolTip()
    window.directory = out
    window.card.confirm.click()
    wait()
    assert window.saved.stat().st_size == window.product.source.stat().st_size
    window.home()
    passed(
        "incomplete cloud PDF, inline retry, measured compression size and saved byte count"
    )


def check_recent_destinations(window, root, wait, passed):
    from PySide6.QtWidgets import QPushButton

    source = root / "发票清单.txt"
    source.write_text("New invoice", encoding="utf-8")
    folders = [root / name / "交付" for name in ("北区", "南区")]
    for folder in folders:
        folder.mkdir(parents=True)
        window.start([source], "pdf")
        wait()
        window.directory = folder
        window.confirm_button.click()
        wait()
        assert window.saved.parent == folder
    window.start([source], "pdf", True)
    assert window.card.save.isEnabled() and not window.card.confirm.isEnabled(), (
        "select the destination while preparing, without premature export"
    )
    assert window.directory == root, "old destination must remain opt-in"
    window.card.save.recent.menu().actions()[1].trigger()
    assert window.directory == folders[0] and not window.saved
    wait()
    assert window.directory == folders[0] and not window.saved
    window.card.save.buttons[0].click()
    assert window.directory == root
    window.card.output.field.setText("客户副本")
    buttons = [
        b
        for b in window.card.findChildren(QPushButton)
        if b.accessibleName() == "最近使用的保存位置" and b.isVisible()
    ]
    assert len(buttons) == 1, "missing recent output locations in tray"
    menu = buttons[0].menu()
    locations = menu.actions()
    assert "南区" in locations[0].text() and "北区" in locations[1].text()
    locations[1].trigger()
    assert window.directory == folders[0] and not window.saved
    window.card.details.click()
    wait()
    assert window.directory == folders[0] and window.output.field.text() == "客户副本"
    window.confirm_button.click()
    assert not window.save.isEnabled(), "do not redirect a save already in progress"
    wait()
    assert window.saved == folders[0] / "客户副本.pdf"
    window.start([source], "pdf", True)
    wait()
    locations = buttons[0].menu().actions()
    assert "北区" in locations[0].text()
    assert len([a for a in locations if "北区" in a.text()]) == 1
    locations[-1].trigger()
    wait()
    assert not buttons[0].isVisible() and window.directory == root
    window.home()
    passed(
        "recent locations distinguish identical folder names, preserve rename and can be cleared"
    )
    passed("choose a save folder during tray preparation, lock it during export")


def check_save_drop(window, root, wait, passed):
    from PySide6.QtCore import QMimeData, QPointF, Qt, QUrl
    from PySide6.QtGui import QDragEnterEvent, QDropEvent
    from PySide6.QtWidgets import QApplication

    source = root / "客户原件.txt"
    source.write_text("Original", encoding="utf-8")
    folder = root / "核算.2026"
    folder.mkdir()
    other = root / "年度交付"
    other.mkdir()
    window.start([source], "pdf", True)
    wait()
    window.card.output.field.setText("核对稿")

    def target(row, paths, action=Qt.CopyAction):
        mime = QMimeData()
        mime.setUrls([QUrl.fromLocalFile(str(p)) for p in paths])
        point = row.rect().center()
        event = QDragEnterEvent(point, action, mime, Qt.LeftButton, Qt.NoModifier)
        QApplication.sendEvent(row, event)
        if not event.isAccepted():
            return False
        final = QDropEvent(QPointF(point), action, mime, Qt.LeftButton, Qt.NoModifier)
        QApplication.sendEvent(row, final)
        wait()
        return final.isAccepted() and final.dropAction() == Qt.CopyAction

    assert target(window.card.save, [folder])
    assert window.directory == folder and window.files == [source] and not window.saved
    assert not target(window.card.save, [other], Qt.MoveAction)
    assert not target(window.card.save, [other, folder])
    assert window.directory == folder and not list(folder.iterdir())
    window.card.details.click()
    wait()
    assert target(window.save, [other])
    assert window.files == [source] and window.output.field.text() == "核对稿"
    window.confirm_button.click()
    wait()
    assert (
        window.saved == other / "核对稿.pdf" and len(PdfReader(window.saved).pages) == 1
    )
    window.home()
    window.clear_recent()
    passed(
        "drop a folder on the tray or editor destination without importing or moving it"
    )


def check_copy_race(window, root, wait, passed):
    from PySide6.QtWidgets import QApplication

    source = root / "邮件正文.txt"
    source.write_text("Shipping line 042", encoding="utf-8")
    window.start([source], "text", True)
    wait()
    assert window.product.proof and window.card.copy.isVisible()
    window.card.copy.click()
    # Simulate the notification from a newer copy before the job returns.
    # Never read the user's clipboard or place test data there.
    QApplication.clipboard().dataChanged.emit()
    wait()
    assert "剪贴板" in window.card.name.text() and window.product.proof
    assert not window.saved and window.card.copy.isEnabled()
    window.card.confirm.click()
    wait()
    assert window.saved != source and window.saved.is_file()
    window.card.share.click()
    QApplication.clipboard().dataChanged.emit()
    wait()
    assert "剪贴板" in window.status.text() and window.card.share.isEnabled()
    assert window.saved.is_file()
    window.home()
    passed("a newer clipboard update wins during text and result checks")


def check_page_text_copy(window, root, wait, passed):
    from PySide6.QtWidgets import QApplication, QPushButton

    documents = []
    for value in ("Reference 02", "Invoice 73"):
        file = root / f"{value}.txt"
        file.write_text(value, encoding="utf-8")
        documents.append(file)
    window.start(documents, "text", True)
    wait()
    window.card.preview.forward.click()
    wait()
    assert (
        window.page == 1
        and "Invoice 73" in window.card.preview.transcript.toPlainText()
    )
    for panel in (window.card, window):
        if panel is window:
            window.card.details.click()
            wait()
        buttons = {
            b.text(): b for b in panel.findChildren(QPushButton) if b.isVisible()
        }
        assert {"复制本页", "复制全文"} <= buttons.keys()
        for title in ("复制本页", "复制全文"):
            buttons[title].click()
            assert window.job == "copy"
            if QApplication.platformName() != "offscreen":
                QApplication.clipboard().dataChanged.emit()
                wait()
                assert "剪贴板" in window.status.toolTip()
            else:
                wait()
                pasted = QApplication.clipboard().text()
                assert "Invoice 73" in pasted
                assert ("Reference 02" in pasted) == (title == "复制全文")
                QApplication.clipboard().clear()
            assert window.page == 1 and not window.saved
    window.home()
    window.start(documents[:1], "text", True)
    wait()
    assert (
        window.card.copy.text() == "复制文字" and not window.card.copy_page.isVisible()
    )
    window.home()
    passed("copy only the visible transcript or all pages in tray and editor")


def check_copy_preview(window, root, wait, passed):
    from PySide6.QtWidgets import QApplication, QPushButton

    files = []
    for i, color in enumerate(("red", "blue")):
        file = root / f"复制整页 {i}.png"
        Image.new("RGB", (690, 450), color).save(file)
        files.append(file)
    for quick in (True, False):
        window.start(files, "pdf", quick)
        wait()
        view = window.card.preview if quick else window.preview
        view.forward.click()
        wait()
        view.plus.click()
        buttons = [
            b
            for b in view.findChildren(QPushButton)
            if b.accessibleName() == "复制当前页为图片" and b.isVisible()
        ]
        assert len(buttons) == 1, "missing Copy Page Image in preview"
        before = set(root.iterdir())
        buttons[0].click()
        # Do not write to a real user's system clipboard during --self-test.
        QApplication.clipboard().dataChanged.emit()
        wait()
        assert "剪贴板" in window.status.toolTip()
        assert window.page == 1 and not window.saved and set(root.iterdir()) == before
        if QApplication.platformName() == "offscreen":
            buttons[0].click()
            wait()
            image = QApplication.clipboard().image()
            assert image.width() >= 1800 and image.height() < image.width()
            assert image.pixelColor(12, 12).blue() > 235
            QApplication.clipboard().clear()
        assert view.step == 1 and window.product and window.page == 1
        window.home()
    passed(
        "copy current preview image at full page scale, preserve page, zoom and newer clipboard"
    )


def check_page_progress(window, root, wait, passed):
    from engine import Options, Workspace
    from reportlab.pdfgen.canvas import Canvas

    doc = root / "按页转换.pdf"
    pdf = Canvas(str(doc), pagesize=(36, 48))
    for color in ("red", "blue", "yellow"):
        pdf.setFillColor(color)
        pdf.rect(0, 0, 36, 48, fill=1)
        pdf.showPage()
    pdf.save()
    work = Workspace()
    steps = []
    work.page_progress = lambda n, total: steps.append((n, total))
    try:
        images = work.build([doc], Options("png", "2,1,2,3"))
        assert steps == [(n, 4) for n in range(1, 5)], "no selected-page progress"
        for path, channel in zip(images.views, (2, 0, 2, 1), strict=True):
            with Image.open(path) as picture:
                assert picture.getpixel((10, 10))[channel] > 220
        steps.clear()
        work.build([doc], Options("gray"))
        assert steps == [(1, 3), (2, 3), (3, 3)]
    finally:
        work.close()
    doc.rename(root / "转换完毕.pdf")
    passed(
        "raster and grayscale progress follows selected page order and releases the source"
    )


def check_live_edits(window, root, wait, passed):
    from PySide6.QtCore import QEvent, Qt
    from PySide6.QtGui import QKeyEvent
    from PySide6.QtWidgets import QApplication
    from reportlab.pdfgen.canvas import Canvas

    doc = root / "填写范围.pdf"
    pdf = Canvas(str(doc))
    for page in ("A", "B", "C"):
        pdf.drawString(30, 700, page)
        pdf.showPage()
    pdf.save()
    window.start([doc], "merge")
    wait()
    field = window.pages
    assert field.isVisible()
    field.setFocus()
    field.setText("2")
    window.prepare()
    assert window.job == "build" and field.isEnabled(), "typing disabled during preview"
    for key, char in [(Qt.Key_Comma, ","), (Qt.Key_1, "1")]:
        QApplication.sendEvent(
            field, QKeyEvent(QEvent.KeyPress, key, Qt.NoModifier, char)
        )
    assert field.text() == "2,1" and not window.confirm_button.isEnabled()
    wait()
    assert window.product and window.product.count == 2
    assert [
        page.extract_text().strip() for page in PdfReader(window.product.source).pages
    ] == ["B", "A"]
    assert window.confirm_button.isEnabled() and not window.saved
    field.setText("3")
    window.prepare()
    field.setText("3,2")
    window.cancel.click()
    wait()
    assert not window.product and field.text() == "3,2", (
        "Stop restarted an obsolete preview"
    )
    window.home()
    passed(
        "typing during preview preserves the latest page order, disables stale export and respects Stop"
    )


def check_pending_file(window, root, wait, passed):
    missing = root / "正在同步的扫描件.png"
    window.start([missing], "pdf", True)
    assert window.card.isVisible() and window.job == "build", (
        "drop was rejected before preview"
    )
    wait()
    assert not window.product and window.card.refresh.isVisible()
    assert missing.name in window.card.name.toolTip()
    assert window.files == [missing] and not window.card.confirm.isEnabled()
    Image.new("RGB", (200, 120), "#276656").save(missing)
    window.card.refresh.click()
    wait()
    assert window.product.count == 1 and not window.saved and not window.isVisible()
    assert window.card.confirm.isEnabled() and not missing.with_suffix(".pdf").exists()
    window.home()
    passed("missing file stays in the tray for an explicit retry without writing")


def check_fast_navigation(window, root, wait, passed):
    from PySide6.QtCore import QPoint, QPointF, Qt
    from PySide6.QtGui import QWheelEvent
    from PySide6.QtWidgets import QApplication

    files = []
    for index, color in enumerate(("red", "white", "blue", "yellow", "green")):
        path = root / f"翻页 {index + 1}.png"
        Image.new("RGB", (510, 640), color).save(path)
        files.append(path)
    for quick in (False, True):
        window.start(files, "pdf", quick)
        wait()
        preview = window.card.preview if quick else window.preview
        assert window.product.count == 5
        preview.forward.click()
        preview.forward.click()
        preview.forward.click()
        wait()
        assert window.page == 3, f"lost rapid page turns at {window.page + 1}"
        assert preview.jump.text() == "4"
        pixel = preview.pixmap.toImage().pixelColor(10, 10)
        assert pixel.red() > 230 and pixel.green() > 230 and pixel.blue() < 20
        preview.back.click()
        preview.back.click()
        preview.forward.click()
        wait()
        assert window.page == 2 and preview.jump.text() == "3"
        assert preview.pixmap.toImage().pixelColor(10, 10).blue() > 230
        preview.forward.click()
        assert preview.jump.text() == "4", "return to a recent page should be immediate"
        assert preview.pixmap.toImage().pixelColor(10, 10).green() > 230
        preview.jump.setText("1")
        preview.jump.returnPressed.emit()
        assert window.page == 0 and preview.jump.text() == "1"
        assert preview.pixmap.toImage().pixelColor(10, 10).red() > 230

        def wheel(
            angle, modifiers=Qt.NoModifier, phase=Qt.NoScrollPhase, dy=0, target=preview
        ):
            viewport = target.scroll.viewport()
            point = viewport.rect().center()
            event = QWheelEvent(
                QPointF(point),
                QPointF(viewport.mapToGlobal(point)),
                QPoint(0, dy),
                QPoint(0, angle),
                Qt.NoButton,
                modifiers,
                phase,
                False,
            )
            QApplication.sendEvent(viewport, event)

        wheel(-60)
        assert window.page == 0
        wheel(-60)
        wait()
        assert window.page == 1, "one wheel notch must turn one page at fit"
        wheel(120, Qt.ControlModifier)
        wheel(-120)
        assert preview.step == 1 and window.page == 1, "zoomed wheel scroll must pan"
        preview.fit_button.click()
        for phase in (
            Qt.ScrollBegin,
            Qt.ScrollUpdate,
            Qt.ScrollUpdate,
            Qt.ScrollMomentum,
            Qt.ScrollEnd,
        ):
            wheel(-120, phase=phase, dy=-46)
        wait()
        assert window.page == 2, "touchpad momentum skipped pages"
        wheel(120)
        wait()
        assert window.page == 1, "reverse wheel lost the previous page"
        window.home()
    passed(
        "rapid forward and reverse turns reach the requested pixels in editor and tray"
    )
    passed("instant return to recent pages by button or page number")
    passed("wheel and precision touchpad page turns at fit, ordinary scrolling at zoom")


def check_finder(window, wait, passed):
    from PySide6.QtCore import QTimer
    from PySide6.QtWidgets import QApplication, QLineEdit

    for query, tool in (("截图转文字", "text"), ("文档转PDF", "pdf")):

        def choose(value=query):
            popup = QApplication.activeModalWidget()
            if popup:
                edit = popup.findChild(QLineEdit)
                edit.setText(value)
                edit.returnPressed.emit()
                if popup.isVisible():
                    popup.reject()

        QTimer.singleShot(100, choose)
        window.locate.click()
        wait()
        assert (
            window.tools.currentData() == tool and window.product and window.page == 1
        )
    assert window.output.field.text() == "发给客户 · 定稿"
    passed(
        "find another tool in the editor without losing page position or a custom export name"
    )


def check_board_loading(window, root, wait, passed):
    from threading import Event
    from time import monotonic, sleep

    from board import PageBoard
    from PySide6.QtWidgets import QApplication
    from reportlab.pdfgen.canvas import Canvas

    doc = root / "整理预览.pdf"
    pdf = Canvas(str(doc), pagesize=(320, 500))
    for color in ("red", "blue"):
        pdf.setFillColor(color)
        pdf.rect(0, 0, 320, 500, fill=1)
        pdf.showPage()
    pdf.save()
    window.start([doc], "merge")
    wait()
    view = PageBoard(window, [0, 1])
    view.resize(550, 340)
    view.show()
    gate = Event()
    # Hold the single PDF worker. The dialog must remain editable with no
    # PDFium decoding on the UI thread while it is occupied.
    window.pool.start(lambda: gate.wait(5))
    try:
        QApplication.processEvents()
        view.thumbnail()
        view.duplicate()
        view.rotate()
        assert view.count() == 3 and view.item(0).icon().isNull(), (
            "decoded a PDF on the GUI thread while the document worker was busy"
        )
    finally:
        gate.set()
    limit = monotonic() + 10
    while any(view.item(i).icon().isNull() for i in range(3)):
        QApplication.processEvents()
        sleep(0.01)
        assert monotonic() < limit, "missing thumbnail after moving a page"
    frames = [view.item(i).icon().pixmap(120, 120) for i in range(3)]
    assert frames[0].height() > frames[0].width()
    assert frames[1].height() < frames[1].width()
    assert frames[1].toImage().pixelColor(20, 20).red() > 220
    assert frames[2].toImage().pixelColor(20, 20).blue() > 220
    view.close()
    view.deleteLater()
    window.home()
    passed("PDF board remains editable during decoding and rotates a pending duplicate")


def check_original_loading(window, root, wait, passed):
    from threading import Event
    from time import monotonic, sleep

    from PySide6.QtWidgets import QApplication
    from reportlab.pdfgen.canvas import Canvas
    from table_review import Original

    doc = root / "表格预览.pdf"
    pdf = Canvas(str(doc), pagesize=(320, 500))
    for index, color in enumerate(("red", "yellow", "blue")):
        pdf.setFillColor(color)
        pdf.rect(0, 0, 320, 500, fill=1)
        pdf.setFillColor("black")
        pdf.drawString(30, 380, f"Invoice    {index + 1}")
        pdf.showPage()
    pdf.save()
    window.start([doc], "xlsx")
    wait()
    reader = Original(window)
    reader.resize(460, 400)
    reader.show()
    reader.page(0)
    assert reader.pix.toImage().pixelColor(10, 10).red() > 220
    gate = Event()
    window.pool.start(lambda: gate.wait(5))
    try:
        reader.page(1)
        assert not reader.pix, "table review did a blocking render on a page change"
        reader.page(0)
        assert reader.pix, "previously viewed page should appear immediately"
        reader.page(2)
        assert not reader.pix, "last page must not show an earlier original"
        reader.fit(2)
    finally:
        gate.set()
    limit = monotonic() + 10
    while not reader.pix:
        QApplication.processEvents()
        sleep(0.01)
        assert monotonic() < limit, "missing table preview"
    assert reader.pix.toImage().pixelColor(10, 10).blue() > 220
    assert reader.zoom == 2 and window.page == 0
    reader.page(1)
    reader.close()
    reader.deleteLater()
    folder = window.work.root
    window.home()
    assert window.pool.waitForDone(10000)
    QApplication.processEvents()
    assert not folder.exists(), "closed preview left temporary files behind"
    passed(
        "rapid table review shows only the last original, preserves zoom and closes during decoding"
    )


def check_board(window, files, wait, passed):
    from PySide6.QtCore import QEvent, QPointF, Qt, QTimer
    from PySide6.QtGui import QMouseEvent
    from PySide6.QtWidgets import QApplication, QListWidget, QPushButton

    window.start(files, "merge")
    wait()
    observed = []

    def drag():
        dialog = QApplication.activeModalWidget()
        if not dialog:
            return
        try:
            view = dialog.findChild(QListWidget)
            buttons = {b.text(): b for b in dialog.findChildren(QPushButton)}
            start = view.visualItemRect(view.item(1)).center()
            end = view.visualItemRect(view.item(0)).center()
            end.setX(end.x() - 22)

            def order():
                return [view.item(i).data(Qt.UserRole)[1] for i in range(view.count())]

            for action, pos in (
                (QEvent.MouseButtonPress, start),
                (QEvent.MouseMove, end),
                (QEvent.MouseButtonRelease, end),
            ):
                event = QMouseEvent(
                    action,
                    QPointF(pos),
                    QPointF(view.viewport().mapToGlobal(pos)),
                    Qt.NoButton if action == QEvent.MouseMove else Qt.LeftButton,
                    Qt.NoButton
                    if action == QEvent.MouseButtonRelease
                    else Qt.LeftButton,
                    Qt.NoModifier,
                )
                QApplication.sendEvent(view.viewport(), event)
            observed.append(order())
            for key in ("撤销", "重做", "后移", "前移"):
                if key in buttons:
                    buttons[key].click()
                    observed.append(order())
        finally:
            dialog.accept()

    QTimer.singleShot(180, drag)
    window.arrange.click()
    wait()
    assert observed == [[1, 0], [0, 1], [1, 0], [0, 1], [1, 0]], observed
    assert [
        p.extract_text().strip() for p in PdfReader(window.product.source).pages
    ] == ["Beta", "Alpha"]

    def keep():
        dialog = QApplication.activeModalWidget()
        if dialog:
            dialog.reject()

    dismiss = QTimer()
    dismiss.setSingleShot(True)
    dismiss.timeout.connect(keep)
    for change in (
        lambda: window.tools.setCurrentIndex(window.tools.findData("jpg")),
        lambda: window.shift(1),
        lambda: window.append_files([files[0]]),
        window.remove,
    ):
        dismiss.start(70)
        change()
        dismiss.stop()
        wait()
        assert window.tools.currentData() == "merge" and window.files == files
        assert window.pages.text() == "2,1" and window.rotations == (0, 0)
    passed(
        "cancel a tool switch, reorder, addition or removal without losing a page plan"
    )
    window.home()
    passed(
        "thumbnail drag, undo, redo and keyboard alternatives reorder the real PDF contents"
    )


def check_catalogue(window, passed):
    original = window.wheel_mode.currentIndex()
    index = window.wheel_mode.findData("tray")
    assert index >= 0
    window.wheel_mode.setCurrentIndex(index)
    assert (
        not window.wheel.timer.isActive()
        and window.preferences.value("wheelMode") == "tray"
    )
    window.wheel_mode.setCurrentIndex(original)
    window.wheel.enable(False)
    passed("tray-only mode preserves quick commands and stops all Explorer polling")
    window.category("常用")
    initial = list(window.matches)
    for query, expected in (
        ("Word 转 PDF", "pdf"),
        ("pdf → Word", "docx"),
        ("SVG转JPG", "jpg"),
        ("截图转文字", "text"),
        ("PDF转表格", "xlsx"),
        ("压缩到指定大小", "compress"),
        ("扫描去白边", "crop"),
        ("合同对比", "compare"),
    ):
        window.search.setText(query)
        assert window.matches and window.matches[0] == expected, (query, window.matches)
    window.tiles["compare"].actions()[0].trigger()
    window.category("常用")
    assert window.matches[0] == "compare" and "compare" in window.preferences.value(
        "pinned"
    )
    window.tiles["compare"].actions()[0].trigger()
    assert window.matches == initial and "compare" not in window.preferences.value(
        "pinned"
    )
    window.search.setText("PDF")
    assert len(window.matches) > 16 and window.next_tools.isVisibleTo(
        window.stack.widget(0)
    )
    later = window.matches[16]
    window.next_tools.click()
    assert window.tiles[later].isVisibleTo(window.stack.widget(0))
    window.previous_tools.click()
    assert window.tiles[window.matches[0]].isVisibleTo(window.stack.widget(0))
    window.category("常用")
    passed(
        "Office, scan and format intent search, tool pagination and pin/unpin from the tile"
    )
    from PySide6.QtCore import QPoint
    from PySide6.QtWidgets import QApplication

    regular = window.size()
    window.resize(820, 480)
    QApplication.processEvents()
    QApplication.processEvents()
    assert (
        window.height() <= 480
        and window.compact
        and window.stack.size() == window.size()
    ), (
        f"compact layout: window={window.size()}, min={window.minimumSize()}, "
        f"stack={window.stack.size()}, hint={window.minimumSizeHint()}, scale={window.devicePixelRatioF()}"
    )
    for key in window.matches:
        tile = window.tiles[key]
        rect = tile.rect().translated(tile.mapTo(window, QPoint()))
        assert window.rect().contains(rect) and rect.height() >= 38, (
            key,
            rect,
            window.rect(),
        )
    window.resize(regular)
    QApplication.processEvents()
    passed("compact home keeps all sixteen tools visible on a short display")


def check_mixed_input(window, file, wait, passed):
    from PySide6.QtCore import QMimeData
    from PySide6.QtGui import QImage

    clip = QMimeData()
    clip.setImageData(QImage(str(file)))
    window.paste_input(clip, "pdf")
    wait()
    assert window.product and not window.save.buttons[0].isEnabled()
    temporary = window.files[0]
    original_destination = window.directory
    window.append_files([file])
    wait()
    assert window.directory == original_destination
    assert (
        window.save.buttons[0].isEnabled() and window.card.save.buttons[0].isEnabled()
    )
    window.save.buttons[0].click()
    assert window.directory == file.parent
    window.inputs.setCurrentRow(1)
    window.remove()
    wait()
    assert (
        not window.save.buttons[0].isEnabled()
        and window.directory == original_destination
    )
    assert window.files == [temporary] and temporary.is_file()
    window.home()
    assert not temporary.exists() and file.exists()
    passed(
        "mixing screenshots with originals updates the folder choices without moving existing files"
    )


def check_zoom_crop(window, file, wait, passed):
    from PySide6.QtCore import QEvent, QPointF, Qt
    from PySide6.QtGui import QMouseEvent
    from PySide6.QtWidgets import QApplication

    window.start([file], "crop")
    wait()
    preview = window.preview
    assert preview.step == 0
    preview.plus.click()
    preview.plus.click()
    wait()
    picture = preview.picture
    for action, x, y in (
        (QEvent.MouseButtonPress, 0.25, 0.32),
        (QEvent.MouseButtonRelease, 0.75, 0.66),
    ):
        point = QPointF(int(picture.width() * x), int(picture.height() * y))
        QApplication.sendEvent(
            picture,
            QMouseEvent(
                action, point, point, Qt.LeftButton, Qt.LeftButton, Qt.NoModifier
            ),
        )
    wait()
    assert window.product and window.regions
    original = PdfReader(file).pages[0]
    page = PdfReader(window.product.source).pages[0]
    # Initial crop trims 5% at each edge. The next crop measures the visible page.
    assert abs(float(page.cropbox.width) / float(original.mediabox.width) - 0.45) < 0.01
    assert (
        abs(float(page.cropbox.height) / float(original.mediabox.height) - 0.306) < 0.01
    )
    window.home()
    passed("zoomed drag selects an exact crop and new tasks return to whole page")


def check_table_review(window, files, out, wait, passed):
    from openpyxl import load_workbook
    from PySide6.QtCore import QTimer
    from PySide6.QtWidgets import QApplication, QComboBox, QPushButton, QTableView

    window.start(files, "xlsx")
    wait()
    observed = []

    def adjust_table():
        panel = QApplication.activeModalWidget()
        if not panel:
            return
        table = panel.findChild(QTableView)
        if table is None:
            panel.reject()
            return
        try:
            pick = panel.findChild(QComboBox)
            model = table.model()
            observed.append(model.data(model.index(0, 0)))
            model.setData(model.index(0, 0), "项目  A")
            pick.setCurrentIndex(1)
            observed.append(table.model().data(table.model().index(0, 0)))
            table.model().setData(table.model().index(0, 0), "000482")
            pick.setCurrentIndex(0)
            observed.append(table.model().data(table.model().index(0, 0)))
        finally:
            panel.accept()

    QTimer.singleShot(200, adjust_table)
    window.review.click()
    wait()
    assert observed == ["Alpha", "Beta", "项目  A"], observed
    back = next(b for b in window.findChildren(QPushButton) if "返回" in b.text())

    def stay():
        box = QApplication.activeModalWidget()
        if box:
            box.reject()

    dismiss = QTimer()
    dismiss.setSingleShot(True)
    dismiss.timeout.connect(stay)
    dismiss.start(80)
    back.click()
    dismiss.stop()
    wait()
    assert window.files == files and window.product, (
        "Back discarded unsaved corrections"
    )
    window.directory = out
    window.confirm_button.click()
    wait()
    book = load_workbook(window.saved)
    assert len(book.worksheets) == 2
    assert book.worksheets[0]["A1"].value == "项目  A"
    assert book.worksheets[1]["A1"].value == "000482"
    book.close()
    dismiss.start(80)
    back.click()
    dismiss.stop()
    assert not window.files, "a saved proof must not ask again"
    passed(
        "editable grid retains page corrections, interior spaces and leading zeros in Excel"
    )
    passed("Back protects unsaved edits without interrupting a completed job")
    from office_checks import _table

    window.start([_table(out)], "xlsx")
    wait()
    values = []

    def adjust_column():
        panel = QApplication.activeModalWidget()
        grid = panel.findChild(QTableView)
        keys = {b.text(): b for b in panel.findChildren(QPushButton)}
        try:
            model = grid.model()
            grid.setCurrentIndex(model.index(1, 1))
            for key in ("左移", "撤销", "左移", "补空格"):
                if key not in keys:
                    break
                keys[key].click()
                values.append(model.data(model.index(1, 1)))
            model.setData(model.index(1, 0), "=1+2")
        finally:
            panel.accept()

    QTimer.singleShot(150, adjust_column)
    window.review.click()
    wait()
    assert values == ["100", "", "100", ""], values
    sheet = load_workbook(window.product.source).active
    assert (
        sheet["A2"].data_type == "s"
        and sheet["B2"].value is None
        and sheet["C2"].value == "100"
    )
    window.home()
    passed(
        "fix a shifted amount in one row and undo without turning corrected text into formulas"
    )
