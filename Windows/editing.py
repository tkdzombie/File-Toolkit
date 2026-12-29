"""Review markup, native text-object changes, form filling and image-only redaction."""

from pathlib import Path

import pypdfium2 as pdfium
from engine import Product, page_image
from imaging import pixels, raster
from PIL import Image, ImageDraw
from pypdf import PdfReader, PdfWriter
from pypdf.annotations import Highlight, Text
from pypdf.generic import ArrayObject, FloatObject, NameObject, TextStringObject
from pypdfium2 import raw
from recognition import FONT, export_text, fit_text, layer, recognize
from reportlab.lib.utils import ImageReader


def hits(pdf, query):
    regions = {}
    with pdfium.PdfDocument(pdf) as doc:
        for i in range(len(doc)):
            page = doc[i]
            left, bottom, right, top = page.get_bbox()
            tp = page.get_textpage()
            search = tp.search(query, match_case=True)
            found = []
            while match := search.get_next():
                for j in range(tp.count_rects(*match)):
                    x, y, r, t = tp.get_rect(j)
                    found.append(
                        (
                            (x - left) / (right - left),
                            (top - t) / (top - bottom),
                            (r - left) / (right - left),
                            (top - y) / (top - bottom),
                        )
                    )
            if not tp.get_text_bounded().strip():
                found = [
                    tuple(b[:4])
                    for b in recognize(page_image(pdf, i, 2000))
                    if query in b[4]
                ]
            if found:
                regions[i] = found
            search.close()
            tp.close()
            page.close()
    if not regions:
        raise ValueError("未找到匹配内容。")
    return regions


def replace_objects(pdf, opt, folder):
    """Delete matching top-level objects, then put the new text in the same rectangle."""
    updated = folder / "base.pdf"
    changes = {}
    with pdfium.PdfDocument(pdf) as doc:
        for i in range(len(doc)):
            page = doc[i]
            tp = page.get_textpage()
            found = []
            for obj in page.get_objects(
                filter=[raw.FPDF_PAGEOBJ_TEXT], max_depth=1, textpage=tp
            ):
                text = obj.extract()
                if opt.value in text and raw.FPDFTextObj_GetTextRenderMode(obj) != 3:
                    found.append(
                        (
                            obj,
                            obj.get_bounds(),
                            text.replace(opt.value, opt.replacement),
                        )
                    )
            tp.close()
            if found:
                changes[i] = []
                for obj, box, text in found:
                    page.remove_obj(obj)
                    obj.close()
                    changes[i].append((box, text))
                page.gen_content()
            page.close()
        if not changes:
            raise ValueError("找不到可编辑的文字对象。扫描件可选白底替换。")
        doc.save(updated)
    writer = PdfWriter()
    writer.append(PdfReader(updated))
    for i, items in changes.items():
        page = writer.pages[i]
        x, y = map(float, page.cropbox.lower_left)

        def draw(c, w, h, items=items, x=x, y=y):
            for (a, b, r, t), value in items:
                fit_text(c, value, a - x, b - y, r - a, t - b)

        layer(page, draw)
    return writer


def annotate(writer, opt, regions):
    for i, boxes in regions.items():
        page = writer.pages[i]
        left, low, right, top = map(float, page.cropbox)
        w, h = right - left, top - low
        for a, b, c, d in boxes:
            x, y, r, t = left + a * w, top - d * h, left + c * w, top - b * h
            if opt.choice == 6:
                annotation = Text(
                    rect=(x, y, x + 18, y + 18), text=opt.replacement or opt.value
                )
            else:
                quad = ArrayObject([FloatObject(n) for n in (x, t, r, t, x, y, r, y)])
                annotation = Highlight(
                    rect=(x, y, r, t), quad_points=quad, highlight_color="ffe133"
                )
                if opt.choice in (4, 5):
                    annotation[NameObject("/Subtype")] = NameObject(
                        "/Underline" if opt.choice == 4 else "/StrikeOut"
                    )
                annotation[NameObject("/Contents")] = TextStringObject(
                    opt.replacement or opt.value
                )
            writer.add_annotation(i, annotation)


def excerpt(pdf, writer, opt, folder, name):
    lines = []
    with pdfium.PdfDocument(pdf) as doc:
        for i, p in enumerate(writer.pages):
            page = doc[i]
            tp = page.get_textpage()
            for a in p.get("/Annots", []):
                entry = a.get_object()
                style = str(entry.get("/Subtype", ""))[1:]
                if style not in {
                    "Highlight",
                    "Underline",
                    "StrikeOut",
                    "Squiggly",
                    "Text",
                    "FreeText",
                }:
                    continue
                quote = ""
                if style not in {"Text", "FreeText"} and "/Rect" in entry:
                    quote = tp.get_text_bounded(*map(float, entry["/Rect"]))
                lines.append(f"{i + 1}\t{style}\t{quote}\t{entry.get('/Contents', '')}")
            tp.close()
            page.close()
    if not lines:
        raise ValueError("未找到可导出的批注或高亮。")
    body = "页码\t类型\t原文\t备注\n" + "\n".join(lines)
    ext = ["txt", "docx", "xlsx"][opt.choice]
    path = export_text(folder, ext, [body])
    return Product(path, name + "." + ext, (pdf,), len(writer.pages), (body,))


