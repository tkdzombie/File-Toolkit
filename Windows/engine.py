"""Local document processing. All output stays in a private workspace until publish()."""

from dataclasses import dataclass
from pathlib import Path
import contextlib
from features import MORE, TEXT, DIRECT
import math
import os
import re
import warnings
import shutil
import subprocess
import sys
import tempfile

from PIL import Image, ImageOps, ImageSequence

warnings.simplefilter("error", Image.DecompressionBombWarning)
from pypdf import PdfReader, PdfWriter, PageObject, Transformation
from pypdf.generic import RectangleObject
import pypdfium2 as pdfium

IMAGES = set("jpg jpeg png bmp tif tiff webp heic heif gif svg".split())
OFFICE = set("doc docx xls xlsx ppt pptx odt ods odp rtf".split())
PLAIN = {"txt", "md", "csv", "tsv"}
TYPES = IMAGES | OFFICE | {"pdf"} | PLAIN
TOOLS = {
    "pdf": "转 PDF",
    "merge": "合并整理",
    "crop": "裁剪",
    "join": "拼接",
    "split": "拆分",
    "rotate": "旋转",
    "grid": "多页合一",
    "compress": "压缩",
    "png": "转 PNG",
    "jpg": "转 JPG",
    "long": "转长图",
    "text": "提取文字",
    "gray": "灰度 PDF",
    "extract": "提取页面",
    "reverse": "反转页序",
    "clean": "清除元数据",
}
TOOLS.update(MORE)
TOOLS["text"] = "提取文字 OCR"
ROOT = (
    Path(sys.executable if getattr(sys, "frozen", False) else __file__).resolve().parent
)


def office_path():
    if sys.platform == "win32":
        choices = [
            ROOT / "Office",
            Path(os.environ.get("ProgramFiles", r"C:\Program Files")) / "LibreOffice",
        ]
        return next(
            (
                f / "program" / "soffice.com"
                for f in choices
                if (f / "program" / "soffice.com").is_file()
            ),
            None,
        )
    local = ROOT.parent / ".build/office/LibreOffice.app/Contents/MacOS/soffice"
    return local if local.is_file() else shutil.which("soffice")


