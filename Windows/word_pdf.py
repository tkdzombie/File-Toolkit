"""Export staged Word files in a separate, short-lived Windows COM session."""

import multiprocessing
import shutil
import sys
from zipfile import ZipFile

import olefile
from defusedxml.ElementTree import fromstring
from pypdf import PdfReader

WORD = "Microsoft Word"
LIBRE = "LibreOffice"
EXTENSIONS = {".doc", ".docx"}
RETRY = (
    "请确认 Microsoft Word 能正常打开文件，或在首页「Word 排版」选择 LibreOffice 预览。"
)


def installed():
    if sys.platform != "win32":
        return False
    import winreg

    try:
        with winreg.OpenKey(winreg.HKEY_CLASSES_ROOT, r"Word.Application\CLSID") as key:
            return (
                winreg.QueryValueEx(key, None)[0].upper()
                == "{000209FF-0000-0000-C000-000000000046}"
            )
    except OSError:
        return False


def validate(path):
    if path.suffix.lower() == ".doc":
        unsupported = "旧版 DOC 格式不受支持或含宏、加密或嵌入对象。请另存为无宏 DOCX，或选择 LibreOffice 预览。"
        try:
            with olefile.OleFileIO(
                str(path), raise_defects=olefile.DEFECT_INCORRECT
            ) as doc:
                if (
                    any(
                        part.casefold()
                        in {"macros", "vba", "_vba_project", "objectpool"}
                        for entry in doc.listdir(streams=True, storages=True)
                        for part in entry
                    )
                    or doc.get_size("WordDocument") > 128_000_000
                ):
                    raise ValueError(unsupported)
                with doc.openstream("WordDocument") as stream:
                    header = stream.read(12)
                flags = int.from_bytes(header[10:], "little")
                if (
                    len(header) != 12
                    or header[:2] != b"\xec\xa5"
                    or int.from_bytes(header[2:4], "little") < 0xC1
                    or flags & 0x8101
                    or not doc.exists("1Table" if flags & 0x200 else "0Table")
                ):
                    raise ValueError(unsupported)
        except (OSError, TypeError, KeyError) as exc:
            raise ValueError(unsupported) from exc
        return

    from office_tools import validate as validate_package

    validate_package(path)
    with ZipFile(path) as archive:
        names = archive.namelist()
        if "word/document.xml" not in names or len(names) != len(set(names)):
            raise ValueError("请用 Word 另存为有效的 DOCX 文件。")
        remaining = 32_000_000
        for part in archive.infolist():
            name = part.filename.lower()
            if not name.endswith(".rels") and name != "[content_types].xml":
                continue
            remaining -= part.file_size
            if remaining < 0 or part.file_size > 4_000_000:
                raise ValueError("文档引用过多，请分段导出。")
            for node in fromstring(archive.read(part)):
                if "macroenabled" in node.get("ContentType", "").lower():
                    raise ValueError("请选择无宏 DOCX 文档。")
                if node.get("TargetMode", "").lower() == "external" and not node.get(
                    "Type", ""
                ).endswith("/hyperlink"):
                    raise ValueError(
                        "文档引用了外部资源，请先嵌入图片或模板，或选择 LibreOffice 预览。"
                    )


def _export(app, copies):
    if app.Visible or app.Documents.Count or app.Name != WORD:
        raise RuntimeError("Word did not start a private session")
    counts = []
    try:
        app.AutomationSecurity = 3  # msoAutomationSecurityForceDisable
        app.DisplayAlerts = 0
        for path in copies:
            # ConfirmConversions, ReadOnly, AddToRecentFiles. Use only this
            # document reference, never ActiveDocument or a running instance.
            document = app.Documents.Open(str(path), False, True, False)
            try:
                document.Repaginate()
                counts.append(int(document.ComputeStatistics(2)))  # wdStatisticPages
                document.ExportAsFixedFormat(
                    str(path.with_suffix(".pdf")), 17, False, 0
                )
            finally:
                document.Close(0)  # wdDoNotSaveChanges
    finally:
        if not app.Visible and not app.Documents.Count:
            app.Quit(0)
    return counts


def _worker(copies, result):
    with result:
        import pythoncom
        from win32com.client import DispatchEx

        if not installed():
            result.send("unavailable")
            return
        try:
            app = DispatchEx("Word.Application", clsctx=pythoncom.CLSCTX_LOCAL_SERVER)
            result.send(_export(app, copies))
        except (
            pythoncom.com_error,
            AttributeError,
            RuntimeError,
            TypeError,
            ValueError,
        ):
            result.send(None)


def run_word(copies):
    """Bound a blocked Office dialog without terminating any WINWORD process."""
    context = multiprocessing.get_context("spawn")
    reader, sender = context.Pipe(duplex=False)
    with reader, sender:
        process = context.Process(target=_worker, args=(copies, sender))
        process.start()
        sender.close()
        try:
            process.join(150 + 30 * (len(copies) - 1))
            if process.is_alive():
                process.terminate()
                process.join()
                raise ValueError("Word 导出超时。" + RETRY)
            if process.exitcode == 0 and reader.poll():
                counts = reader.recv()
                if counts == "unavailable":
                    raise ValueError("未检测到 Microsoft Word。" + RETRY)
                if counts:
                    return counts
        except EOFError:
            pass
        finally:
            process.close()
    raise ValueError("Microsoft Word 未能导出 PDF。" + RETRY)


def convert(files, directory):
    directory.mkdir()
    copies = []
    for index, file in enumerate(files):
        path = directory / (str(index) + file.suffix.lower())
        shutil.copy2(file, path)
        validate(path)
        copies.append(path)
    counts = run_word(copies)
    results = []
    for source, path, expected in zip(files, copies, counts, strict=True):
        pdf = path.with_suffix(".pdf")
        if not pdf.is_file():
            raise ValueError("Word 没有生成 PDF。" + RETRY)
        with pdf.open("rb") as stream:
            actual = len(PdfReader(stream).pages)
        if expected <= 0 or expected != actual:
            raise ValueError(
                f"「{source.name}」在 Word 中有 {expected} 页，PDF 有 {actual} 页。已停止导出，请核对分页。"
            )
        results.append(pdf)
    return results
