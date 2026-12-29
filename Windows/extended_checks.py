import sys
from pathlib import Path
from zipfile import ZipFile

from engine import Options, page_image, publish
from pypdf import PdfReader


def exercise(work, root, passed):
    fixture = Path(getattr(sys, "_MEIPASS", Path(__file__).parent)) / "fixture.png"
    out = work.build([fixture], Options("text"))
    text = out.source.read_text(encoding="utf-8-sig")
    assert "文档识别测试" in text and "2026" in text and "商品\t数量" in text, repr(
        text
    )
    passed("offline Chinese + English OCR with numbers and table columns")
    search = work.build([fixture], Options("searchable"))
    result = publish(search, root)
    restored = PdfReader(result).pages[0].extract_text()
    assert "文档识别测试" in restored and "2026" in restored, repr(restored)
    assert page_image(result).tobytes() == page_image(work.input_pdf(fixture)).tobytes()
    passed(
        "searchable PDF retains identical pixels with an extractable Chinese text layer"
    )
    mixed = work.build([result, fixture], Options("searchable"))
    back = PdfReader(mixed.source)
    assert len(back.pages) == 2 and all(
        pg.extract_text().count("文档识别测试") == 1 for pg in back.pages
    )
    passed("mixed searchable + scan PDF adds one text layer per page")
    from openpyxl import load_workbook

    cells = load_workbook(work.build([fixture], Options("xlsx")).source).active
    assert cells["A3"].value == "商品" and cells["B3"].value == "数量"
    passed("image OCR to Excel preserves separate header cells")
    return result


def office_tests(work, root, pdf, passed):
    from docx import Document
    from engine import office_path
    from openpyxl import Workbook, load_workbook
    from pptx import Presentation

    for ext in ["docx", "xlsx", "pptx", "md", "rtf", "html", "csv"]:
        p = work.build([pdf], Options(ext, choice=int(ext == "pptx")))
        if ext == "docx":
            assert "文档" in Document(p.source).paragraphs[0].text
        elif ext == "pptx":
            assert "文档" in Presentation(p.source).slides[0].shapes[0].text
        elif ext == "xlsx":
            assert "文档" in load_workbook(p.source).active["A1"].value
        elif ext == "rtf":
            assert "\\u" in p.source.read_text(encoding="utf-8")
        else:
            assert "文档" in p.source.read_text(encoding="utf-8-sig")
        passed("scan to editable " + ext)
    for ext in ["pptx", "docx", "xlsx"]:
        files = []
        for n in range(2):
            f = root / f"第 {n} 份.{ext}"
            files.append(f)
            if ext == "pptx":
                obj = Presentation()
                slide = obj.slides.add_slide(obj.slide_layouts[0])
                slide.shapes.title.text = str(n)
                slide.shapes.add_picture(
                    str(
                        Path(getattr(sys, "_MEIPASS", Path(__file__).parent))
                        / "fixture.png"
                    ),
                    0,
                    100,
                    width=25000,
                )
            elif ext == "docx":
                obj = Document()
                obj.add_heading("Chapter " + str(n), level=1)
                obj.add_paragraph("Test")
            else:
                obj = Workbook()
                obj.active.append(["ID", "Value"])
                obj.active.append(["001", n])
            obj.save(f)
        merged = publish(work.build(files, Options("assembly")), root)
        if ext == "pptx":
            deck = Presentation(merged)
            assert [s.shapes.title.text for s in deck.slides] == ["0", "1"]
            assert deck.slides[1].shapes[-1].image.size[0] == 1080
        if ext == "docx":
            assert "Chapter 1" in [p.text for p in Document(merged).paragraphs]
        if ext == "xlsx":
            assert len(load_workbook(merged).sheetnames) == 2
        parts = work.build([merged], Options("assembly", choice=1))
        assert parts.source.is_dir() and len(list(parts.source.iterdir())) == 2, ext
        slim = work.build([merged], Options("slim"))
        assert slim.source.stat().st_size <= merged.stat().st_size
        passed(ext + " editable assembly, split and file size")
    for n in range(6):
        p = work.build(files, Options("sheets", choice=n))
        book = load_workbook(p.source)
        if n == 4:
            assert book.active["B2"].value == "修改"
        if n == 3:
            assert book.active["C2"].value == 1
        assert book.active.max_row > 1
    passed("sheet alignment, deduplication, grouping, match and field differences")
    if office_path():
        with ZipFile(
            work.build([root / "第 0 份.docx"], Options("format", choice=2)).source
        ) as z:
            assert "content.xml" in z.namelist()
        passed("DOCX to OpenDocument")


