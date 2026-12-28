"""Offline recognition, proof text, searchable overlays and document exports."""

from functools import lru_cache
from io import BytesIO
import csv
import hashlib
import html
import re
import os

from pypdf import PdfReader, PdfWriter
import pypdfium2 as pdfium
from reportlab.pdfgen.canvas import Canvas
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.cidfonts import UnicodeCIDFont
from engine import Product, page_image

FONT = "STSong-Light"
pdfmetrics.registerFont(UnicodeCIDFont(FONT))


@lru_cache(maxsize=1)
def recognizer():
    from rapidocr_onnxruntime import RapidOCR

    return RapidOCR(
        intra_op_num_threads=min(os.cpu_count() or 1, 4), inter_op_num_threads=1
    )


def recognize(image):
    """Return normalized top-left coordinates, text and confidence, in reading order."""
    if max(image.size) > 2300 and max(image.size) > 2 * min(image.size):
        vertical = image.height > image.width
        length = max(image.size)
        items = []
        for start in range(0, length, 1600):
            lo = max(0, start - 120)
            hi = min(length, start + 1720)
            tile = image.crop(
                (0, lo, image.width, hi) if vertical else (lo, 0, hi, image.height)
            )
            for a, b, c, d, text, score in recognize(tile):
                if vertical:
                    b, d = ((lo + x * (hi - lo)) / length for x in (b, d))
                    center = (b + d) * length / 2
                else:
                    a, c = ((lo + x * (hi - lo)) / length for x in (a, c))
                    center = (a + c) * length / 2
                if start <= center < start + 1600:
                    items.append((a, b, c, d, text, score))
        return items
    if min(image.size) < 24 or max(image.size) > 6 * min(image.size):
        from PIL import ImageOps

        pad = max(24, int(max(image.size) / 10))
        return [
            (
                (x * (image.width + 2 * pad) - pad) / image.width,
                (y * (image.height + 2 * pad) - pad) / image.height,
                (r * (image.width + 2 * pad) - pad) / image.width,
                (b * (image.height + 2 * pad) - pad) / image.height,
                t,
                q,
            )
            for x, y, r, b, t, q in recognize(ImageOps.expand(image, pad, "white"))
        ]
    lines, _ = recognizer()(image)
    boxes = []
    for points, text, confidence in lines or []:
        x, y = zip(*points)
        boxes.append(
            (
                min(x) / image.width,
                min(y) / image.height,
                max(x) / image.width,
                max(y) / image.height,
                text.strip(),
                confidence,
            )
        )
    return boxes


def rows(boxes):
    groups = []
    for box in sorted(boxes, key=lambda b: (b[1] + b[3], b[0])):
        if groups:
            prev = groups[-1][0]
            if abs(box[1] + box[3] - prev[1] - prev[3]) < min(
                prev[3] - prev[1], box[3] - box[1]
            ):
                groups[-1].append(box)
                continue
        groups.append([box])
    return "\n".join("\t".join(b[4] for b in sorted(group)) for group in groups)


def layer(page, draw):
    left, bottom, right, top = map(float, page.cropbox)
    buf = BytesIO()
    canvas = Canvas(buf, pagesize=(right - left, top - bottom))
    draw(canvas, right - left, top - bottom)
    canvas.showPage()
    canvas.save()
    page.merge_translated_page(PdfReader(buf).pages[0], left, bottom)


def fit_text(c, text, x, y, w, h, hidden=False):
    size = max(1, h * 0.91)
    run = c.beginText(x, y + h * 0.12)
    run.setFont(FONT, size)
    run.setTextRenderMode(3 if hidden else 0)
    scale = w / max(1, pdfmetrics.stringWidth(text, FONT, size))
    run.setHorizScale(100 * (scale if hidden else min(1, scale)))
    run.textOut(text)
    c.drawText(run)


def safe_cell(value):
    if isinstance(value, str) and value.lstrip().startswith(
        ("=", "+", "-", "@", "＝", "＋", "－", "＠")
    ):
        return "'" + value
    return value


def write_csv(path, data):
    with path.open("w", encoding="utf-8-sig", newline="") as stream:
        csv.writer(stream).writerows([safe_cell(v) for v in row] for row in data)


def cell_rows(text):
    return [re.split(r"\t| {2,}", s) for s in text.splitlines() if s.strip()]


