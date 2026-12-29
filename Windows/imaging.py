"""Image, scan and print tools using Pillow and local OpenCV."""

import hashlib
import re
from io import BytesIO
from zipfile import ZipFile

from engine import Product, page_image
from PIL import Image, ImageOps
from pypdf import PdfReader
from recognition import write_csv
from reportlab.lib.utils import ImageReader
from reportlab.pdfgen.canvas import Canvas


def pixels(box, im):
    return tuple(round(x * d) for x, d in zip(box, im.size * 2))


def raster(images, path):
    c = Canvas(str(path))
    for im, w, h in images:
        c.setPageSize((w, h))
        c.drawImage(ImageReader(im), 0, 0, w, h)
        c.showPage()
    c.save()
    return path


def enhance(im, mode):
    import cv2
    import numpy as np

    a = np.asarray(im)
    gray = cv2.cvtColor(a, cv2.COLOR_RGB2GRAY)
    if mode != 3:
        edges = cv2.Canny(cv2.GaussianBlur(gray, (5, 5), 0), 40, 130)
        contours, _ = cv2.findContours(
            cv2.dilate(edges, None), cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE
        )
        for contour in sorted(contours, key=cv2.contourArea, reverse=True)[:10]:
            if cv2.contourArea(contour) < im.width * im.height * 0.32:
                break
            q = cv2.approxPolyDP(contour, 0.02 * cv2.arcLength(contour, True), True)
            if len(q) != 4 or not cv2.isContourConvex(q):
                continue
            pts = q.reshape(4, 2).astype("float32")
            angles = np.arctan2(*(pts - pts.mean(axis=0)).T[::-1])
            pts = pts[angles.argsort()]
            pts = np.roll(pts, -pts.sum(axis=1).argmin(), axis=0)
            lengths = np.linalg.norm(pts - np.roll(pts, -1, axis=0), axis=1)
            w, h = map(int, np.maximum(lengths[:2], lengths[2:]))
            transform = cv2.getPerspectiveTransform(
                pts, np.float32([[0, 0], [w - 1, 0], [w - 1, h - 1], [0, h - 1]])
            )
            a = cv2.warpPerspective(a, transform, (w, h))
            gray = cv2.cvtColor(a, cv2.COLOR_RGB2GRAY)
            break
    if mode in (2, 3):
        a = cv2.adaptiveThreshold(
            gray, 255, cv2.ADAPTIVE_THRESH_GAUSSIAN_C, cv2.THRESH_BINARY, 51, 12
        )
    elif mode == 1:
        a = gray
    return ImageOps.autocontrast(Image.fromarray(a), cutoff=0.4).convert("RGB")


def cutout(image, mode, area):
    import cv2
    import numpy as np

    small = image.copy()
    small.thumbnail((1080, 1080))
    w, h = small.size
    if min(w, h) < 12:
        raise ValueError("图片太小，请选择更大的图片。")
    a = np.asarray(small)
    if not mode:
        mask = (a.min(axis=2) < 232).astype("uint8")
        pad = np.pad(mask, 1)
        cv2.floodFill(pad, None, (0, 0), 2)
        alpha = (pad[1:-1, 1:-1] != 2).astype("uint8") * 255
    else:
        x, y, r, b = pixels(area or (0.04, 0.04, 0.96, 0.96), small)
        mask = np.zeros((h, w), np.uint8)
        cv2.grabCut(
            a,
            mask,
            (
                max(x, 1),
                max(y, 1),
                min(r, w - 1) - max(x, 1),
                min(b, h - 1) - max(y, 1),
            ),
            None,
            None,
            4,
            cv2.GC_INIT_WITH_RECT,
        )
        alpha = (mask % 2) * 255
    if not alpha.any():
        raise ValueError("未能分离主体，请框选主体后重试。")
    result = image.convert("RGBA")
    result.putalpha(Image.fromarray(alpha).resize(image.size, Image.Resampling.LANCZOS))
    if mode > 1:
        bg = Image.new("RGB", image.size, ["white", "#4388df", "#d43131"][mode - 2])
        bg.paste(result, mask=result.getchannel("A"))
        return bg
    return result


