"""Generate other writers' OOXML, exercise the Swift reader/writer and reopen all outputs."""
import argparse
import hashlib
from io import BytesIO
import os
from pathlib import Path
import subprocess
import tempfile
from zipfile import ZipFile

from docx import Document
from docx.enum.section import WD_ORIENT
from docx.shared import Inches
from openpyxl import Workbook, load_workbook
from openpyxl.comments import Comment
from openpyxl.worksheet.table import Table
from openpyxl.workbook.defined_name import DefinedName
from PIL import Image
from pptx import Presentation
from pptx.chart.data import CategoryChartData
from pptx.enum.chart import XL_CHART_TYPE
from pptx.util import Inches as SlideInches

ROOT = Path(__file__).resolve().parents[1]


def create(folder, i):
    label = f"单据 {i:03d}"
    text = f"{i:06d}"
    picture = BytesIO()
    Image.new("RGB", (120, 42), (i * 2, 110, 230 - i)).save(picture, "PNG")

    doc = Document()
    section = doc.sections[0]
    if i % 2 == 0:
        section.orientation = WD_ORIENT.LANDSCAPE
        section.page_width, section.page_height = section.page_height, section.page_width
    section.header.paragraphs[0].text = "附件 " + text
    section.footer.paragraphs[0].text = "留档 " + text
    doc.add_heading(label, 1)
    doc.add_paragraph("核对编号", style="List Number")
    row = doc.add_table(rows=1, cols=2).rows[0]
    row.cells[0].text = text
    row.cells[1].text = str(7 * i)
    picture.seek(0)
    doc.add_picture(picture, width=Inches(1))
    doc.save(folder / f"{i}.docx")

    wb = Workbook()
    detail = wb.active
    detail.title = "发货'清单"
    detail.append(["单据", "件数"])
    detail.append([text, 7 * i])
    detail["A2"].comment = Comment(label, "Test")
    detail["B2"].number_format = "0.000" if i % 2 else "0.0"
    detail.add_table(Table(displayName="Delivery", ref="A1:B2"))
    wb.defined_names.add(DefinedName("Rate", attr_text=str(i)))
    summary = wb.create_sheet("汇总")
    summary["A1"] = "='发货''清单'!B2*Rate"
    summary["B1"] = "=SUM(Delivery[件数])"
    wb.create_sheet("草稿")["A1"] = "HIDDEN " + text
    wb["草稿"].sheet_state = "veryHidden"
    wb.save(folder / f"{i}.xlsx")

    deck = Presentation()
    intro = deck.slides.add_slide(deck.slide_layouts[5])
    intro.shapes.title.text = label
    slide = deck.slides.add_slide(deck.slide_layouts[5])
    slide.shapes.title.text = "结算 " + text
    intro.notes_slide.notes_text_frame.text = "保留备注 " + text
    picture.seek(0)
    button = intro.shapes.add_picture(picture, SlideInches(1), SlideInches(3))
    button.click_action.target_slide = slide
    data = CategoryChartData()
    data.categories = ["一", "二", "三"]
    data.add_series("总额", [i, i + 2, i + 10])
    slide.shapes.add_chart(XL_CHART_TYPE.COLUMN_CLUSTERED, SlideInches(1), SlideInches(2),
                           SlideInches(6), SlideInches(4), data)
    deck.save(folder / f"{i}.pptx")
    return picture.getvalue()


def checked(reader, path):
    with ZipFile(path) as z:
        assert len(set(z.namelist())) == len(z.namelist()) and z.testzip() is None, path
    return reader(path)


