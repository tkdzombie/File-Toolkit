"""Round-trip OCR and worksheet regressions for the frozen application."""

from engine import Options
from openpyxl import Workbook, load_workbook
from PIL import Image, ImageDraw
from pypdf import PdfReader, PdfWriter
from pypdf.generic import RectangleObject
from reportlab.pdfgen.canvas import Canvas


def _table(root):
    source = root / "原始 表格.pdf"
    canvas = Canvas(str(source), pagesize=(640, 800))
    for x, y, value in (
        (80, 600, "A"),
        (200, 600, "B"),
        (320, 600, "C"),
        (80, 500, "WHO"),
        (320, 500, "100"),
        (80, 100, "FOOTER"),
    ):
        canvas.drawString(x, y, value)
    # A translated form must be clipped in page coordinates too.
    canvas.beginForm("stamp")
    canvas.drawString(80, 660, "PRIVATE")
    canvas.endForm()
    canvas.translate(0, -500)
    canvas.doForm("stamp")
    canvas.showPage()
    canvas.save()
    cropped = root / "裁剪后.pdf"
    writer = PdfWriter()
    page = writer.add_page(PdfReader(source).pages[0])
    page.cropbox = RectangleObject((40, 300, 600, 800))
    writer.write(str(cropped))
    return cropped


def _cropped_table(work, pdf, passed):
    result = work.build([pdf], Options("xlsx"))
    assert "FOOTER" not in result.proof[0] and "PRIVATE" not in result.proof[0]
    book = load_workbook(result.source)
    assert list(book.active.values) == [("A", "B", "C"), ("WHO", None, "100")]
    book.close()
    passed("cropped text and transformed forms excluded, empty Excel column retained")


def _selections(work, pdf, passed):
    x, y, r, b = 0.03, 0.33, 0.18, 0.46
    for angle in (0, 90, 180, 270):
        options = Options(
            "text", choice=2, rotations=(angle,), regions=((0, (x, y, r, b)),)
        )
        result = work.build([pdf], options)
        assert result.proof == ("A",), (angle, result.proof)
        assert result.source.read_text(encoding="utf-8-sig") == "A"
        x, y, r, b = 1 - b, x, 1 - y, r
    passed("native text selection respects offset CropBox and all four rotations")


def _mixed_pages(work, root, passed):
    scan = root / "报价 扫描.png"
    image = Image.new("RGB", (1200, 480), "white")
    draw = ImageDraw.Draw(image)
    for y, row in enumerate(
        [("NAME", "QTY", "PRICE"), ("APPLE", "", "100"), ("ORANGE", "25", "350")]
    ):
        for x, value in zip((80, 400, 840), row):
            draw.text((x, 90 + 100 * y), value, fill="black", font_size=50)
    image.save(scan)
    pdf = root / "原文 空页 扫描.pdf"
    canvas = Canvas(str(pdf), pagesize=image.size)
    canvas.drawString(70, 410, "FIRST")
    canvas.showPage()
    canvas.showPage()
    canvas.drawImage(str(scan), 0, 0)
    canvas.showPage()
    canvas.save()
    try:
        work.build([pdf], Options("xlsx", pages="2"))
    except ValueError as error:
        assert "未识别到文字" in str(error)
    else:
        raise AssertionError("blank scan exported as a successful workbook")
    result = work.build([pdf], Options("xlsx", pages="3,2,1"))
    assert result.count == len(result.proof) == 3 and result.proof[1:] == ("", "FIRST")
    book = load_workbook(result.source)
    scan, blank, text = book.worksheets
    assert not list(blank.values) and text["A1"].value == "FIRST"
    assert scan["B2"].value is None and scan["C2"].value == "100", result.proof
    assert scan["B3"].value == "25" and scan["C3"].value == "350", result.proof
    book.close()
    passed("blank scan retry, reversed page order and OCR with a missing quantity")


def _workbook(path, rows):
    book = Workbook()
    for row in rows:
        book.active.append(row)
    book.save(path)
    return path


def _compare(work, root, passed):
    before = _workbook(root / "旧.xlsx", [["单号"], ["1001"], ["1002"]])
    after = _workbook(root / "新.xlsx", [["单号"], ["1002"], ["1003"]])
    result = work.build([before, after], Options("sheets", choice=4))
    book = load_workbook(result.source)
    assert list(book.active.values)[1:] == [
        ("1001", "删除", None, None, None),
        ("1003", "新增", None, None, None),
    ]
    book.close()
    passed("key-only sheet comparison reports both missing and added IDs")


def _group(work, root, passed):
    source = _workbook(
        root / "分组.xlsx",
        [
            ("名称", "编号", "分类"),
            ("甲", 0, "X"),
            ("乙", None, "X"),
            ("丙", False, "X"),
            ("丁", "空白", "X"),
            ("戊", "A B", "C"),
            ("己", "A", "B C"),
            ("庚", 0, "X"),
        ],
    )
    result = work.build([source], Options("sheets", choice=2, value="编号，分类"))
    book = load_workbook(result.source)
    groups = [tuple(row[0] for row in list(sheet.values)[1:]) for sheet in book]
    assert groups == [("甲", "庚"), ("乙",), ("丙",), ("丁",), ("戊",), ("己",)], groups
    book.close()
    passed("split by multiple keys separates zero, False, blank and colliding names")


def run_office_checks(work, root, passed):
    root = root / "识别与表格"
    root.mkdir(exist_ok=True)
    pdf = _table(root)
    _cropped_table(work, pdf, passed)
    _selections(work, pdf, passed)
    _mixed_pages(work, root, passed)
    _compare(work, root, passed)
    _group(work, root, passed)