def resize(im, mode, text):
    parts = re.split("[xX×* ]+", text.strip() or "1200")
    if len(parts) > 2:
        raise ValueError("请输入宽和高，如 800x600。")
    width = int(parts[0])
    height = int(parts[1]) if len(parts) == 2 else round(im.height * width / im.width)
    if (
        not 1 <= min(width, height) <= max(width, height) <= 30000
        or width * height > 48000000
    ):
        raise ValueError("目标尺寸超出范围。")
    if len(parts) == 1:
        return im.resize((width, height), Image.Resampling.LANCZOS)
    method = {2: ImageOps.fit, 3: ImageOps.pad}.get(mode, ImageOps.contain)
    return method(
        im,
        (width, height),
        Image.Resampling.LANCZOS,
        **({"color": "white"} if mode == 3 else {}),
    )


def batch_product(batch, name):
    items = sorted(batch.iterdir())
    if not items:
        raise ValueError("未找到可提取的图片。")
    if len(items) == 1:
        return Product(items[0], name + items[0].suffix, tuple(items), 1)
    return Product(batch, name, tuple(items), len(items))


def extract_images(files, opt, folder, name):
    from office_tools import validate

    batch = folder / "pictures"
    batch.mkdir()
    seen = set()

    def save(raw, ext, force):
        digest = hashlib.sha256(raw).digest()
        if digest in seen:
            return
        with Image.open(BytesIO(raw)) as im:
            if max(im.size) < int(opt.value or 0):
                return
            seen.add(digest)
            dest = batch / f"{len(seen):04}"
            if force or opt.choice:
                ImageOps.exif_transpose(im).save(dest.with_suffix(".png"))
            else:
                dest.with_suffix(ext).write_bytes(raw)

    for file in files:
        if file.suffix.lower() == ".pdf":
            for page in PdfReader(file).pages:
                for img in page.images:
                    save(img.data, ".png", True)
        elif file.suffix.lower() in {".docx", ".pptx", ".xlsx"}:
            validate(file)
            with ZipFile(file) as z:
                for key in z.namelist():
                    if re.fullmatch(
                        r"(word|ppt|xl)/media/[^/]+\.(png|jpe?g|webp|gif|bmp|tiff?)",
                        key,
                        re.IGNORECASE,
                    ):
                        save(z.read(key), "." + key.split(".")[-1], False)
        else:
            raise ValueError("请选择 PDF、DOCX、PPTX 或 XLSX。")
    return batch_product(batch, name)


