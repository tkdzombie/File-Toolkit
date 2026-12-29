"""Editable Office operations. No macros, shell invocation or formula evaluation."""

import csv
import io
import re
import shutil
from copy import copy
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

from engine import Product, office_pdf
from PIL import Image
from recognition import FONT, add_rows
from reportlab.pdfbase.pdfmetrics import stringWidth
from reportlab.pdfgen.canvas import Canvas

FAMILIES = [("docx", "doc", "odt"), ("xlsx", "xls", "ods"), ("pptx", "ppt", "odp")]


def text_pdf(text, path):
    canvas = Canvas(str(path), pagesize=(595, 842))
    y = 792
    for line in text.splitlines() or [""]:
        row = ""
        width = 0
        for ch in line.expandtabs(4) + "\n":
            size = stringWidth(ch, FONT, 11)
            if ch == "\n" or width + size > 515:
                if y < 40:
                    canvas.showPage()
                    y = 792
                canvas.setFont(FONT, 11)
                canvas.drawString(40, y, row)
                y -= 17
                row = ""
                width = 0
            width += size
            row += ch
    canvas.save()
    return path


def validate(path):
    with ZipFile(path) as archive:
        info = archive.infolist()
        if (
            len(info) > 30000
            or sum(i.file_size for i in info) > 1_000_000_000
            or any(i.file_size > 128_000_000 for i in info)
        ):
            raise ValueError("文档展开后过大，请分批处理。")
        if any(
            i.flag_bits & 1
            or i.filename.lower().endswith("vbaproject.bin")
            or "_xmlsignatures" in i.filename.lower()
            for i in info
        ):
            raise ValueError("请选择未加密、无宏和未签名的文档。")


def slim(path, dest, variant, limit):
    if limit and path.stat().st_size <= limit:
        shutil.copyfile(path, dest)
        return
    for idx in [2, 0, 1] if limit else [variant]:
        with ZipFile(path) as z, ZipFile(dest, "w", compression=ZIP_DEFLATED) as out:
            for key in z.namelist():
                raw = z.read(key)
                if re.fullmatch(
                    r"(word|xl|ppt)/media/[^/]+\.(jpg|jpeg|png)", key, re.IGNORECASE
                ):
                    with Image.open(io.BytesIO(raw)) as im:
                        if not getattr(im, "is_animated", False):
                            im.thumbnail(
                                ([1800, 1200, 2880][idx],) * 2, Image.Resampling.LANCZOS
                            )
                            buf = io.BytesIO()
                            im.save(
                                buf, im.format, quality=[80, 62, 90][idx], optimize=True
                            )
                            if buf.tell() < len(raw):
                                raw = buf.getvalue()
                out.writestr(key, raw)
        if not limit or dest.stat().st_size <= limit:
            break
    if dest.stat().st_size >= path.stat().st_size:
        shutil.copyfile(path, dest)
    if limit and dest.stat().st_size > limit:
        raise ValueError("压缩后仍超出指定上限，请提高 KB。")


def source_tables(path):
    if path.suffix.lower() in {".csv", ".tsv"}:
        with path.open(encoding="utf-8-sig", newline="") as f:
            yield list(
                csv.reader(f, delimiter="," if path.suffix.lower() == ".csv" else "\t")
            )
    else:
        from openpyxl import load_workbook

        if path.suffix.lower() != ".xlsx":
            raise ValueError("表格汇总支持 XLSX、CSV 和 TSV。")
        wb = load_workbook(path, keep_links=False)
        for ws in wb:
            if ws.sheet_state != "visible":
                continue
            if ws.max_column > 512 or ws.max_row * ws.max_column > 1000000:
                raise ValueError("表格过大，请缩小范围。")
            hidden = set()
            for col in ws.column_dimensions.values():
                if col.hidden:
                    col.reindex()
                    hidden.update(range(col.min, col.max + 1))
            rows = []
            for n, row in enumerate(ws.rows, 1):
                if ws.row_dimensions[n].hidden:
                    continue
                values = []
                for i, c in enumerate(row, 1):
                    if i in hidden:
                        continue
                    if c.data_type == "f":
                        raise ValueError("请先把公式转换为值，或用文档拆合保留公式。")
                    values.append(None if c.number_format == ";;;" else c.value)
                if any(x is not None for x in values):
                    rows.append(values)
            if rows:
                yield rows
        wb.close()