def studio_tests(work, root, pdf, passed):
    import zxingcpp
    from engine import TOOLS
    from features import MORE
    from office_tools import text_pdf
    from PIL import Image
    from reportlab.pdfgen.canvas import Canvas

    fixture = Path(getattr(sys, "_MEIPASS", Path(__file__).parent)) / "fixture.png"
    text = text_pdf("Original total\nSecond line", root / "text.pdf")
    form = root / "form.pdf"
    c = Canvas(str(form))
    c.acroForm.textfield(name="Amount", x=40, y=50, width=160, height=30)
    c.showPage()
    c.save()
    qr = root / "test.png"
    Image.fromarray(
        __import__("numpy").asarray(
            zxingcpp.write_barcode_to_image(
                zxingcpp.create_barcode("FT-2026", zxingcpp.BarcodeFormat.QRCode),
                scale=8,
            )
        )
    ).save(qr)
    mark = publish(work.build([text], Options("find", value="Original")), root)
    params = {
        "outline": {"value": "1 开始\n>1 子项"},
        "protect": {"value": "test password"},
        "sign": {"value": "Signed", "regions": ((0, (0.1, 0.1, 0.5, 0.15)),)},
        "redact": {"regions": ((0, (0, 0, 1, 0.32)),)},
        "find": {"value": "Original"},
        "edit": {"value": "Original", "replacement": "Updated"},
        "form": {"value": "Amount=123"},
        "resize": {"value": "600"},
    }
    special = {
        "codes": [qr],
        "form": [form],
        "highlights": [mark],
        "compare": [text, pdf],
        "visual": [text, pdf],
        "edit": [text],
        "find": [text],
        "redact": [text],
        "searchable": [fixture],
    }
    for tool in sorted(
        MORE.keys()
        - {
            "format",
            "assembly",
            "sheets",
            "slim",
            "docx",
            "xlsx",
            "pptx",
            "rtf",
            "md",
            "html",
            "csv",
        }
    ):
        p = work.build(special.get(tool, [pdf]), Options(tool, **params.get(tool, {})))
        assert p.render(0).width > 0
        if tool == "protect":
            reader = PdfReader(p.source)
            assert reader.is_encrypted and reader.decrypt("test password")
        elif tool == "codes":
            assert "FT-2026" in p.source.read_text(encoding="utf-8-sig")
        elif tool == "outline":
            assert PdfReader(p.source).outline[1][0].title == "子项"
        elif tool == "edit":
            body = PdfReader(p.source).pages[0].extract_text()
            assert "Updated" in body and "Original" not in body, body
        elif tool == "redact":
            assert not PdfReader(p.source).pages[0].extract_text()
            assert page_image(p.source).getpixel((30, 30)) == (0, 0, 0)
        elif tool == "form":
            assert PdfReader(p.source).get_fields()["Amount"]["/V"] == "123"
        elif tool == "slice":
            assert len(PdfReader(p.source).pages) == 2
        elif tool == "cutout":
            assert Image.open(p.source).getpixel((0, 0))[-1] == 0
        elif tool == "resize":
            assert Image.open(p.source).width == 600
        elif tool == "highlights":
            assert "Original" in p.source.read_text(encoding="utf-8-sig")
        elif tool == "compare":
            assert "Original" in p.source.read_text(encoding="utf-8")
        elif tool == "sign":
            assert "Signed" in PdfReader(p.source).pages[0].extract_text()
        passed(TOOLS[tool] + " · " + tool)
    for kind, var, val in [
        ("photo", 1, ""),
        ("scan", 4, ""),
        ("searchable", 1, ""),
        ("grid", 7, ""),
        ("merge", 1, ""),
        ("long", 1, ""),
        ("split", 2, ""),
        ("split", 4, "1000"),
        ("crop", 1, ""),
        ("compress", 3, ""),
    ]:
        out = work.build([pdf, pdf], Options(kind, choice=var, value=val))
        assert out.render(0).width > 0
    assert (
        work.build([form], Options("form", choice=1, value="Amount=123"))
        .render(0)
        .width
    )
    passed(
        "alternative variants including OCR scan, booklet, flatten, trim and size splitting"
    )
    from delivery import Delivery, finish

    joined = work.build([text, fixture], Options("merge"))
    final = finish(
        joined, Delivery("内部", True, True, True, True, False, "sample"), work.latest
    )
    reader = PdfReader(final.source)
    assert reader.decrypt("sample") and not reader.metadata
    assert (
        "内部" not in reader.pages[0].extract_text()
        and "内部" in reader.pages[1].extract_text()
    )
    assert final.render(1).width
    flat = finish(
        work.build([text], Options()), Delivery(flat=True, clean=True), work.latest
    )
    assert not PdfReader(flat.source).pages[0].extract_text()
    passed(
        "combined delivery: skip cover, page numbers, watermark, optimize, clean, flatten and password"
    )
    for v in (1, 2, 3, 4, 5):
        resized = work.build([fixture], Options("resize", choice=v, value="240x160"))
        assert resized.render(0).width == 240
    passed("JPG crop, PNG pad, TIFF and HEIC codecs")