def fill(writer, opt):
    fields = writer.get_fields() or {}
    if not fields:
        raise ValueError("没有标准交互字段，可改用填写签名。")
    values = {}
    for row in opt.value.splitlines():
        if not row.strip():
            continue
        key, sep, value = row.partition("=")
        field = fields.get(key.strip())
        if (
            not sep
            or field is None
            or field.get("/FT") == "/Sig"
            or int(field.get("/Ff", 0)) & 8195
        ):
            raise ValueError("请填写可编辑字段。可选 " + "、".join(fields))
        if field.get("/FT") == "/Btn" and not value.startswith("/"):
            value = "/" + value
        values[key.strip()] = value
    if not values:
        raise ValueError("按「字段名=值」填写。字段有 " + "、".join(fields))
    writer.update_page_form_field_values(
        None, values, auto_regenerate=False, flatten=bool(opt.choice)
    )
    if opt.choice:
        writer.remove_annotations(subtypes="/Widget")
        writer.root_object.pop(NameObject("/AcroForm"), None)


def paint(c, w, h, opt, i, rect):
    v = opt.choice
    if opt.tool == "mark":
        if v == 5 and not i:
            return
        if v in (0, 5):
            c.setFont("Helvetica", 11)
            c.drawCentredString(w / 2, min(18, h * 0.05), str(i + 1 - (v == 5)))
        elif v == 1:
            c.setFillAlpha(0.23)
            c.translate(w / 2, h / 2)
            c.rotate(30)
            c.setFont(FONT, min(w / max(3, len(opt.value)), h * 0.12))
            c.drawCentredString(0, 0, opt.value)
        elif v == 4:
            c.setFillAlpha(0.25)
            c.drawImage(
                ImageReader(opt.value),
                w * 0.25,
                h * 0.25,
                w * 0.5,
                h * 0.5,
                preserveAspectRatio=True,
                mask="auto",
            )
        else:
            c.setFont(FONT, 11)
            c.drawCentredString(w * 0.5, h - 21 if v == 2 else 16, opt.value)
        return
    a, b, r, t = rect
    x, y, width, height = a * w, (1 - t) * h, (r - a) * w, (t - b) * h
    if (opt.tool == "sign" and v == 3) or (opt.tool == "edit" and v == 1):
        if opt.tool == "edit":
            c.setFillColorRGB(1, 1, 1)
            c.rect(x, y, width, height, fill=1, stroke=0)
        c.drawImage(
            ImageReader(opt.value),
            x,
            y,
            width,
            height,
            preserveAspectRatio=True,
            mask="auto",
        )
    elif opt.tool == "sign" and v in (1, 2):
        c.setLineWidth(max(1, min(width, height) * 0.07))
        if v == 1:
            c.line(x, y + height * 0.5, x + 0.3 * width, y)
            c.line(x + 0.3 * width, y, x + width, y + height)
        else:
            c.line(x, y, x + width, y)
    else:
        fit_text(c, opt.value, x, y, width, height)


def edit(pdf, writer, opt, folder, name, cache):
    kind, v = opt.tool, opt.choice
    out = folder / "edited.pdf"
    if kind == "highlights":
        return excerpt(pdf, writer, opt, folder, name)
    if kind == "form":
        fill(writer, opt)
    elif kind in {"edit", "find"} and v == (0 if kind == "edit" else 1):
        if not opt.value or not opt.replacement:
            raise ValueError("请输入原文和新文字。")
        writer = replace_objects(pdf, opt, folder)
    elif kind in {"redact", "find"}:
        if kind == "find" and not opt.value:
            raise ValueError("请输入查找内容。")
        regions = hits(pdf, opt.value) if kind == "find" else {}
        for i, area in opt.regions:
            regions.setdefault(i, []).append(area)
        if not regions:
            raise ValueError("请在原稿上拖选需要遮盖的区域。")
        if kind == "find" and v not in (2, 3):
            annotate(writer, opt, regions)
        else:
            white = kind == "find" and v == 3

            def masked():
                for i, p in enumerate(writer.pages):
                    im = page_image(pdf, i, 2600)
                    w, h = float(p.cropbox.width), float(p.cropbox.height)
                    if p.rotation % 180:
                        w, h = h, w
                    for area in regions.get(i, []):
                        a, b, c, d = pixels(area, im)
                        ImageDraw.Draw(im).rectangle(
                            (a - 2, b - 2, c + 2, d + 2),
                            fill="white" if white else "black",
                        )
                    yield im, w, h

            raster(masked(), out)
            if not white:
                return Product(out, name + ".pdf", (out,), len(writer.pages))
            writer = PdfWriter()
            writer.append(PdfReader(out))
            for i, boxes in regions.items():

                def replacement(c, w, h, boxes=boxes):
                    for a, b, r, t in boxes:
                        fit_text(
                            c,
                            opt.replacement,
                            a * w,
                            (1 - t) * h,
                            (r - a) * w,
                            (t - b) * h,
                        )

                layer(writer.pages[i], replacement)
            out = folder / "replaced.pdf"
    else:
        if (kind, v) in {("sign", 3), ("mark", 4), ("edit", 1)}:
            if not Path(opt.value).is_file() or opt.value.startswith(("//", "\\\\")):
                raise ValueError("请选择本机图片。")
            with Image.open(opt.value) as im:
                im.verify()
        if not opt.value and not (
            kind == "mark" and v in (0, 5) or kind == "sign" and v in (1, 2)
        ):
            raise ValueError("请输入要添加的内容。")
        if kind != "mark" and not opt.regions:
            raise ValueError("请在预览上拖框定位。")
        for i, p in enumerate(writer.pages):
            for area in (
                [None] if kind == "mark" else [b for n, b in opt.regions if n == i]
            ):
                layer(p, lambda c, w, h, i=i, area=area: paint(c, w, h, opt, i, area))
    writer.write(str(out))
    return Product(out, name + ".pdf", (out,), len(writer.pages))