def sheets(files, opt, target):
    from openpyxl import Workbook

    sources = [t for f in files for t in source_tables(f) if t]
    if not sources:
        raise ValueError("没有可见数据。")
    tables = []
    columns = []
    for table in sources:
        names = [str(v or "").strip() for v in table[0]]
        if (
            not all(names)
            or len(set(names)) != len(names)
            or any(len(r) > len(names) for r in table)
        ):
            raise ValueError("首行需有完整且不重复的列名。")
        columns.extend(n for n in names if n not in columns)
        tables.append([dict(zip(names, r)) for r in table[1:]])
    keys = (
        [x.strip() for x in opt.value.replace("，", ",").split(",")]
        if opt.value and opt.choice != 5
        else columns[:1]
    )
    if opt.choice in (2, 3, 4) and any(k not in columns for k in keys):
        raise ValueError("请填写匹配列名。可选 " + "、".join(columns))

    def index(rows):
        data = {}
        for row in rows:
            key = tuple(row.get(k) for k in keys)
            if any(v in ("", None) for v in key) or key in data:
                raise ValueError("匹配列须唯一且非空。")
            data[key] = row
        return data

    results = {}
    titles = {}
    if opt.choice in (3, 4):
        if len(tables) != 2:
            raise ValueError("请选择两张表。")
        left, right = tables
        lookup = index(right)
        if opt.choice == 4:
            before = index(left)
            diff = [keys + ["变化", "字段", "原值", "新值"]]
            fields = [col for col in columns if col not in keys]
            for key in dict.fromkeys([*before, *lookup]):
                a, b = before.get(key, {}), lookup.get(key, {})
                change = "新增" if not a else "删除" if not b else "修改"
                if not fields and (not a or not b):
                    diff.append([*key, change, None, None, None])
                for col in fields:
                    if not a or not b or a.get(col) != b.get(col):
                        diff.append([*key, change, col, a.get(col), b.get(col)])
            results["核对"] = diff
        else:
            a, b = ([str(v).strip() for v in t[0]] for t in sources)
            if any(k not in a or k not in b for k in keys):
                raise ValueError("两张表都需要匹配列。")
            extra = [x for x in b if x not in keys]
            data = [a + [x + " (右)" if x in a else x for x in extra]]
            for row in left:
                match = lookup.get(tuple(row.get(k) for k in keys), {})
                data.append([row.get(k) for k in a] + [match.get(k) for k in extra])
            results["匹配"] = data
    else:
        seen = set()
        for n, r in enumerate(row for t in tables for row in t):
            values = tuple(r.get(k) for k in columns)
            if opt.choice == 1 and values in seen:
                continue
            if opt.choice == 1:
                seen.add(values)
            group = "汇总"
            if opt.choice == 2:
                # Display names may collide. Keep values and column boundaries
                # distinct, including False, 0 and a literal "空白".
                cells = tuple(r.get(k) for k in keys)
                group = tuple(None if v in ("", None) else (type(v), v) for v in cells)
                if group not in titles:
                    titles[group] = " ".join(
                        "空白" if v in ("", None) else str(v) for v in cells
                    )
            if opt.choice == 5:
                size = int(opt.value or 100)
                if size <= 0:
                    raise ValueError("请输入正整数。")
                group = f"分组 {n // size + 1}"
            results.setdefault(group, [columns]).append(values)
    if not 1 <= len(results) <= 200:
        raise ValueError("请检查数据量，最多拆分 200 组。")
    wb = Workbook()
    wb.remove(wb.active)
    preview = []
    for group, data in results.items():
        title = titles.get(group, group)
        safe = re.sub(r"[\\/:*?\[\]]", "_", title)[:26] or "数据"
        sheet = wb.create_sheet(safe)
        add_rows(sheet, data)
        preview.append(f"{sheet.title}   ·   {len(data) - 1} 行")
        preview.extend(
            "\t".join("" if v is None else str(v) for v in r) for r in data[:12]
        )
    wb.save(target)
    return "\n".join(preview)