def card_layout(pdf, count, variant, dest):
    unit = 72 / 25.4
    c = Canvas(str(dest))
    if not variant:
        c.setPageSize((210 * unit, 297 * unit))
        for i in range(count):
            im = page_image(pdf, i, 1700)
            if im.height > im.width:
                im = im.transpose(Image.Transpose.ROTATE_270)
            c.drawImage(
                ImageReader(im),
                62.2 * unit,
                (176 - 108 * (i % 2)) * unit,
                85.6 * unit,
                54 * unit,
                preserveAspectRatio=True,
            )
            if i % 2 or i == count - 1:
                c.showPage()
    else:
        c.setPageSize((152.4 * unit, 101.6 * unit))
        w, h = (25, 35) if variant == 1 else (35, 49)
        nx = 5 if variant == 1 else 4
        for i in range(count):
            im = ImageOps.fit(page_image(pdf, i, 1400), (w * 14, h * 14))
            for j in range(nx * 2):
                x = (152.4 - nx * (w + 1) + 1) / 2 + (j % nx) * (w + 1)
                y = (101.6 - 2 * h - 1) / 2 + (j // nx) * (h + 1)
                c.drawImage(ImageReader(im), x * unit, y * unit, w * unit, h * unit)
            c.showPage()
    c.save()


def paginate(pdf, count, variant, dest):
    c = Canvas(str(dest))
    for i in range(count):
        im = page_image(pdf, i, 9000)
        w, h = (595, 842) if variant == 1 else (612, 792)
        landscape = im.width > im.height
        if landscape:
            im = im.transpose(Image.Transpose.ROTATE_270)
        length = max(1, round(im.width * h / w))
        if im.height > length * 512:
            raise ValueError("图片过长，请先分段。")
        for y in range(0, im.height, length):
            piece = im.crop((0, y, im.width, min(y + length, im.height)))
            c.setPageSize((h, w) if landscape else (w, h))
            if landscape:
                c.translate(0, w)
                c.rotate(-90)
                # Undo the rotation of the source strip in PDF coordinates.
                c.translate(w, h)
                c.rotate(180)
            height = w * piece.height / piece.width
            c.drawImage(ImageReader(piece), 0, h - height, w, height)
            c.showPage()
    c.save()


def images_job(pdf, writer, opt, folder, name, cache):
    tool, v = opt.tool, opt.choice
    count = len(writer.pages)
    out = folder / "output.pdf"
    if tool == "images":
        return extract_images([pdf], opt, folder, name)
    if tool == "cards":
        card_layout(pdf, count, v, out)
    elif tool == "photo":
        if not v:
            return Product(pdf, name + ".pdf", (pdf,), count)
        paginate(pdf, count, v, out)
    elif tool in {"resize", "cutout"}:
        batch = folder / "results"
        batch.mkdir()
        ext = (
            "png"
            if tool == "cutout"
            else ["png", "jpg", "jpg", "png", "tiff", "heic"][v]
        )
        if ext == "heic":
            from pillow_heif import register_heif_opener

            register_heif_opener()
        for i in range(count):
            image = page_image(pdf, i, 3200)
            if tool == "resize":
                image = resize(image, v, opt.value)
            else:
                image = cutout(image, v, dict(opt.regions).get(i))
            image.save(batch / f"{i + 1:03}.{ext}", quality=93)
        return batch_product(batch, name)
    elif tool == "codes":
        import zxingcpp

        data = [["页码", "类型", "内容"]]
        for i in range(count):
            image = page_image(pdf, i, 2500)
            if area := dict(opt.regions).get(i):
                image = image.crop(pixels(area, image))
            data.extend(
                [i + 1, str(code.format), code.text]
                for code in zxingcpp.read_barcodes(image)
            )
        if len(data) == 1:
            raise ValueError("未检测到条码，请换用清晰原图。")
        path = folder / "codes.csv"
        write_csv(path, data)
        return Product(
            path,
            name + ".csv",
            (pdf,),
            count,
            ("\n".join("\t".join(map(str, row)) for row in data),),
        )
    elif tool == "long":
        if count > 150:
            raise ValueError("一次最多拼接 150 页。")
        edge = min(1800, int((60000000 / count) ** 0.5))
        images = [page_image(pdf, i, edge) for i in range(count)]
        width = (sum if v else max)(im.width for im in images)
        height = (max if v else sum)(im.height for im in images)
        result = Image.new("RGB", (width, height), "white")
        offset = 0
        for im in images:
            result.paste(
                im,
                (offset, (height - im.height) // 2)
                if v
                else ((width - im.width) // 2, offset),
            )
            offset += im.width if v else im.height
        path = folder / "long.png"
        result.save(path)
        return Product(path, name + ".png", (path,), 1)
    else:

        def scans():
            for i, page in enumerate(writer.pages):
                im = page_image(pdf, i, 2400)
                w, h = float(page.cropbox.width), float(page.cropbox.height)
                if page.rotation % 180:
                    w, h = h, w
                if tool == "scan":
                    im = enhance(im, v)
                    w = h * im.width / im.height
                yield im, w, h

        raster(scans(), out)
        if tool == "searchable" or v == 4:
            from engine import Options
            from recognition import convert

            return convert(out, Options("searchable"), folder, name, cache)
    return Product(out, name + ".pdf", (out,), len(PdfReader(out).pages))
