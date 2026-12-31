"""Synthetic Word pagination checks for both editions, including machines without Office."""

import sys
from unittest.mock import Mock, call, patch
from zipfile import ZipFile

import word_pdf
from docx import Document
from docx.shared import Mm, Pt
from engine import Options, Workspace, office_path, office_pdf
from PIL import Image
from pypdf import PdfReader
from reportlab.pdfgen.canvas import Canvas


def sample(root):
    picture = root / "image.png"
    Image.new("RGB", (360, 200), "#3678ce").save(picture)
    doc = Document()
    section = doc.sections[0]
    section.page_width, section.page_height = Mm(210), Mm(297)
    section.top_margin = section.bottom_margin = Mm(25)
    for i in range(23):
        fmt = doc.add_paragraph(f"Body {i + 1}").paragraph_format
        fmt.space_after, fmt.line_spacing = Pt(0), Pt(20)
    doc.add_picture(str(picture), width=Mm(120))
    doc.paragraphs[-1].paragraph_format.keep_with_next = True
    doc.add_paragraph("Figure 2")
    doc.add_page_break()
    doc.add_paragraph("Next section")
    path = root / "插图 #1.DOCX"
    doc.save(path)
    return path


def run_word_checks(root, passed):
    root = root / "Word export"
    root.mkdir()
    source = sample(root)
    app = Mock(Visible=False, Name="Microsoft Word")
    app.Documents.Count = 0
    document = app.Documents.Open.return_value
    document.ComputeStatistics.return_value = 2
    assert word_pdf._export(app, [source]) == [2]
    assert app.AutomationSecurity == 3
    app.Documents.Open.assert_called_once_with(str(source), False, True, False)
    assert document.method_calls == [
        call.Repaginate(),
        call.ComputeStatistics(2),
        call.ExportAsFixedFormat(str(source.with_suffix(".pdf")), 17, False, 0),
        call.Close(0),
    ]
    app.Quit.assert_called_once_with(0)
    app.reset_mock()
    document.ExportAsFixedFormat.side_effect = RuntimeError("export interrupted")
    try:
        word_pdf._export(app, [source])
    except RuntimeError:
        document.Close.assert_called_once_with(0)
        app.Quit.assert_called_once_with(0)
    else:
        raise AssertionError("Word error was ignored")
    passed(
        "Word COM simulation · read-only open, repaginate, page count and cleanup on export error"
    )
    originals = {source: source.read_bytes()}
    if office_path():
        legacy = office_pdf(source, root / "legacy", "doc")
        originals[legacy] = legacy.read_bytes()

    # Substitute only the external Word process. Exercise the real import,
    # validation, PDF reader, batch ordering and publication paths.
    exported = []

    def render(copies):
        for item in copies:
            assert item not in originals and item.read_bytes() in originals.values()
            pdf = item.with_suffix(".pdf")
            canvas = Canvas(str(pdf))
            canvas.drawString(60, 65, "Figure 2")
            canvas.showPage()
            canvas.drawString(60, 740, "Next section")
            canvas.save()
            exported.append(pdf.read_bytes())
        return [2] * len(copies)

    work = Workspace(word_engine="Microsoft Word")
    try:
        with patch("word_pdf.run_word", render):
            first = work.build([source], Options())
            assert first.count == 2 and first.source.read_bytes() == exported[0]
            batch = work.individual_pdfs([*originals, source], None)
            assert batch.count == 2 * (len(originals) + 1)
            assert batch.views[-1].read_bytes() == exported[0]
            assert len(exported) == len(originals)
            page = work.build([source], Options("pdf", pages="2"))
            assert (
                page.count == 1
                and "Next section" in PdfReader(page.source).pages[0].extract_text()
            )
        assert all(f.read_bytes() == content for f, content in originals.items())
        passed(
            "Word process simulation · original PDF bytes, repeated batch, manual break and page selection"
        )
    finally:
        work.close()

    def mismatch(copies):
        render(copies)
        return [1] * len(copies)

    for item in originals:
        work = Workspace(word_engine=word_pdf.WORD)
        try:
            with patch("word_pdf.run_word", mismatch):
                try:
                    work.build([item], Options())
                except ValueError as exc:
                    assert "1 页" in str(exc) and "2 页" in str(exc)
                else:
                    raise AssertionError("published an extra page")
            assert not work.cache
        finally:
            work.close()
    passed("Word reports one page and PDF has two · stopped without switching engines")

    linked = root / "linked.docx"
    linked.write_bytes(source.read_bytes())
    with ZipFile(linked, "a") as package:
        package.writestr(
            "word/_rels/header1.xml.rels",
            '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            '<Relationship Id="rId1" Type="image" Target="image.png" TargetMode="External"/>'
            "</Relationships>",
        )
    work = Workspace(word_engine=word_pdf.WORD)
    try:
        with patch(
            "word_pdf.run_word", side_effect=AssertionError("opened linked input")
        ):
            try:
                work.individual_pdfs([source, linked], None)
            except ValueError as exc:
                assert "外部资源" in str(exc)
            else:
                raise AssertionError("accepted linked document")
        assert not work.cache
    finally:
        work.close()
    passed("linked Word resources blocked before COM launch")

    if sys.platform == "win32":
        import pythoncom
        from win32com.client import DispatchEx

        assert callable(DispatchEx) and pythoncom.CLSCTX_LOCAL_SERVER
        passed("Windows COM libraries loaded")
        if not word_pdf.installed():
            try:
                word_pdf.run_word([source])
            except ValueError as exc:
                assert "未检测到 Microsoft Word" in str(exc)
            else:
                raise AssertionError("unexpected Word export")
            passed(
                "Word not installed · isolated worker reported unavailable, native pagination skipped"
            )
            return
        work = Workspace(word_engine=word_pdf.WORD)
        try:
            for item, original in originals.items():
                product = work.build([item], Options())
                pages = PdfReader(product.source).pages
                assert len(pages) == 2
                assert "Figure 2" in pages[0].extract_text()
                assert "Next section" in pages[1].extract_text()
                assert item.read_bytes() == original
                passed(
                    "Microsoft Word desktop · pagination verified for " + item.suffix
                )
        finally:
            work.close()
