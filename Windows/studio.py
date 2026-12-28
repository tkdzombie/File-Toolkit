"""Page assembly, review and PDF destinations."""

from io import BytesIO
import difflib
import hashlib
from PIL import Image, ImageOps, ImageChops
from pypdf import PdfReader, PdfWriter, PageObject, Transformation
from pypdf.generic import RectangleObject
from engine import Product, page_image, selection, compose
from imaging import images_job, raster
from recognition import read_pages


def compare(files, opt, folder, name, cache):
    if len(files) != 2:
        raise ValueError("请依次加入原稿和新版。")
    a, b = files
    if opt.tool == "compare":
        left, right = (
            "\n".join(read_pages(f, opt, cache)[0]).splitlines() for f in files
        )
        if len(left) + len(right) > 12000:
            raise ValueError("文本过长，请分段比对。")
        output = folder / "diff.html"
        diff = difflib.HtmlDiff(wrapcolumn=60).make_file(left, right, "原稿", "新版")
        output.write_text(diff, encoding="utf-8")
        changes = "\n".join(
            difflib.unified_diff(left, right, "原稿", "新版", lineterm="")
        )
        from office_tools import text_pdf

        proof = text_pdf(changes or "未发现文字差异", folder / "preview.pdf")
        return Product(
            output,
            name + ".html",
            (proof,),
            len(PdfReader(proof).pages),
            (changes or "文字一致",),
        )
    count = max(len(PdfReader(f).pages) for f in files)
    counts = [len(PdfReader(f).pages) for f in files]

    def generate():
        for n in range(count):
            pair = []
            for f, size in zip(files, counts):
                im = Image.new("RGB", (1050, 1400), "white")
                if n < size:
                    pic = ImageOps.contain(page_image(f, n, 1500), im.size)
                    im.paste(pic, ((1050 - pic.width) // 2, 0))
                pair.append(im)
            mask = (
                ImageChops.difference(*pair)
                .convert("L")
                .point(lambda p: 120 if p > 22 else 0)
            )
            sheet = Image.new("RGB", (2110, 1400), "#cccccc")
            for k, img in enumerate(pair):
                img.paste("#ff4545", (0, 0, *img.size), mask)
                sheet.paste(img, (k * 1060, 0))
            yield sheet, 1055, 700

    out = raster(generate(), folder / "diff.pdf")
    return Product(out, name + ".pdf", (out,), count)


def split(pdf, writer, opt, folder, name):
    count = len(writer.pages)
    v = opt.choice
    ids = list(range(count))

    def as_pdf(group):
        sub = PdfWriter()
        for n in group:
            sub.add_page(writer.pages[n])
        buf = BytesIO()
        sub.write(buf)
        return buf.getvalue()

    if v in (0, 1):
        step = 1 if not v else max(1, int(opt.value or 2))
        groups = [ids[i : i + step] for i in range(0, count, step)]
    elif v == 2:
        groups = [ids[::2], ids[1::2]]
    elif v == 3:
        reader = PdfReader(pdf)
        starts = {0, count}

        def visit(items):
            for entry in items:
                if isinstance(entry, list):
                    visit(entry)
                else:
                    n = reader.get_destination_page_number(entry)
                    if n is not None and 0 <= n < count:
                        starts.add(n)

        visit(reader.outline)
        if len(starts) < 3:
            raise ValueError("缺少可分章的内部书签。")
        groups = [ids[a:b] for a, b in zip(sorted(starts), sorted(starts)[1:])]
    elif v == 4:
        limit = int(opt.value or 1000) * 1000
        groups = []
        pos = 0
        while pos < count:
            lo, hi = pos, count + 1
            while hi - lo > 1:
                mid = (hi + lo) // 2
                if len(as_pdf(ids[pos:mid])) > limit:
                    hi = mid
                else:
                    lo = mid
            if lo == pos:
                raise ValueError(f"第 {pos + 1} 页单独保存仍超过上限。")
            groups.append(ids[pos:lo])
            pos = lo
    elif v == 5:
        n = min(count, max(1, int(opt.value or 2)))
        groups = [ids[i * count // n : (i + 1) * count // n] for i in range(n)]
    else:
        groups = [
            selection(t, count)
            for t in opt.value.replace("；", ";").split(";")
            if t.strip()
        ]
        if not groups:
            raise ValueError("分组示例 1-3;4,6")
    batch = folder / "batch"
    batch.mkdir()
    previews = []
    for n, group in enumerate(g for g in groups if g):
        data = as_pdf(group)
        if v == 4 and len(data) > limit:
            raise ValueError("未达到大小上限。")
        (batch / f"{n + 1:03}.pdf").write_bytes(data)
        previews.extend(group)
    if previews != ids:
        pdf = folder / "split.pdf"
        pdf.write_bytes(as_pdf(previews))
    parts = list(batch.iterdir())
    single = len(parts) == 1
    return Product(
        parts[0] if single else batch,
        name + (".pdf" if single else ""),
        (pdf,),
        len(previews),
    )


def geometry(pdf, writer, opt, folder):
    kind, v = opt.tool, opt.choice
    out = PdfWriter()
    if kind == "grid" and v == 7:
        pages = list(writer.pages)
        while len(pages) % 4:
            pages.append(
                PageObject.create_blank_page(
                    width=pages[0].cropbox.width, height=pages[0].cropbox.height
                )
            )
        for i in range(0, len(pages) // 2, 2):
            for left, right in [(-1 - i, i), (i + 1, -2 - i)]:
                out.add_page(compose([pages[left], pages[right]], 2))
        return out
    seen = set()
    for n, page in enumerate(writer.pages):
        x, y, r, t = map(float, page.cropbox)
        w, h = r - x, t - y
        if kind == "grid":
            width, height = [(595, 842), (842, 1191), (612, 792)][v - 4]
            if w > h:
                width, height = height, width
            factor = min(width / w, height / h)
            canvas = out.add_blank_page(width, height)
            canvas.merge_transformed_page(
                page,
                Transformation()
                .translate(-x, -y)
                .scale(factor)
                .translate((width - w * factor) / 2, (height - h * factor) / 2),
            )
        elif kind == "slice":
            cols, rows = [(2, 1), (1, 2), (2, 2), (3, 3)][v]
            for j in range(rows):
                for i in range(cols):
                    item = out.add_page(page)
                    item.cropbox = RectangleObject(
                        (
                            x + w * i / cols,
                            t - h * (j + 1) / rows,
                            x + w * (i + 1) / cols,
                            t - h * j / rows,
                        )
                    )
        elif kind == "merge":
            gray = page_image(pdf, n, 550).convert("L")
            key = hashlib.sha256(gray.tobytes()).digest()
            if gray.getextrema()[0] < 232 and key not in seen:
                seen.add(key)
                out.add_page(page)
        elif kind == "crop":
            area = dict(opt.regions).get(n)
            if v == 1:
                im = page_image(pdf, n, 1400).convert("L")
                box = im.point(lambda p: 255 if p < 240 else 0).getbbox()
                area = tuple(z / d for z, d in zip(box, im.size * 2)) if box else None
            elif v == 3 and not opt.regions:
                a, b, c, d = [k / 100 for k in opt.margins]
                area = (a, b, 1 - c, 1 - d)
            if area:
                a, b, c, d = area
                if c <= a or d <= b:
                    raise ValueError("请保留部分页面。")
                page.cropbox = RectangleObject(
                    (x + w * a, t - h * d, x + w * c, t - h * b)
                )
            out.add_page(page)
    if not out.pages:
        raise ValueError("未找到非空页面。")
    return out


def outline(writer, opt):
    from pypdf.generic import NameObject

    writer.root_object.pop(NameObject("/Outlines"), None)
    parents = [None]
    for line in opt.value.splitlines():
        if not line.strip():
            continue
        stripped = line.lstrip(">")
        level = len(line) - len(stripped)
        parts = stripped.strip().split(maxsplit=1)
        if (
            level >= len(parents)
            or len(parts) != 2
            or not 1 <= int(parts[0]) <= len(writer.pages)
        ):
            raise ValueError("检查层级、页码和标题，如 1 前言。")
        entry = writer.add_outline_item(
            parts[1], int(parts[0]) - 1, parent=parents[level]
        )
        parents = parents[: level + 1] + [entry]


def compress(pdf, writer, opt, folder):
    for p in writer.pages:
        p.compress_content_streams()
    writer.compress_identical_objects()
    result = folder / "optimized.pdf"
    writer.write(str(result))
    if result.stat().st_size > pdf.stat().st_size:
        result = pdf
    limit = int(opt.value or 1000) * 1000 if opt.choice == 4 else 0
    if opt.choice == 4 and result.stat().st_size > limit:
        for size, quality in [(2400, 82), (1600, 72), (1200, 58), (900, 48), (650, 35)]:
            out = PdfWriter()
            for i, p in enumerate(writer.pages):
                tmp = BytesIO()
                page_image(pdf, i, size).save(tmp, "PDF", quality=quality)
                w, h = float(p.cropbox.width), float(p.cropbox.height)
                out.add_page(PdfReader(tmp).pages[0]).scale_to(
                    *((h, w) if p.rotation % 180 else (w, h))
                )
            result = folder / "reduced.pdf"
            out.write(str(result))
            if result.stat().st_size <= limit:
                break
        else:
            raise ValueError("无法达到此大小，请提高上限。")
    return result


def process(pdf, writer, opt, folder, name, cache):
    kind, v = opt.tool, opt.choice
    if kind in {
        "photo",
        "searchable",
        "scan",
        "resize",
        "cutout",
        "cards",
        "codes",
        "long",
        "images",
    }:
        return images_job(pdf, writer, opt, folder, name, cache)
    if kind == "split":
        return split(pdf, writer, opt, folder, name)
    if kind == "compress":
        path = compress(pdf, writer, opt, folder)
        return Product(path, name + ".pdf", (path,), len(writer.pages))
    if kind in {"crop", "slice", "grid", "merge"}:
        writer = geometry(pdf, writer, opt, folder)
    elif kind == "protect":
        if not opt.value:
            raise ValueError("请填写打开密码。")
        writer.encrypt(opt.value, algorithm="AES-256")
    elif kind == "outline":
        if not opt.value.strip():
            raise ValueError("请输入页码和标题。")
        outline(writer, opt)
    else:
        from editing import edit

        return edit(pdf, writer, opt, folder, name, cache)
    result = folder / "result.pdf"
    writer.write(str(result))
    if kind == "crop" and v == 3:

        def clipped():
            for i, p in enumerate(writer.pages):
                yield (
                    page_image(result, i, 2600),
                    float(p.cropbox.width),
                    float(p.cropbox.height),
                )

        result = raster(clipped(), folder / "clipped.pdf")
    return Product(
        result,
        name + ".pdf",
        (pdf if kind == "protect" else result,),
        len(writer.pages),
    )
