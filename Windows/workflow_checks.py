"""End-to-end tasks from the editor and tray, run against the packaged app."""

import os

from PIL import Image
from pypdf import PdfReader

from engine import page_image
from quickwheel import auto_tool


def check_workflow(window, root, wait, passed):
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
    passed(
        "replaced original blocks export, refresh retains destination and shows the latest pixels"
    )
    left, right = documents / "甲", documents / "乙"
    left.mkdir()
    right.mkdir()
    for folder, text in ((left, "Alpha"), (right, "Beta")):
        (folder / "合同.txt").write_text(text, encoding="utf-8")
    files = [left / "合同.txt", right / "合同.txt"]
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
    window.card.details.click()
    assert window.output.field.text() == "发给客户 · 定稿"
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
    window.saved.write_bytes(b"new edition")
    window.share.click()
    wait()
    assert "变化" in window.status.toolTip()
    window.home()
    passed(
        "tray to editor rename, path rejection, no duplicate extension and no overwrite"
    )


def check_table_review(window, files, out, wait, passed):
    from openpyxl import load_workbook
    from PySide6.QtCore import QTimer
    from PySide6.QtWidgets import QApplication, QComboBox, QTableView, QPushButton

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