def merge_ppt(files, path):
    from pptx import Presentation
    from pptx.opc.constants import RELATIONSHIP_TYPE as RT
    from pptx.opc.package import _Relationship
    from pptx.opc.packuri import PackURI
    from pptx.oxml import parse_xml
    from pptx.oxml.ns import nsdecls

    dest = Presentation(files[0])
    package = dest.part.package
    slides = dest.slides
    used = {str(p.partname) for p in package.iter_parts()}
    for file in files[1:]:
        src = Presentation(file)
        if (src.slide_width, src.slide_height) != (dest.slide_width, dest.slide_height):
            raise ValueError("请使用页面尺寸相同的幻灯片。")
        copied = {src.part: dest.part}

        def clone(part, copied=copied):
            if part in copied:
                return copied[part]
            orig = Path(str(part.partname))
            n = 1
            while True:
                key = PackURI(orig.with_name(f"ft{n}_{orig.name}").as_posix())
                if key not in used:
                    break
                n += 1
            used.add(key)
            new = copied[part] = type(part).load(
                key, part.content_type, package, part.blob
            )
            for rel in part.rels.values():
                obj = rel.target_ref if rel.is_external else clone(rel.target_part)
                new.rels._rels[rel.rId] = _Relationship(
                    key.baseURI,
                    rel.rId,
                    rel.reltype,
                    "External" if rel.is_external else "Internal",
                    obj,
                )
            return new

        masters = dest.part._element.sldMasterIdLst
        for m in src.slide_masters:
            rid = dest.part.relate_to(clone(m.part), RT.SLIDE_MASTER)
            mid = max([int(x.get("id")) for x in masters] + [2147483647]) + 1
            masters.append(
                parse_xml(
                    f'<p:sldMasterId {nsdecls("p", "r")} id="{mid}" r:id="{rid}"/>'
                )
            )
        for slide in src.slides:
            rid = dest.part.relate_to(clone(slide.part), RT.SLIDE)
            slides._sldIdLst.add_sldId(rid)
    dest.save(path)