def inspect(folder, images):
    n = len(images)
    word = checked(Document, folder / "combined.docx")
    book = checked(load_workbook, folder / "combined.xlsx")
    deck = checked(Presentation, folder / "combined.pptx")
    assert len(word.sections) == len(word.inline_shapes) == len(word.tables) == n
    assert len(book.sheetnames) == len(set(book.sheetnames)) == 3 * n
    assert len(deck.slides) == 2 * n
    pieces = {ext: sorted((folder / ext).glob("*." + ext)) for ext in ("docx", "xlsx", "pptx")}
    assert all(len(files) == n for files in pieces.values())

    def verify_sections(doc, index, i):
        section = doc.sections[index]
        assert section.header.paragraphs[0].text == f"附件 {i:06d}"
        assert section.footer.paragraphs[0].text == f"留档 {i:06d}"
        assert (section.orientation == WD_ORIENT.LANDSCAPE) == (i % 2 == 0)
        assert doc.tables[index].cell(0, 0).text == f"{i:06d}"
        assert doc.tables[index].cell(0, 1).text == str(7 * i)
        rel = doc.inline_shapes[index]._inline.graphic.graphicData.pic.blipFill.blip.embed
        assert doc.part.related_parts[rel].blob == images[i - 1]

    def verify_tables(wb, index, i):
        detail, summary = wb.worksheets[index:index + 2]
        assert detail["A2"].value == f"{i:06d}" and detail["A2"].comment.text == f"单据 {i:03d}"
        assert detail["B2"].number_format == ("0.000" if i % 2 else "0.0")
        assert detail["B2"].value == 7 * i
        cell = summary["A1"].value
        sheet = "'" + detail.title.replace("'", "''") + "'"
        assert cell.startswith("=" + sheet + "!B2*"), cell
        name = cell.split("*")[-1]
        assert wb.defined_names[name].attr_text == str(i)
        table = list(detail.tables)[0]
        assert summary["B1"].value == f"=SUM({table}[件数])"

    def verify_slides(ppt, index, i):
        intro, second = ppt.slides[index], ppt.slides[index + 1]
        assert intro.shapes.title.text == f"单据 {i:03d}"
        assert second.shapes.title.text == f"结算 {i:06d}"
        assert intro.notes_slide.notes_text_frame.text == f"保留备注 {i:06d}"
        assert intro.shapes[1].image.blob == images[i - 1]
        assert intro.shapes[1].click_action.target_slide == second
        assert list(second.shapes[1].chart.series[0].values) == [i, i + 2, i + 10]

    for j in range(n):
        i = j + 1
        split_doc = checked(Document, pieces["docx"][j])
        assert len(split_doc.sections) == len(split_doc.inline_shapes) == len(split_doc.tables) == 1
        verify_sections(word, j, i)
        verify_sections(split_doc, 0, i)
        split_book = checked(load_workbook, pieces["xlsx"][j])
        assert book.worksheets[j * 3 + 2].sheet_state == "veryHidden"
        assert len(split_book.sheetnames) == 2
        with ZipFile(pieces["xlsx"][j]) as package:
            assert all(b"HIDDEN " not in package.read(k) for k in package.namelist())
        verify_tables(book, j * 3, i)
        verify_tables(split_book, 0, i)
        split_deck = checked(Presentation, pieces["pptx"][j])
        assert len(split_deck.slides) == 2
        verify_slides(deck, 2 * j, i)
        verify_slides(split_deck, 0, i)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--count", type=int, default=5, help="2 to 100 source packages of each type")
    n = parser.parse_args().count
    if not 2 <= n <= 100 or not __debug__:
        parser.error("use --count 2 to 100 with Python assertions enabled")
    (ROOT / ".build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / ".build", prefix="writers-") as temp:
        directory = Path(temp)
        images = [create(directory, i) for i in range(1, n + 1)]
        originals = {file: hashlib.sha256(file.read_bytes()).digest() for file in directory.iterdir()}
        assert len(originals) == n * 3
        env = dict(os.environ, TOOLKIT_OFFICE_FIXTURES=str(directory), TOOLKIT_OFFICE_COUNT=str(n))
        subprocess.run([str(ROOT / "test.sh"), "assemblyguards"], cwd=ROOT, env=env, check=True)
        assert all(hashlib.sha256(x.read_bytes()).digest() == v for x, v in originals.items())
        inspect(directory, images)
        print(f"PASS  {3 * n} source files unchanged, {3 * (n + 1)} Office outputs checked by independent readers")


if __name__ == "__main__":
    main()