def add_rows(sheet, data, numeric=False):
    for row in data:
        values = []
        for value in row:
            if isinstance(value, str) and len(value) > 32767:
                raise ValueError("单元格超过 Excel 长度上限。")
            if (
                numeric
                and isinstance(value, str)
                and re.fullmatch(r"-?(0|[1-9]\d{0,12})(\.\d+)?", value)
            ):
                value = float(value)
            values.append(value)
        from openpyxl.cell import Cell

        cells = []
        for item in values:
            cell = Cell(sheet, value=item)
            if cell.data_type in ("f", "e"):
                cell.data_type = "s"
            cells.append(cell)
        sheet.append(cells)
    sheet.freeze_panes = "A2"
    sheet.auto_filter.ref = sheet.dimensions


def export_text(folder, ext, pages, variant=0, pdf=None):
    from io import BytesIO

    path = folder / ("output." + ext)
    text = "\n\n".join(pages)
    if ext == "txt":
        path.write_text(text, encoding="utf-8-sig")
    elif ext == "csv":
        write_csv(path, cell_rows(text))
    elif ext == "xlsx":
        from openpyxl import Workbook

        book = Workbook()
        book.remove(book.active)
        first = None
        for n, body in enumerate(pages):
            cells = cell_rows(body)
            if not variant or not n:
                sheet = book.create_sheet("汇总" if variant else f"第 {n + 1} 页")
            if variant and first and cells and cells[0] == first:
                cells = cells[1:]
            if cells and first is None:
                first = cells[0]
            add_rows(sheet, cells, variant == 2)
        book.save(path)
    elif ext == "docx":
        from docx import Document

        doc = Document()
        for n, body in enumerate(pages):
            if n:
                doc.add_page_break()
            if variant:
                sec = doc.sections[0]
                image = page_image(pdf, n, 2200)
                buf = BytesIO()
                image.save(buf, "PNG")
                width = min(
                    sec.page_width - sec.left_margin - sec.right_margin,
                    (sec.page_height - sec.top_margin - sec.bottom_margin - 450000)
                    * image.width
                    / image.height,
                )
                doc.add_picture(buf, width=int(width))
                continue
            table = None
            for row in cell_rows(body):
                if len(row) == 1:
                    table = None
                    doc.add_paragraph(row[0])
                else:
                    if table is None or len(table.columns) != len(row):
                        table = doc.add_table(rows=0, cols=len(row))
                        table.style = "Table Grid"
                    for cell, value in zip(table.add_row().cells, row):
                        cell.text = value
        doc.save(path)
    elif ext == "pptx":
        from pptx import Presentation
        from pptx.util import Pt
        from pptx.enum.text import MSO_AUTO_SIZE

        deck = Presentation()
        w, h = deck.slide_width, deck.slide_height
        for n, body in enumerate(pages):
            slide = deck.slides.add_slide(deck.slide_layouts[6])
            if variant:
                box = slide.shapes.add_textbox(Pt(20), Pt(20), w - Pt(40), h - Pt(40))
                box.text = body
                box.text_frame.word_wrap = True
                box.text_frame.auto_size = MSO_AUTO_SIZE.TEXT_TO_FIT_SHAPE
            else:
                image = page_image(pdf, n, 2200)
                buf = BytesIO()
                image.save(buf, "PNG")
                scale = min(w / image.width, h / image.height)
                a, b = int(image.width * scale), int(image.height * scale)
                slide.shapes.add_picture(buf, (w - a) // 2, (h - b) // 2, a, b)
        deck.save(path)
    elif ext == "rtf":
        raw = text.encode("utf-16-le")
        units = (
            int.from_bytes(raw[i : i + 2], "little", signed=True)
            for i in range(0, len(raw), 2)
        )
        body = "".join(
            r"\par " if x == 10 else r"\tab " if x == 9 else f"\\u{x}?" for x in units
        )
        path.write_text(r"{\rtf1\ansi\uc1 " + body + "}", encoding="ascii")
    elif ext in {"html", "md"}:
        parts = []
        for row in cell_rows(text):
            if ext == "html":
                parts.append(
                    "<tr>"
                    + "".join("<td>" + html.escape(cell) + "</td>" for cell in row)
                    + "</tr>"
                )
            else:
                line = " | ".join(html.escape(c).replace("|", r"\|") for c in row)
                if len(row) > 1:
                    if not parts or not parts[-1].startswith("| "):
                        line += " |\n| " + " | ".join(["---"] * len(row))
                    parts.append("| " + line + " |")
                else:
                    parts.append(line + "\n")
        head = (
            '<!doctype html><meta charset="utf-8"><style>td{padding:6px;white-space:pre-wrap}</style><table>'
            if ext == "html"
            else ""
        )
        path.write_text(
            head + "\n".join(parts) + ("</table>" if head else ""), encoding="utf-8"
        )
    return path


def read_pages(pdf, opt, cache):
    with pdf.open("rb") as source:
        key = hashlib.file_digest(source, "sha256").digest()
    pages, positions = [], []
    with pdfium.PdfDocument(pdf) as doc:
        for i in range(len(doc)):
            if getattr(cache, "cancelled", False):
                raise InterruptedError("已取消识别")
            if getattr(cache, "progress", None):
                cache.progress(i + 1, len(doc))
            page = doc[i]
            textpage = page.get_textpage()
            w, h = page.get_size()
            edge = min(11000, max(2000, round(max(w, h) / max(1, min(w, h)) * 900)))
            area = dict(opt.regions).get(i)
            text = (
                ""
                if area
                or opt.force
                or (opt.tool in {"text", "searchable"} and opt.choice == 1)
                else textpage.get_text_bounded().strip()
            )
            if (
                text
                and opt.tool in {"xlsx", "csv", "docx", "md", "html"}
                and not page.get_rotation()
            ):
                from pypdfium2 import raw

                parts = []
                for obj in page.get_objects(
                    filter=[raw.FPDF_PAGEOBJ_TEXT], textpage=textpage
                ):
                    part = obj.extract().strip()
                    if part:
                        x, y, r, t = obj.get_bounds()
                        parts.append((x, -t, r, -y, part, 1))
                if parts and any("\t" in row for row in rows(parts).splitlines()):
                    # Some PDFs store a word as a series of separate glyphs.
                    # Keep native extraction when runs touch or overlap.
                    runs = sorted(parts, key=lambda b: (round(b[1]), b[0]))
                    crowded = any(
                        abs(a[1] - b[1]) < 1 and b[0] - a[2] < (a[3] - a[1]) * 0.4
                        for a, b in zip(runs, runs[1:])
                    )
                    if not crowded:
                        text = rows(parts)
            textpage.close()
            page.close()
            boxes = []
            if not text and not (opt.tool == "text" and opt.choice == 2):
                token = (key, i, area)
                if token not in cache:
                    image = page_image(pdf, i, edge)
                    if area:
                        image = image.crop(
                            tuple(int(v * d) for v, d in zip(area, image.size * 2))
                        )
                    cache[token] = recognize(image)
                boxes = cache[token]
                text = rows(boxes)
            pages.append(text.replace("\r\n", "\n"))
            positions.append(boxes)
    return pages, positions


def convert(pdf, opt, folder, name, cache):
    kind, variant = opt.tool, opt.choice
    pictorial = (kind == "docx" and variant == 1) or (kind == "pptx" and variant == 0)
    if pictorial:
        pages = [""] * len(PdfReader(pdf).pages)
    else:
        pages, positions = read_pages(pdf, opt, cache)
        if opt.proof:
            if len(opt.proof) != len(pages):
                raise ValueError("页数有变化，请重新校对。")
            pages = list(opt.proof)
        if not any(p.strip() for p in pages):
            raise ValueError("未识别到文字，请换用清晰的扫描件或调整选区。")
    if kind == "searchable":
        writer = PdfWriter()
        writer.append(PdfReader(pdf))
        for page, boxes in zip(writer.pages, positions):
            if not boxes:
                continue
            if page.rotation:
                page.transfer_rotation_to_content()

            def overlay(c, w, h):
                for x, y, r, b, text, _ in boxes:
                    fit_text(
                        c, text, x * w, (1 - b) * h, (r - x) * w, (b - y) * h, True
                    )

            layer(page, overlay)
        out = folder / "searchable.pdf"
        writer.write(str(out))
        return Product(out, name + ".pdf", (out,), len(pages), tuple(pages))
    ext = "txt" if kind == "text" else kind
    out = export_text(folder, ext, pages, variant, pdf)
    return Product(
        out, name + "." + ext, (pdf,), len(pages), () if pictorial else tuple(pages)
    )
