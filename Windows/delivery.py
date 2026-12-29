"""Apply optional PDF finishing steps to a private result before publication."""

from dataclasses import dataclass, field

from editing import paint
from engine import Options, Product, page_image
from imaging import raster
from pypdf import PdfReader, PdfWriter
from pypdf.generic import NameObject
from recognition import layer

ELIGIBLE = {
    "pdf",
    "photo",
    "merge",
    "edit",
    "crop",
    "sign",
    "join",
    "cards",
    "slice",
    "grid",
    "rotate",
    "extract",
    "scan",
    "reverse",
}


@dataclass(frozen=True)
class Delivery:
    watermark: str = ""
    number: bool = False
    skip: bool = False
    clean: bool = False
    optimize: bool = False
    flat: bool = False
    password: str = field(default="", repr=False)


def finish(product, settings, folder):
    if settings is None or settings == Delivery():
        return product
    writer = PdfWriter()
    writer.append(PdfReader(product.source))
    if settings.clean:
        writer.metadata = None
        writer.root_object.pop(NameObject("/Metadata"), None)
    for i, page in enumerate(writer.pages):
        if settings.clean:
            page.pop(NameObject("/Metadata"), None)
        if (settings.watermark or settings.number) and not (settings.skip and i == 0):
            if page.rotation:
                page.transfer_rotation_to_content()

            def draw(c, w, h, i=i):
                if settings.watermark:
                    c.saveState()
                    paint(
                        c,
                        w,
                        h,
                        Options("mark", choice=1, value=settings.watermark),
                        i,
                        None,
                    )
                    c.restoreState()
                if settings.number:
                    paint(
                        c, w, h, Options("mark", choice=0), i - int(settings.skip), None
                    )

            layer(page, draw)
        if settings.optimize:
            page.compress_content_streams()
            for image in page.images:
                if (
                    not image.indirect_reference
                    or "/SMask" in image.indirect_reference.get_object()
                ):
                    continue
                if max(image.image.size) > 2200:
                    picture = image.image.convert("RGB")
                    picture.thumbnail((2200, 2200))
                    image.replace(picture, quality=82)
    if settings.optimize:
        writer.compress_identical_objects()
    preview = folder / "preview-finished.pdf"
    writer.write(str(preview))
    if settings.flat:

        def scans():
            for n, p in enumerate(writer.pages):
                w, h = float(p.cropbox.width), float(p.cropbox.height)
                yield (
                    page_image(preview, n, 2200),
                    *((h, w) if p.rotation % 180 else (w, h)),
                )

        preview = raster(scans(), folder / "print.pdf")
        writer = PdfWriter()
        writer.append(PdfReader(preview))
        if settings.clean:
            writer.metadata = None
            writer.write(str(folder / "flat.pdf"))
            preview = folder / "flat.pdf"
    path = preview
    if settings.password:
        writer.encrypt(settings.password, algorithm="AES-256")
        path = folder / "private.pdf"
        writer.write(str(path))
    return Product(path, product.name, (preview,), product.count)
