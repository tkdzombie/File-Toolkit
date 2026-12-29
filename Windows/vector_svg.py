"""Static, self-contained SVG rendering on the document worker."""

import re
from base64 import b64decode
from io import BytesIO
from xml.etree import ElementTree as ET

from defusedxml.common import DefusedXmlException
from defusedxml.ElementTree import fromstring
from PIL import Image
from PySide6.QtCore import QMarginsF, QRectF, QSizeF, Qt
from PySide6.QtGui import QImage, QPageLayout, QPageSize, QPainter, QPdfWriter
from PySide6.QtSvg import QSvgRenderer

_MAX_BYTES = 12 * 1024 * 1024
_LOCAL_URL = re.compile(r"""url\(\s*(['"]?)#[^\s'"()]+\1\s*\)""", re.IGNORECASE)
_UNITS = {
    "": 1,
    "px": 1,
    "pt": 96 / 72,
    "in": 96,
    "mm": 96 / 25.4,
    "cm": 96 / 2.54,
    "pc": 16,
}


def _pixels(value):
    if value is None or value.endswith("%") or value == "auto":
        return None
    match = re.fullmatch(r"([+\.\deE-]+)(px|pt|in|mm|cm|pc)?", value.strip())
    if not match:
        raise ValueError("不支持此 SVG 画布单位，请改用像素或 viewBox。")
    return float(match[1]) * _UNITS[match[2] or ""]


def _canvas(root):
    box = root.get("viewBox")
    width, height = _pixels(root.get("width")), _pixels(root.get("height"))
    if box:
        x, y, w, h = map(float, re.split(r"[\s,]+", box.strip()))
        if not (0 < w <= 1e7 and 0 < h <= 1e7 and abs(x) <= 1e8 and abs(y) <= 1e8):
            raise ValueError("SVG 的 viewBox 无效。")
        if width is None:
            width = w if height is None else height * w / h
        if height is None:
            height = width * h / w
    if width is None or height is None:
        width = 300 if width is None else width
        height = 150 if height is None else height
    if not (
        1e-4 <= width <= 1e6
        and 1e-4 <= height <= 1e6
        and max(width, height) / min(width, height) <= 1000
    ):
        raise ValueError("SVG 的尺寸或长宽比超出范围。")
    root.set("width", str(width))
    root.set("height", str(height))
    return width, height


def _inline_size(uri):
    header, _, body = uri.partition(",")
    if header.lower() not in {"data:image/jpeg;base64", "data:image/png;base64"}:
        raise ValueError("请将 SVG 内的图片嵌入为 PNG 或 JPG。")
    raw = b64decode("".join(body.split()), validate=True)
    with Image.open(BytesIO(raw), formats=["PNG", "JPEG"]) as image:
        return image.width * image.height


def _check_content(root):
    # Check decoded XML, then serialize the exact tree being checked. This also
    # discards processing instructions, external stylesheets, and DTDs.
    count = embedded = 0
    stack = [(root, 1)]
    while stack:
        node, depth = stack.pop()
        count += 1
        if depth > 96 or count > 100000:
            raise ValueError("SVG 图层过多，请简化后重试。")
        tag = node.tag.rsplit("}", 1)[-1].lower()
        if tag in {
            "script",
            "foreignobject",
            "set",
            "iframe",
            "audio",
            "video",
        } or tag.startswith("animate"):
            raise ValueError("请使用不含脚本或动画的静态 SVG。")
        # Qt accepts href and xlink:href but not ElementTree's ns1:href.
        legacy = node.attrib.pop("{http://www.w3.org/1999/xlink}href", None)
        if legacy is not None:
            node.attrib.setdefault("href", legacy)
        styles = ["".join(node.itertext())] if tag == "style" else []
        for key, value in node.attrib.items():
            attr = key.rsplit("}", 1)[-1].lower()
            if attr in {"href", "src"}:
                if tag in {"image", "feimage"}:
                    embedded += _inline_size(value)
                    if embedded > 16000000:
                        raise ValueError("SVG 内嵌图片过大，请缩小后重试。")
                elif not value.startswith("#"):
                    raise ValueError("请使用不引用外部资源的 SVG。")
            elif attr.startswith("on") or attr == "base":
                raise ValueError("请移除 SVG 中的脚本或外部路径。")
            elif attr == "style" or "(" in value:
                styles.append(value)
        for style in styles:
            style = re.sub(r"/\*.*?\*/", "", style, flags=re.DOTALL)
            if re.search(
                r"url\s*\(|@|\\|/\*", _LOCAL_URL.sub("", style), re.IGNORECASE
            ):
                raise ValueError("SVG 样式含外部资源或不支持的语法。")
        stack.extend((child, depth + 1) for child in node)


def _read(file):
    with file.open("rb") as stream:
        data = stream.read(_MAX_BYTES + 1)
    if len(data) > _MAX_BYTES:
        raise ValueError("单个 SVG 请控制在 12 MB 以内。")
    try:
        root = fromstring(data)
        if root.tag not in {"svg", "{http://www.w3.org/2000/svg}svg"}:
            raise ValueError("文件不是有效的 SVG。")
        _check_content(root)
        size = _canvas(root)
    except (ET.ParseError, DefusedXmlException, OSError, LookupError) as exc:
        raise ValueError("SVG 损坏或包含不支持的外部资源。") from exc
    renderer = QSvgRenderer(ET.tostring(root, encoding="utf-8"))
    if not renderer.isValid():
        raise ValueError("无法渲染 SVG。")
    renderer.setAnimationEnabled(False)
    if root.get("preserveAspectRatio") != "none":
        renderer.setAspectRatioMode(Qt.KeepAspectRatio)
    return renderer, size


def _paint(renderer, device):
    painter = QPainter(device)
    if not painter.isActive():
        raise ValueError("无法创建 SVG 输出画布。")
    try:
        painter.setRenderHint(QPainter.Antialiasing)
        renderer.render(painter, QRectF(0, 0, device.width(), device.height()))
    finally:
        painter.end()


def svg_image(file, edge):
    renderer, (w, h) = _read(file)
    scale = edge / max(w, h)
    image = QImage(
        max(1, round(w * scale)), max(1, round(h * scale)), QImage.Format_RGBA8888
    )
    image.fill(Qt.transparent)
    _paint(renderer, image)
    return Image.frombytes(
        "RGBA", (image.width(), image.height()), bytes(image.constBits())
    )


def svg_pdf(file, dest):
    renderer, (w, h) = _read(file)
    # One CSS pixel is 3/4 of a PDF point. Keep small icons scalable and
    # clamp exceptional dimensions to PDF's usual maximum page extent.
    scale = min(14400 / max(w, h), max(0.75, 1 / min(w, h)))
    writer = QPdfWriter(str(dest))
    writer.setResolution(96)
    size = QPageSize(
        QSizeF(w * scale, h * scale), QPageSize.Point, "SVG", QPageSize.ExactMatch
    )
    if not writer.setPageSize(size) or not writer.setPageMargins(
        QMarginsF(), QPageLayout.Point
    ):
        raise ValueError("SVG 页面尺寸无效。")
    _paint(renderer, writer)
    return dest
