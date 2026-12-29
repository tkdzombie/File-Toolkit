"""Offline recognition, proof text, searchable overlays and document exports."""

import csv
import hashlib
import html
import itertools
import os
import re
from functools import lru_cache
from io import BytesIO

import pypdfium2 as pdfium
from engine import Product, page_image, render_page
from pypdf import PdfReader, PdfWriter
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.cidfonts import UnicodeCIDFont
from reportlab.pdfgen.canvas import Canvas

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


def _align(row, template, aspect):
    """Map a sparse row to a wider neighbour without moving later amounts left."""
    values = [""] * len(template)
    start = 0
    for x, y, r, b, text, _ in row:
        closest, best = None, 1.15
        for i in range(start, len(template)):
            left, top, right, bottom, *_ = template[i]
            # OCR boxes are normalised independently on each axis. Native
            # PDF text already uses points on both axes, so its aspect is 1.
            unit = max(b - y, bottom - top) * aspect
            if unit <= 0:
                continue
            distance = (
                min(abs(x - left), abs(r - right), abs(x + r - left - right) / 2) / unit
            )
            if distance < best:
                closest, best = i, distance
        if closest is None:
            return None
        values[closest] = text
        start = closest + 1
    return values


def rows(boxes, *, aspect=None):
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
    groups = [sorted(group) for group in groups]
    output = []
    for i, group in enumerate(groups):
        values = [item[4] for item in group]
        # Treat a lone run as a cell only between table rows, not as a title.
        inside_table = (
            0 < i < len(groups) - 1
            and len(groups[i - 1]) > 1
            and len(groups[i + 1]) > 1
        )
        if aspect and len(group) < 128 and (len(group) > 1 or inside_table):
            nearby = range(max(0, i - 4), min(len(groups), i + 5))
            for j in sorted(nearby, key=lambda j: abs(j - i)):
                other = groups[j]
                if len(values) < len(other) <= 128:
                    aligned = _align(group, other, aspect)
                    if aligned is not None:
                        values = aligned
        output.append("\t".join(values))
    return "\n".join(output)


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


def cell_rows(text, corrected=False):
    return [
        s.split("\t") if corrected or "\t" in s else re.split(r" {2,}", s)
        for s in text.splitlines()
        if s.strip() or (corrected and "\t" in s)
    ]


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


def export_text(folder, ext, pages, variant=0, pdf=None, corrected=False):
    from io import BytesIO

    path = folder / ("output." + ext)
    text = "\n\n".join(pages)
    if ext == "txt":
        path.write_text(text, encoding="utf-8-sig")
    elif ext == "csv":
        write_csv(path, cell_rows(text, corrected))
    elif ext == "xlsx":
        from openpyxl import Workbook

        book = Workbook()
        book.remove(book.active)
        first = None
        for n, body in enumerate(pages):
            cells = cell_rows(body, corrected)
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
        from pptx.enum.text import MSO_AUTO_SIZE
        from pptx.util import Pt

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


def _native_bounds(page, area):
    left, bottom, right, top = page.get_bbox()
    if not area:
        return left, bottom, right, top
    # The preview is top-down after page rotation. PDFium expects unrotated
    # coordinates in the original PDF, including the CropBox offset.
    x, y, r, b = area
    for _ in range(page.get_rotation() // 90):
        x, y, r, b = y, 1 - r, b, 1 - x
    width, height = right - left, top - bottom
    return left + x * width, top - b * height, left + r * width, top - y * height


def _page_bounds(obj):
    # Text inside a Form XObject is in that form's local coordinates.
    bounds = obj.get_bounds()
    parent = obj.container
    while parent is not None:
        bounds = parent.get_matrix().on_rect(*bounds)
        parent = parent.container
    return bounds


def read_pages(pdf, opt, cache):
    with pdf.open("rb") as source:
        key = hashlib.file_digest(source, "sha256").digest()
    pages, positions = [], []
    tabular = opt.tool in {"xlsx", "csv", "docx", "md", "html"}
    original_only = opt.tool == "text" and opt.choice == 2
    force_ocr = opt.force or (opt.tool in {"text", "searchable"} and opt.choice == 1)
    regions = dict(opt.regions)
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
            area = regions.get(i)
            bounds = _native_bounds(page, area)
            text = (
                ""
                if not original_only and (area or force_ocr)
                else textpage.get_text_bounded(*bounds).strip()
            )
            if text and tabular and not page.get_rotation():
                from pypdfium2 import raw

                parts = []
                left, bottom, right, top = bounds
                for obj in page.get_objects(
                    filter=[raw.FPDF_PAGEOBJ_TEXT], textpage=textpage
                ):
                    # get_objects includes text outside the visible page. Do
                    # not restore cropped content during table reconstruction.
                    x, y, r, t = _page_bounds(obj)
                    if r <= left or x >= right or t <= bottom or y >= top:
                        continue
                    if not (left <= x < r <= right and bottom <= y < t <= top):
                        parts.clear()  # A clipped run needs bounded extraction.
                        break
                    part = obj.extract().strip()
                    if part:
                        parts.append((x, -t, r, -y, part, 1))
                candidate = rows(parts, aspect=1)
                if "\t" in candidate:
                    # Some PDFs store a word as a series of separate glyphs.
                    # Keep native extraction when runs touch or overlap.
                    runs = sorted(parts, key=lambda b: (round(b[1]), b[0]))
                    crowded = any(
                        abs(a[1] - b[1]) < 1 and b[0] - a[2] < (a[3] - a[1]) * 0.4
                        for a, b in itertools.pairwise(runs)
                    )
                    if not crowded:
                        text = candidate
            textpage.close()
            page.close()
            boxes = []
            if not text and not original_only:
                token = (key, i, area)
                if token not in cache:
                    image = render_page(doc, i, edge)
                    if area:
                        image = image.crop(
                            tuple(int(v * d) for v, d in zip(area, image.size * 2))
                        )
                    cache[token] = recognize(image)
                boxes = cache[token]
                aspect = h / max(w, 1)
                if area:
                    aspect *= (area[3] - area[1]) / (area[2] - area[0])
                text = rows(boxes, aspect=aspect if tabular else None)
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

            def overlay(c, w, h, boxes=boxes):
                for x, y, r, b, text, _ in boxes:
                    fit_text(
                        c, text, x * w, (1 - b) * h, (r - x) * w, (b - y) * h, True
                    )

            layer(page, overlay)
        out = folder / "searchable.pdf"
        writer.write(str(out))
        return Product(out, name + ".pdf", (out,), len(pages), tuple(pages))
    ext = "txt" if kind == "text" else kind
    out = export_text(folder, ext, pages, variant, pdf, corrected=bool(opt.proof))
    return Product(
        out, name + "." + ext, (pdf,), len(pages), () if pictorial else tuple(pages)
    )
