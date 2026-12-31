"""Exercise the same frozen application, using synthetic documents in a private directory."""

import hashlib
import os
import platform
import time
import traceback
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from engine import (
    ROOT,
    TOOLS,
    Options,
    Workspace,
    office_path,
    page_image,
    publish,
    selection,
)
from PIL import Image, ImageDraw
from pypdf import PdfReader, PdfWriter
from PySide6.QtCore import QMimeData, QPoint, QPointF, Qt, QUrl
from PySide6.QtGui import QDragEnterEvent, QDropEvent
from PySide6.QtWidgets import QFileDialog
from quickwheel import sector
from ui import Toolkit


def word_sample(path):
    with ZipFile(path, "w") as z:
        z.writestr(
            "[Content_Types].xml",
            """<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>""",
        )
        z.writestr(
            "_rels/.rels",
            """<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>""",
        )
        z.writestr(
            "word/document.xml",
            """<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>
        <w:p><w:r><w:t>File Toolkit Alpha</w:t></w:r></w:p><w:p><w:r><w:br w:type="page"/></w:r></w:p>
        <w:p><w:r><w:t>File Toolkit Beta</w:t></w:r></w:p></w:body></w:document>""",
        )


def test(app, root, log, output):
    def passed(message):
        log.write("PASS  " + message + "\n")
        log.flush()

    def wait():
        limit = time.monotonic() + 185
        while window.job or window.timer.isActive():
            app.processEvents()
            time.sleep(0.012)
            assert time.monotonic() < limit, "UI timeout"
        app.processEvents()

    def snap(widget, name):
        app.processEvents()
        shot = widget.grab()
        assert not shot.isNull() and shot.width() >= 300
        if output:
            assert shot.save(str(output / (name + ".png")))

    def drop(widget, paths, point):
        mime = QMimeData()
        mime.setUrls([QUrl.fromLocalFile(str(p)) for p in paths])
        enter = QDragEnterEvent(
            point, Qt.CopyAction, mime, Qt.LeftButton, Qt.NoModifier
        )
        app.sendEvent(widget, enter)
        assert enter.isAccepted(), "drag rejected"
        evt = QDropEvent(
            QPointF(point), Qt.CopyAction, mime, Qt.LeftButton, Qt.NoModifier
        )
        app.sendEvent(widget, evt)
        assert evt.isAccepted(), "drop rejected"
        wait()

    source = root / "客户 资料 #1"
    source.mkdir()
    target = root / "交付 文件"
    target.mkdir()
    a, b = source / "封面.jpg", source / "清单.png"
    for path, color in [(a, "#5053ce"), (b, "#0f816a")]:
        photo = Image.new("RGB", (800, 1060), "white")
        art = ImageDraw.Draw(photo)
        art.rectangle((0, 0, 800, 272), color)
        art.text((55, 60), "FILE TOOLKIT", fill="white", font_size=56)
        art.text((55, 153), "2026   /   Project report", fill="white", font_size=32)
        for i, text in enumerate(["Overview", "Deliverables", "Timeline", "Notes"]):
            y = 334 + 168 * i
            art.text((55, y), f"0{i + 1}     {text}", fill=color, font_size=36)
            art.rectangle((55, y + 70, 720 - i * 42, y + 83), "#dfe3ed")
            art.rectangle((55, y + 105, 560, y + 118), "#e9ebf4")
        photo.save(path)
    doc = source / "季度计划.docx"
    word_sample(doc)
    originals = {p: hashlib.sha256(p.read_bytes()).digest() for p in source.iterdir()}
    from PySide6.QtCore import QSettings
    from svg_checks import exercise_svg, svg_fixture
    from wheel_checks import run_wheel_checks

    run_wheel_checks(app, passed)
    prefs = QSettings(str(root / "test.ini"), QSettings.IniFormat)
    window = Toolkit(prefs)
    for mode in ("alt", "off", "hold"):
        window.wheel_mode.setCurrentIndex(window.wheel_mode.findData(mode))
        assert prefs.value("wheelMode") == mode and window.wheel.hold_enabled == (
            mode == "hold"
        )
    passed("wheel trigger preferences are saved without changing user settings")
    window.show()
    app.processEvents()
    window.wheel.enable(False)
    snap(window, "home")
    passed(
        "GUI started: "
        + app.platformName()
        + " / "
        + platform.platform()
        + " / "
        + platform.machine()
    )
    drop(window, [a, b], QPoint(320, 120))
    assert window.product and window.product.count == 2, window.status.toolTip()
    assert set(source.iterdir()) == set(originals)
    window.preview.forward.click()
    wait()
    assert window.page == 1
    window.inputs.setCurrentRow(1)
    window.shift(-1)
    wait()
    assert window.files == [b, a]
    snap(window, "editor")
    window.confirm_button.click()
    window.confirm_button.click()
    wait()
    pdf = window.saved
    assert pdf and pdf.parent == source and len(PdfReader(pdf).pages) == 2
    assert len(list(source.glob("*.pdf"))) == 1
    red, green, blue = page_image(pdf, 0, 600).getpixel((8, 8))
    assert green > red and green > blue, "page order"
    passed(
        "JPG + PNG drag, preview, reorder, duplicate confirmation and actual PDF pixels"
    )
    next_input = target / b.name
    next_input.write_bytes(b.read_bytes())
    existing = next_input.with_suffix(".pdf")
    existing.write_bytes(b"keep this file")
    drop(window, [next_input], QPoint(320, 120))
    assert window.files == [next_input] and window.product.count == 1
    assert window.directory == target and not window.saved
    expected = target / (b.stem + " (1).pdf")
    assert not expected.exists()
    window.confirm_button.click()
    wait()
    assert window.saved == expected and len(PdfReader(expected).pages) == 1
    assert existing.read_bytes() == b"keep this file"
    window.home()
    passed(
        "new drop after export isolates files and destination, confirms once without overwriting"
    )
    from workflow_checks import check_workflow

    check_workflow(window, root, wait, passed)
    from PySide6.QtCore import QTimer
    from PySide6.QtWidgets import QListWidget, QPushButton

    window.start([pdf], "merge")
    wait()

    def order():
        modal = app.activeModalWidget()
        if modal:
            view = modal.findChild(QListWidget)
            view.setCurrentRow(1)
            for title in ("右转", "复制"):
                next(
                    b for b in modal.findChildren(QPushButton) if b.text() == title
                ).click()
            snap(modal, "board")
            modal.accept()

    QTimer.singleShot(250, order)
    window.arrange.click()
    wait()
    assert window.product.count == 3 and [
        p.rotation for p in PdfReader(window.product.source).pages
    ] == [0, 90, 90]
    window.home()
    passed("page board duplicate, rotation and applied PDF page order")
    assert selection("2,1-2", 2) == [1, 0, 1]
    for entry in ["0", "3", "1-0", "-1", "1,", "1-x"]:
        try:
            selection(entry, 2)
            raise AssertionError(entry)
        except ValueError:
            pass
    passed("selection and invalid ranges")
    work = Workspace()
    from features import MORE

    for tool in TOOLS.keys() - MORE.keys():
        if tool == "text":
            continue
        result = work.build([pdf], Options(tool))
        assert result.render(0).width > 0
        path = publish(result, target)
        if tool in {"png", "jpg", "split"}:
            assert sorted(x.stem for x in path.iterdir()) == ["001", "002"]
            if tool == "split":
                assert len(PdfReader(path / "002.pdf").pages) == 1
        elif tool == "long":
            with Image.open(path) as im:
                assert im.height > im.width * 2
        else:
            reader = PdfReader(path)
            assert len(reader.pages) == (1 if tool in {"join", "grid"} else 2)
            page = reader.pages[0]
            if tool == "crop":
                assert (
                    abs(float(page.cropbox.width) / float(page.mediabox.width) - 0.9)
                    < 0.001
                )
            if tool == "join":
                assert abs(float(page.mediabox.height) - 1060) < 0.01
            if tool == "rotate":
                assert page.rotation == 90
            if tool == "clean":
                assert not reader.metadata
            if tool == "reverse":
                red, green, blue = page_image(path, 0, 600).getpixel((8, 8))
                assert blue > green and blue > red
        passed(tool + " output read back")
    result = work.build([pdf, pdf], Options("join", "2,3", choice=1))
    assert abs(float(PdfReader(result.source).pages[0].mediabox.width) - 800) < 0.01
    first = publish(result, target)
    second = publish(result, target)
    assert first != second and first.read_bytes() == second.read_bytes()
    passed("horizontal join, mixed ranges and safe duplicate names")
    batch = work.build([pdf], Options("split"))
    batches = target / "批量导出"
    batches.mkdir()
    first = publish(batch, batches)
    (first / "001.pdf").write_bytes(b"original")
    second = publish(batch, batches)
    assert second.name == first.name + " (1)"
    assert (first / "001.pdf").read_bytes() == b"original"
    assert len(PdfReader(second / "001.pdf").pages) == 1
    passed(
        "duplicate batch folder preserves previous contents and saves separate results"
    )
    protected = PdfWriter()
    protected.add_blank_page(width=100, height=120)
    protected.encrypt("test-document")
    protected.write(str(root / "locked.pdf"))
    try:
        work.build([root / "locked.pdf"], Options())
        raise AssertionError("encrypted input")
    except ValueError:
        pass
    passed("encrypted PDF rejected")
    wheel = window.wheel
    assert [
        sector(*xy) for xy in [(0, -110), (110, 0), (0, 110), (-110, 0), (0, 0)]
    ] == [0, 2, 4, 6, None]
    wheel.origin = QPoint(162, 162)
    wheel.show()
    wheel.track(QPoint(162, 52))
    snap(wheel, "wheel")
    drop(wheel, [a, b], QPoint(162, 52))
    assert window.quick and not window.isVisible() and window.card.isVisible()
    window.card.preview.forward.click()
    wait()
    window.card.save.buttons[1].click()
    assert window.place == 1
    window.card.save.buttons[2].click()
    assert window.place == 2
    window.card.save.buttons[0].click()
    assert window.directory == source
    choose = QFileDialog.getExistingDirectory
    try:
        QFileDialog.getExistingDirectory = lambda *args: str(target)
        window.card.save.buttons[3].click()
        QFileDialog.getExistingDirectory = lambda *args: ""
        window.card.save.buttons[3].click()
    finally:
        QFileDialog.getExistingDirectory = choose
    assert window.directory == target and window.page == 1
    snap(window.card, "preview")
    window.card.details.click()
    assert not window.quick and window.page == 1 and window.directory == target
    window.home()
    passed(
        "wheel hit testing, Qt drag/drop, tray preview, quick destinations, chooser cancel and edit handoff"
    )
    window.start([pdf], "crop", True)
    wait()
    assert not window.isVisible() and window.product
    window.directory = root / "missing"
    window.card.confirm.click()
    wait()
    assert not window.saved and window.product
    window.directory = window.work.root
    window.card.confirm.click()
    wait()
    assert not window.saved and window.product and "临时目录" in window.status.toolTip()
    passed(
        "temporary workspace rejected as export destination without losing preview result"
    )
    window.card.save.buttons[0].click()
    window.card.confirm.click()
    wait()
    assert window.saved and window.saved.is_file() and not window.isVisible()
    passed("invalid folder, retry, confirm without opening editor")
    assert wheel.available()
    wheel.show()
    drop(wheel, [next_input], QPoint(162, 52))
    assert window.quick and not window.saved and window.files == [next_input]
    assert window.directory == target and not wheel.available()
    window.card.details.click()
    drop(window, [a], QPoint(320, 120))
    assert window.files == [next_input, a] and window.product.count == 2
    window.home()
    passed(
        "wheel reopens after save and unconfirmed tasks still accept additional inputs"
    )
    import sys

    from features import GROUPS

    fixture = Path(getattr(sys, "_MEIPASS", Path(__file__).parent)) / "fixture.png"
    from PySide6.QtCore import QStandardPaths
    from PySide6.QtGui import QImage

    clipboard = QMimeData()
    clipboard.setImageData(QImage(str(fixture)))
    window.paste_input(clipboard, "text", True)
    wait()
    assert window.quick and not window.isVisible() and window.card.isVisible()
    assert window.product and "文档" in window.product.proof[0]
    assert not window.saved and not window.card.save.buttons[0].isEnabled()
    assert window.directory == Path(
        QStandardPaths.writableLocation(QStandardPaths.DownloadLocation)
    )
    picture = window.files[0]
    assert picture.exists()
    window.paste_input(clipboard, "pdf", True)
    assert window.files == [picture] and window.tools.currentData() == "text"
    window.card.close_button.click()
    assert not picture.exists()
    clipboard.setUrls([QUrl.fromLocalFile(str(a)), QUrl.fromLocalFile(str(b))])
    window.paste_input(clipboard, "pdf", True)
    wait()
    assert window.files == [a, b] and window.product.count == 2
    assert window.card.save.buttons[0].isEnabled() and window.directory == source
    window.home()
    passed(
        "tray paste recognizes a screenshot without saving and prefers actual files over clipboard thumbnails"
    )
    assert set(" ".join(GROUPS.values()).split()) == set(TOOLS)
    window.search.setText("OCR")
    assert "text" in window.matches and window.tiles["text"].isVisibleTo(
        window.stack.widget(0)
    )
    window.category("常用")
    sample = source / "中英识别样张.png"
    sample.write_bytes(fixture.read_bytes())
    fixture = sample
    wheel.origin = QPoint(162, 162)
    wheel.show()
    wheel.track(QPoint(88, 88))
    drop(wheel, [fixture], QPoint(88, 88))
    assert window.quick and window.product and window.card.copy.isVisible(), (
        window.status.toolTip()
    )
    assert "文档" in window.card.preview.transcript.toPlainText()
    snap(window.card, "ocr-tray")
    window.card.details.click()
    wait()
    assert window.review.isVisible()
    snap(window, "ocr")
    window.add_region((0, 0, 1, 0.31))
    wait()
    assert (
        window.product
        and "文档" in window.product.proof[0]
        and "2026" not in window.product.proof[0]
    ), window.status.toolTip()
    window.undo.click()
    wait()
    from PySide6.QtCore import QTimer
    from PySide6.QtWidgets import QPlainTextEdit

    def proof():
        modal = app.activeModalWidget()
        if modal is not None:
            modal.findChild(QPlainTextEdit).setPlainText("校对完成 2026")
            modal.accept()

    QTimer.singleShot(150, proof)
    window.review.click()
    wait()
    assert window.product.source.read_text(encoding="utf-8-sig") == "校对完成 2026"
    passed(
        "all tool groups, wheel OCR, tray text, region OCR, undo and edited TXT readback"
    )
    from openpyxl import load_workbook

    window.tools.setCurrentIndex(window.tools.findData("xlsx"))
    wait()
    assert window.product.proof == ("校对完成 2026",)
    window.variant.setCurrentIndex(1)
    wait()
    assert load_workbook(window.product.source).active["A1"].value == "校对完成 2026"
    passed("OCR corrections survive editable format and Excel layout changes")
    window.add_region((0, 0, 1, 0.31))
    wait()
    assert "文档" in window.product.proof[0] and window.copy_previous.isVisible()
    window.undo.click()
    wait()
    assert window.product.proof == ("校对完成 2026",)
    window.force.setChecked(True)
    wait()
    assert "文档" in window.product.proof[0]
    window.force.setChecked(False)
    wait()
    assert window.product.proof == ("校对完成 2026",)
    window.append_files([a])
    window.pages.setText("2")
    wait()
    assert window.product.count == 1 and "校对完成" not in window.product.proof[0]
    window.home()
    assert not window.corrections
    passed(
        "OCR drafts paused on region, recognition mode or input change and cleared on return"
    )
    window.start([fixture, fixture], "searchable")
    window.home()
    wait()
    assert not window.files and not window.saved
    passed("OCR cancellation leaves no result")
    window.start([fixture], "redact")
    wait()
    assert window.draft and not window.product and not window.confirm_button.isEnabled()
    window.add_region((0, 0, 0.5, 0.5))
    wait()
    assert window.product and window.confirm_button.isEnabled()
    window.home()
    passed("redaction cannot export before selecting a region")
    from word_checks import run_word_checks

    run_word_checks(root, passed)
    if office_path() or window.word_engine == "Microsoft Word":
        drop(window.tiles["pdf"], [doc], QPoint(20, 20))
        assert window.product and window.product.count == 2, window.status.toolTip()
        assert window.word_engine in window.status.text(), window.status.text()
        assert not doc.with_suffix(".pdf").exists()
        window.confirm_button.click()
        wait()
        assert window.saved and window.saved.name == doc.stem + ".pdf"
        assert len(PdfReader(window.saved).pages) == 2
        txt = work.build([window.saved], Options("text"))
        text = txt.source.read_text(encoding="utf-8-sig")
        assert "Alpha" in text and "Beta" in text
        passed(
            "DOCX to two-page PDF, extracted text, isolated Office profile and Unicode paths"
        )
        window.home()
        sample = root / "会 议 #1.docx"
        word_sample(sample)
        window.start([doc, sample, doc], "pdf", True)
        wait()
        assert window.product and window.product.count == 6, window.status.toolTip()
        assert window.word_engine in window.card.name.toolTip()
        assert window.product.source.is_dir()
        window.card.preview.forward.click()
        wait()
        assert (
            "季度计划.pdf" in window.card.name.text()
            and "2/2" in window.card.name.text()
        )
        window.card.preview.forward.click()
        wait()
        assert (
            "会 议 #1.pdf" in window.card.name.text()
            and "1/2" in window.card.name.text()
        )
        window.directory = target
        window.card.confirm.click()
        wait()
        for name in ("季度计划.pdf", "会 议 #1.pdf", "季度计划 (1).pdf"):
            reader = PdfReader(window.saved / name)
            assert len(reader.pages) == 2 and "Beta" in reader.pages[1].extract_text()
        window.home()
        passed(
            "batch DOCX with spaces, Unicode and repeats has correct document and page boundaries"
        )
    else:
        try:
            work.build([doc], Options())
            raise AssertionError("Office required")
        except ValueError as error:
            assert "LibreOffice" in str(error)
        passed("lite mode prompts for LibreOffice")
    if (ROOT / "Office").is_dir():
        assert office_path() and "Office" in Path(office_path()).parts
    for path, digest in originals.items():
        assert hashlib.sha256(path.read_bytes()).digest() == digest
    from extended_checks import exercise, office_tests, studio_tests
    from office_checks import run_office_checks

    searchable = exercise(work, root, passed)
    office_tests(work, root, searchable, passed)
    studio_tests(work, root, searchable, passed)
    run_office_checks(work, root, passed)
    window.home()
    exercise_svg(work, root, passed)
    fixture = svg_fixture(root)
    window.search.setText("svg")
    assert window.matches[:3] == ["jpg", "png", "pdf"]
    window.search.clear()
    drop(window, [fixture], QPoint(310, 110))
    assert window.tools.currentData() == "jpg" and window.product.name.endswith(".jpg")
    assert not window.saved
    window.home()
    wheel.origin = QPoint(162, 162)
    wheel.show()
    drop(wheel, [fixture], QPoint(236, 88))
    assert window.quick and window.product and window.product.name.endswith(".jpg"), (
        window.status.toolTip()
    )
    assert not window.saved and window.card.isVisible() and not window.isVisible()
    snap(window.card, "svg")
    window.directory = target
    window.card.confirm.click()
    wait()
    assert window.saved.parent == target and Image.open(window.saved).format == "JPEG"
    window.home()
    passed("SVG drop and actual wheel JPG preview, confirm once and read back")
    work.close()
    assert not work.root.exists()
    window.quit()
    passed("originals unchanged, temporary workspace removed")


def run(app):
    destination = os.environ.get("TOOLKIT_REPORT")
    output = Path(destination).absolute() if destination else None
    if output:
        output.mkdir(parents=True, exist_ok=True)
    with (
        TemporaryDirectory(prefix="ft-test-", ignore_cleanup_errors=True) as temp,
        ((output or Path(temp)) / "results.txt").open("w", encoding="utf-8") as log,
    ):
        try:
            test(app, Path(temp), log, output)
            log.write("OK\n")
            return 0
        except Exception:  # noqa: BLE001 - record the trace for a packaged GUI run
            traceback.print_exc(file=log)
            return 1