def office_pdf(file, directory, extension="pdf"):
    exe = office_path()
    if not exe:
        raise ValueError("请使用完整版，或安装 64 位 LibreOffice 后重试。")
    # Separate profile keeps user settings, existing Office sessions and macros out of the conversion.
    profile = directory / "profile"
    user = profile / "user"
    user.mkdir(parents=True)
    (user / "registrymodifications.xcu").write_text(
        '<oor:items xmlns:oor="http://openoffice.org/2001/registry">'
        '<item oor:path="/org.openoffice.Office.Common/Security/Scripting">'
        '<prop oor:name="MacroSecurityLevel" oor:op="fuse"><value>3</value></prop>'
        "</item></oor:items>",
        encoding="utf-8",
    )
    args = [
        str(exe),
        "-env:UserInstallation=" + profile.as_uri(),
        "--headless",
        "--norestore",
        "--nodefault",
        "--convert-to",
        extension,
        "--outdir",
        str(directory),
        str(file),
    ]
    env = {
        k: v
        for k, v in os.environ.items()
        if not k.startswith(("QT_", "PYTHON", "QML"))
    }
    # PyInstaller registers its DLL directory. LibreOffice must load its own libraries.
    if sys.platform == "win32" and getattr(sys, "frozen", False):
        import ctypes

        set_dll = ctypes.windll.kernel32.SetDllDirectoryW
        set_dll(None)
        try:
            proc = subprocess.Popen(
                args,
                cwd=directory,
                env=env,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                creationflags=subprocess.CREATE_NO_WINDOW,
            )
        finally:
            set_dll(str(sys._MEIPASS))
    else:
        proc = subprocess.Popen(
            args,
            cwd=directory,
            env=env,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
    try:
        proc.wait(timeout=150)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait()
        raise ValueError("转换超时，请检查文档或分批处理。") from None
    result = directory / (file.stem + "." + extension)
    if proc.returncode or not result.is_file():
        raise ValueError(f"无法转换 {file.name}，请确认文件完整且未加密。")
    return result


def rgb(image):
    if "A" in image.getbands() or "transparency" in image.info:
        rgba = image.convert("RGBA")
        white = Image.new("RGB", rgba.size, "white")
        white.paste(rgba, mask=rgba.getchannel("A"))
        return white
    return image.convert("RGB")


def check_files(paths):
    if not paths or len(paths) > 200:
        raise ValueError("一次请选择 1 到 200 个文件。")
    for file in paths:
        if file.suffix[1:].lower() not in TYPES or not file.is_file():
            raise ValueError(f"无法读取 {file.name}，请选择 PDF、图片或 Office 文档。")


def selection(text, count):
    value = text.strip().replace("，", ",").replace("–", "-").replace("－", "-")
    if not value:
        return list(range(count))
    result = []
    for token in value.split(","):
        match = re.fullmatch(r"\s*(\d{1,6})(?:\s*-\s*(\d{1,6}))?\s*", token)
        if not match:
            raise ValueError("页码示例 1,3-5,8。留空选择全部。")
        start, end = int(match[1]), int(match[2] or match[1])
        if not 1 <= start <= end <= count:
            raise ValueError(f"共 {count} 页，请检查选页范围。")
        if len(result) + end - start + 1 > 3000:
            raise ValueError("最多处理 3000 页，请分批导出。")
        result.extend(range(start - 1, end))
    return result


def page_image(file, index=0, edge=1200):
    # Calls to PDFium are serialized by the single document worker.
    with pdfium.PdfDocument(file) as doc:
        page = doc[index]
        try:
            longest = max(page.get_size())
            if longest <= 0:
                raise ValueError("页面尺寸不正确。")
            bitmap = page.render(scale=min(8, edge / longest))
            try:
                return bitmap.to_pil().convert("RGB")
            finally:
                bitmap.close()
        finally:
            page.close()


def compose(pages, across, gap=0):
    """Place pages without rasterizing. Coordinates in PDF points, first row at the top."""
    sized = [(float(p.cropbox.width), float(p.cropbox.height)) for p in pages]
    rows = math.ceil(len(pages) / across)
    widths = [
        max(w for w, _ in sized[c::across]) for c in range(min(len(pages), across))
    ]
    heights = [
        max(h for _, h in sized[r * across : (r + 1) * across]) for r in range(rows)
    ]
    width = sum(widths) + gap * (len(widths) - 1)
    height = sum(heights) + gap * (rows - 1)
    factor = min(1.0, 14400 / max(width, height))
    canvas = PageObject.create_blank_page(width=width * factor, height=height * factor)
    for i, (page, (w, h)) in enumerate(zip(pages, sized)):
        r, c = divmod(i, across)
        x = sum(widths[:c]) + gap * c + (widths[c] - w) / 2 - float(page.cropbox.left)
        y = (
            height
            - sum(heights[: r + 1])
            - gap * r
            + (heights[r] - h) / 2
            - float(page.cropbox.bottom)
        )
        canvas.merge_transformed_page(
            page, Transformation().translate(x, y).scale(factor)
        )
    return canvas


@dataclass(frozen=True)
class Options:
    tool: str = "pdf"
    pages: str = ""
    margins: tuple = (5, 5, 5, 5)
    choice: int = 0
    value: str = ""
    replacement: str = ""
    regions: tuple = ()
    force: bool = False
    proof: tuple = ()
    rotations: tuple = ()


class SourceChanged(ValueError):
    """An input no longer matches the displayed preview."""


@dataclass(frozen=True)
class Revision:
    path: Path
    device: int
    inode: int
    size: int
    modified: int

    @classmethod
    def read(cls, path):
        try:
            info = path.stat()
        except OSError:
            raise SourceChanged(
                f"找不到或无法读取「{path.name}」，请检查原件后刷新。"
            ) from None
        return cls(path, info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns)

    def validate(self):
        if self != Revision.read(self.path):
            raise SourceChanged(f"「{self.path.name}」已修改，请刷新预览后重新确认。")


@dataclass(frozen=True)
class Product:
    source: Path
    name: str
    views: tuple
    count: int
    proof: tuple = ()
    originals: tuple = ()

    def validate(self):
        for original in self.originals:
            original.validate()

    def render(self, index):
        if not 0 <= index < self.count:
            raise ValueError("页码超出范围。")
        file = self.views[min(index, len(self.views) - 1)]
        if file.suffix.lower() != ".pdf":
            with Image.open(file) as im:
                im.thumbnail((1320, 1320))
                return rgb(im)
        return page_image(file, index if len(self.views) == 1 else 0)


class RecognitionCache(dict):
    progress = None
    cancelled = False


class Workspace:
    def __init__(self):
        self.temp = tempfile.TemporaryDirectory(
            prefix="FileToolkit-", ignore_cleanup_errors=True
        )
        self.root = Path(self.temp.name)
        self.cache = {}
        self.ocr = RecognitionCache()
        self.latest = None

    def close(self):
        self.temp.cleanup()

    def input_pdf(self, file):
        ext = file.suffix[1:].lower()
        if ext == "pdf":
            return file
        key = Revision.read(file)
        if key in self.cache:
            return self.cache[key]
        dest = Path(tempfile.mkdtemp(dir=self.root))
        if ext in PLAIN:
            from office_tools import text_pdf

            result = text_pdf(file.read_text(encoding="utf-8-sig"), dest / "text.pdf")
        elif ext == "svg":
            from vector_svg import svg_pdf

            result = svg_pdf(file, dest / "vector.pdf")
        elif ext in OFFICE:
            result = office_pdf(file, dest)
        else:
            result = dest / "photo.pdf"
            if ext in {"heic", "heif"}:
                from pillow_heif import register_heif_opener

                register_heif_opener()
            with Image.open(file) as image:
                frames = []
                size = 0
                for frame in ImageSequence.Iterator(image):
                    size += frame.width * frame.height
                    if size > 90_000_000:
                        raise ValueError("图片过大，请缩小尺寸后重试。")
                    frames.append(rgb(ImageOps.exif_transpose(frame)))
                frames[0].save(
                    result,
                    save_all=True,
                    append_images=frames[1:],
                    resolution=144,
                    quality=96,
                )
        key.validate()
        self.cache[key] = result
        return result

    def _export_images(self, files, options, folder, name):
        # SVG pages skip the PDF round trip so an icon can be rendered at the
        # requested resolution and PNG keeps its original transparency.
        sources = []
        for file in files:
            if file.suffix.lower() == ".svg":
                sources.append((file, None))
                continue
            pdf = self.input_pdf(file)
            with pdf.open("rb") as stream:
                reader = PdfReader(stream)
                if reader.is_encrypted:
                    raise ValueError("暂不支持已加密的 PDF。")
                if len(sources) + len(reader.pages) > 3000:
                    raise ValueError("最多处理 3000 页，请分批导出。")
                sources.extend((pdf, i) for i in range(len(reader.pages)))
        if not sources or len(sources) > 3000:
            raise ValueError("请选择 1 至 3000 页。")
        batch = folder / "batch"
        batch.mkdir()
        edge = [2200, 3400, 1400][options.choice]
        items = []
        indices = selection(options.pages, len(sources))
        if options.rotations and len(options.rotations) != len(indices):
            raise ValueError("页数已变化，请重新整理。")
        for index, n in enumerate(indices, 1):
            source, page = sources[n]
            if page is None:
                from vector_svg import svg_image

                image = svg_image(source, edge)
                if options.tool == "jpg":
                    image = rgb(image)
            else:
                image = page_image(source, page, edge)
            if options.rotations:
                image = image.rotate(-options.rotations[index - 1], expand=True)
            path = batch / f"{index:03}.{options.tool}"
            image.save(path, quality=93)
            items.append(path)
        if len(items) == 1:
            return Product(items[0], name + items[0].suffix, tuple(items), 1)
        return Product(batch, name, tuple(items), len(items))

    def build(self, files, options):
        check_files(files)
        if self.latest:
            shutil.rmtree(self.latest, ignore_errors=True)
        folder = self.latest = Path(tempfile.mkdtemp(dir=self.root))
        tool, variant = options.tool, options.choice
        stem = files[0].stem[:90]
        name = stem + "-" + TOOLS[tool]
        if tool in {"png", "jpg"}:
            return self._export_images(files, options, folder, name)
        if tool in DIRECT or (
            tool == "images" and any(f.suffix.lower() != ".pdf" for f in files)
        ):
            from office_tools import office_job

            return office_job(files, options, folder, name)
        if tool in {"compare", "visual"}:
            from studio import compare

            return compare(
                [self.input_pdf(f) for f in files], options, folder, name, self.ocr
            )
        writer = PdfWriter()
        breaks = []
        with contextlib.ExitStack() as stack:
            for f in files:
                reader = PdfReader(stack.enter_context(self.input_pdf(f).open("rb")))
                if reader.is_encrypted:
                    raise ValueError("暂不支持已加密的 PDF。")
                if len(writer.pages) + len(reader.pages) > 3000:
                    raise ValueError("最多处理 3000 页，请分批导出。")
                breaks.append(len(reader.pages))
                if tool == "clean":
                    for page in reader.pages:
                        writer.add_page(page, excluded_keys=["/Metadata"])
                else:
                    writer.append(
                        reader,
                        outline_item=f.stem
                        if tool == "merge" and variant == 4
                        else None,
                    )
            if not writer.pages:
                raise ValueError("没有可导出的页面。")
            indices = selection(options.pages, len(writer.pages))
            if tool == "merge" and variant in (1, 2):
                import itertools

                if len(files) != 2 or options.pages:
                    raise ValueError("交错合并请选择两份完整文档。")
                backs = indices[breaks[0] :]
                if variant == 2:
                    backs.reverse()
                indices = [
                    n
                    for pair in itertools.zip_longest(indices[: breaks[0]], backs)
                    for n in pair
                    if n is not None
                ]
            if tool == "reverse":
                indices.reverse()
            if indices != list(range(len(writer.pages))):
                subset = PdfWriter()
                for i in indices:
                    subset.add_page(writer.pages[i])
                writer = subset
            if options.rotations:
                if len(options.rotations) != len(writer.pages):
                    raise ValueError("页数已变化，请重新整理。")
                for p, angle in zip(writer.pages, options.rotations):
                    if angle:
                        p.rotate(angle)
            if tool == "clean":
                writer.metadata = None
            for page in writer.pages:
                if (
                    tool
                    in {"crop", "grid", "join", "slice", "mark", "edit", "sign", "find"}
                    and page.rotation
                ):
                    page.transfer_rotation_to_content()
                if tool == "rotate":
                    page.rotate([90, 180, 270][variant])
                if tool == "crop" and variant in (0, 2) and not options.regions:
                    box = page.cropbox
                    a, b, c, d = [v / 100 for v in options.margins]
                    if variant == 2 and page.page_number % 2:
                        a, c = c, a
                    if min(a, b, c, d) < 0 or a + c >= 1 or b + d >= 1:
                        raise ValueError("边距过大，请保留部分页面。")
                    w, h = float(box.width), float(box.height)
                    page.cropbox = RectangleObject(
                        (
                            float(box.left) + a * w,
                            float(box.bottom) + d * h,
                            float(box.right) - c * w,
                            float(box.top) - b * h,
                        )
                    )
            if tool == "join" or (tool == "grid" and variant < 4):
                out = PdfWriter()
                step = [2, 4, 6, 9][variant] if tool == "grid" else len(indices)
                for n in range(0, len(indices), step):
                    batch = list(writer.pages[n : n + step])
                    columns = (
                        (3 if variant == 3 else 2)
                        if tool == "grid"
                        else (1 if variant == 0 else len(batch))
                    )
                    out.add_page(compose(batch, columns, 8 if tool == "grid" else 0))
                writer = out
            pdf = folder / "view.pdf"
            writer.write(str(pdf))
            count = len(writer.pages)
            stem = files[0].stem[:110]
            suffix = "合并" if tool == "pdf" and len(files) > 1 else TOOLS[tool]
            name = stem + ("-" + suffix if tool != "pdf" or len(files) > 1 else "")
            if tool in TEXT and not (tool == "searchable" and variant):
                from recognition import convert

                return convert(pdf, options, folder, name, self.ocr)
            if (
                tool in MORE
                or tool in {"split", "long"}
                or (tool == "crop" and (variant in (1, 3) or options.regions))
                or (tool == "grid" and variant >= 4)
                or (tool == "merge" and variant == 3)
                or (tool == "compress" and variant >= 3)
            ):
                from studio import process

                return process(pdf, writer, options, folder, name, self.ocr)
            if tool in {"compress", "gray"}:
                quality, edge = [(76, 1660), (58, 1120), (90, 2380)][variant]
                out = PdfWriter()
                for i, page in enumerate(writer.pages):
                    image = page_image(pdf, i, edge)
                    if tool == "gray":
                        image = image.convert("L")
                    tmp = folder / "render.pdf"
                    width, height = (
                        float(page.cropbox.width),
                        float(page.cropbox.height),
                    )
                    if page.rotation % 180:
                        width, height = height, width
                    image.save(tmp, quality=quality)
                    rendered = out.add_page(PdfReader(tmp).pages[0])
                    rendered.scale_to(width, height)
                result = folder / "small.pdf"
                out.write(str(result))
                if tool == "gray" or result.stat().st_size < pdf.stat().st_size:
                    pdf = result
            return Product(pdf, name + ".pdf", (pdf,), count)


def publish(product, directory):
    """Stage the complete result on the destination volume, then commit without replacing files."""
    product.validate()
    if not directory.is_dir():
        raise ValueError("目录已失效，请换一个保存位置。")
    folder = product.source.is_dir()
    target = directory / product.name
    with tempfile.TemporaryDirectory(
        prefix=".ft-", dir=directory, ignore_cleanup_errors=True
    ) as tmp:
        staged = Path(tmp) / "ready"
        (shutil.copytree if folder else shutil.copyfile)(product.source, staged)
        for i in range(10000):
            suffix = "" if folder else target.suffix
            stem = target.name if folder else target.stem
            candidate = target if not i else directory / f"{stem} ({i}){suffix}"
            if candidate.exists() or candidate.is_symlink():
                continue
            product.validate()
            try:
                if os.name == "nt" or folder:
                    staged.rename(candidate)
                else:
                    os.link(staged, candidate)
                return candidate
            except FileExistsError:
                continue
    raise ValueError("重名文件过多，请选择其他位置。")
