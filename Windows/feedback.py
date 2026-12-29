"""Short, actionable preview messages shared by the card and full window."""

import errno
from zipfile import BadZipFile

from PIL import Image, UnidentifiedImageError
from pypdf.errors import PyPdfError
from pypdfium2 import PdfiumError


def failure_message(error, action):
    win_error = getattr(error, "winerror", None)
    if isinstance(error, (PyPdfError, PdfiumError)):
        return "无法读取 PDF，请检查文件是否完整，等待同步完成后刷新预览。"
    if isinstance(error, BadZipFile):
        return "文档不完整或格式有误，请用 Office 重新另存后刷新预览。"
    if isinstance(
        error,
        (Image.DecompressionBombError, Image.DecompressionBombWarning, MemoryError),
    ):
        return "文件太大，请减小图片尺寸或分批处理。"
    if isinstance(error, UnidentifiedImageError):
        return "无法读取图片，请确认图片完整且格式正确。"
    if isinstance(error, UnicodeError):
        return "无法读取文字编码，请另存为 UTF-8 后刷新预览。"
    if isinstance(error, OSError):
        if error.errno == errno.ENOSPC or win_error in (39, 112):
            return "磁盘空间不足，请释放空间或更换保存位置。"
        if error.errno == errno.ENAMETOOLONG or win_error == 206:
            return "路径过长，请缩短文件名或改用层级较少的文件夹。"
        if win_error in (32, 33):
            return "文件正在被其他程序占用，请关闭后重试。"
        if action == "save":
            return "无法写入，请检查保存位置和写入权限，或选择其他文件夹。"
        return "无法读取文件，请检查原件、访问权限和同步状态后刷新预览。"
    message = str(error).strip()
    if message and any("\u4e00" <= char <= "\u9fff" for char in message):
        return message[:300]
    if action == "save":
        return "导出失败，请检查文件名或更换保存位置后重试。"
    return "处理失败，请检查文件或调整选项后重试。"


def format_size(size):
    if size < 1024:
        return f"{size} B"
    if size < 1024**2:
        return f"{size / 1024:.1f} KB"
    return f"{size / 1024**2:.2f} MB"


def size_summary(product, tool):
    path = product.source
    total = (
        sum(p.stat().st_size for p in path.rglob("*") if p.is_file())
        if path.is_dir()
        else path.stat().st_size
    )
    before = sum(entry.size for entry in product.originals)
    message = format_size(total)
    detail = f"导出共 {total} 字节"
    if tool in {"compress", "slim", "resize"} and before:
        message = f"{format_size(before)} → {message}"
        change = abs(before - total) / before
        direction = "减少" if total < before else "增加"
        detail = f"原件共 {before} 字节，{detail}"
        if total != before:
            detail += f"，{direction} {change:.1%}"
    return message, detail