def assemble(files, ext, opt, batch):
    target = batch / ("合并." + ext)
    if opt.choice and len(files) != 1:
        raise ValueError("请选择一份文件拆分。")
    step = int(opt.value or 1)
    if step < 1:
        raise ValueError("每份至少一项。")
    if ext == "docx":
        from docx import Document
        from docx.oxml.ns import qn
        from docxcompose.composer import Composer

        doc = Document(files[0])
        if not opt.choice:
            composer = Composer(doc)
            for file in files[1:]:
                doc.add_page_break()
                composer.append(Document(file))
            composer.save(target)
            return
        body = doc._element.body
        starts = [0]
        for i, item in enumerate(body):
            if (
                i
                and item.xpath('./w:pPr/w:pStyle[@w:val="Heading1" or @w:val="1"]')
                or (
                    i
                    and body[i - 1].xpath('.//w:br[@w:type="page"]|./w:pPr/w:sectPr')
                    and item.tag != qn("w:sectPr")
                )
            ):
                starts.append(i)
        for n, (a, b) in enumerate(zip(starts, starts[1:] + [len(body)]), 1):
            sub = Document(files[0])
            for i, item in enumerate(list(sub._element.body)):
                if not a <= i < b and item.tag != qn("w:sectPr"):
                    sub._element.body.remove(item)
            sub.save(batch / f"{n:03}.docx")
    elif ext == "pptx":
        from pptx import Presentation

        if not opt.choice:
            return merge_ppt(files, target)
        count = len(Presentation(files[0]).slides)
        for start in range(0, count, step):
            deck = Presentation(files[0])
            ids = deck.slides._sldIdLst
            for i, item in enumerate(list(ids)):
                if not start <= i < start + step:
                    deck.part.drop_rel(item.rId)
                    ids.remove(item)
            deck.save(batch / f"{start // step + 1:03}.pptx")
    else:
        from openpyxl import load_workbook

        first = load_workbook(files[0])
        if opt.choice:
            for start in range(0, len(first.sheetnames), step):
                book = load_workbook(files[0])
                for i, sheet in enumerate(list(book)):
                    if not start <= i < start + step:
                        book.remove(sheet)
                    elif any(
                        c.data_type == "f" and "!" in str(c.value)
                        for r in sheet
                        for c in r
                    ):
                        raise ValueError("有跨表引用，请先转为值。")
                book.save(batch / f"{start // step + 1:03}.xlsx")
        else:
            for file in files[1:]:
                for source in load_workbook(file):
                    if source._charts or source._images or source.tables:
                        raise ValueError(
                            "附加工作表含图表、图片或结构化表，暂不支持合并。"
                        )
                    dest = first.create_sheet(source.title)
                    dest.sheet_state = source.sheet_state
                    for row in source:
                        for cell in row:
                            if cell.data_type == "f" and "!" in str(cell.value):
                                raise ValueError("请先处理跨表公式。")
                            c = dest[cell.coordinate]
                            c.value = cell.value
                            c.data_type = cell.data_type
                            for attr in (
                                "font",
                                "alignment",
                                "border",
                                "fill",
                                "number_format",
                                "protection",
                            ):
                                setattr(c, attr, copy(getattr(cell, attr)))
                    for merged in source.merged_cells.ranges:
                        dest.merge_cells(str(merged))
                    for k, col in source.column_dimensions.items():
                        dest.column_dimensions[k].width = col.width
            first.save(target)


def office_job(files, opt, folder, name):
    if opt.tool == "images":
        from imaging import extract_images

        return extract_images(files, opt, folder, name)
    batch = folder / "batch"
    batch.mkdir()
    info = ""
    extensions = [f.suffix[1:].lower() for f in files]
    for f, ext in zip(files, extensions):
        if ext in {"docx", "pptx", "xlsx"}:
            validate(f)
        elif opt.tool not in {"format", "sheets"}:
            raise ValueError("请选择 DOCX、XLSX 或 PPTX。")
    if opt.tool == "sheets":
        info = sheets(files, opt, batch / "数据.xlsx")
    elif opt.tool == "assembly":
        if len(set(extensions)) != 1:
            raise ValueError("合并需要相同格式。")
        assemble(files, extensions[0], opt, batch)
    else:
        for n, (f, ext) in enumerate(zip(files, extensions), 1):
            prefix = f"{n:03}-{f.stem[:90]}"
            if opt.tool == "format":
                family = next((g for g in FAMILIES if ext in g), None)
                if not family:
                    raise ValueError("请选择 Office 或 OpenDocument 文档。")
                fmt = family[opt.choice]
                converted = f if fmt == ext else office_pdf(f, folder / str(n), fmt)
                shutil.copyfile(converted, batch / (prefix + "." + fmt))
            else:
                slim(
                    f,
                    batch / (prefix + "." + ext),
                    opt.choice,
                    int(opt.value or 0) * 1000,
                )
    items = sorted(batch.iterdir())
    if not items:
        raise ValueError("没有可导出内容。")
    summary = info or "\n".join(
        f"{f.name}    {f.stat().st_size / 1000:,.1f} KB" for f in items
    )
    preview = text_pdf(summary, folder / "summary.pdf")
    from pypdf import PdfReader

    single = len(items) == 1
    return Product(
        items[0] if single else batch,
        name + items[0].suffix if single else name,
        (preview,),
        len(PdfReader(preview).pages),
        (summary,),
    )
