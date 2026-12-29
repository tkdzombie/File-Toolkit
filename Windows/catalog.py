"""Search terms from the user's workflow, independent of the UI layout."""

import re
import unicodedata

from engine import TOOLS
from features import GROUPS, NOTES, VARIANTS

ALIASES = {
    "pdf": "word转pdf docx转pdf excel转pdf xlsx转pdf ppt转pdf pptx转pdf 文档转pdf txt转pdf svg转pdf 另存pdf",
    "photo": "图片转pdf 照片转pdf jpg转pdf png转pdf heic转pdf 扫描件转pdf 长图分页 分页打印",
    "docx": "pdf转word pdf转docx 图片转word 扫描件转word 可编辑文档",
    "xlsx": "pdf转excel pdf转xlsx pdf转表格 图片转表格 图片转excel 表格识别 表格提取 识别表格",
    "pptx": "pdf转ppt pdf转pptx 图片转ppt 幻灯片",
    "jpg": "svg转jpg pdf转jpg 图片转jpg pdf转图片 png转jpg",
    "png": "svg转png pdf转png pdf转图片 jpg转png",
    "long": "pdf转长图 拼长图 长截图",
    "csv": "pdf转csv 表格数据",
    "text": "文字识别 截图转文字 图片转文字 pdf转文字 识别文字 复制文字 扫描件转文字 pdf转txt 取字",
    "searchable": "双层pdf 文字层 ocr 可检索pdf",
    "md": "pdf转markdown pdf转md",
    "rtf": "pdf转rtf",
    "html": "pdf转网页 pdf转html",
    "merge": "合并pdf pdf合并 双面扫描 页面排序 删除空白页 去重 删除页面",
    "crop": "pdf裁剪 扫描去白边 剪裁 裁边 裁切 切边",
    "split": "pdf拆分 分割pdf 分章 分页 按大小拆分",
    "extract": "提取指定页 抽页",
    "grid": "拼版 合版 打印",
    "scan": "校正 拉直 纠偏 去阴影 矫正 文档增强",
    "compress": "压缩pdf pdf压缩 压缩到指定大小 目标大小 缩小pdf 文件太大",
    "resize": "图片压缩 压缩图片 改大小 像素 dpi",
    "mark": "页码 页眉 页脚 连续编号 水印",
    "cutout": "去背景 透明底 去白底 换底色 提取签名",
    "cards": "身份证复印 证件复印 证件照排版",
    "codes": "二维码 条形码 扫码",
    "protect": "加密 pdf加密 设置密码",
    "outline": "书签 章节 目录 bookmark",
    "images": "导出图片 提取原图",
    "edit": "pdf编辑 改字 修改文字 插图 替换图片",
    "sign": "签字 盖章 批注 标注 画笔 高亮",
    "form": "填表 填写表格",
    "redact": "涂黑 打码 脱敏 遮挡隐私",
    "compare": "对比 比较 合同对比 合同比对 版本差异 文字对比",
    "visual": "外观对比 图片对比 版式差异",
    "sheets": "excel合并 合并表格 对账 按列拆分 数据汇总",
    "assembly": "合并word 拆分word 合并ppt 拆分ppt",
}


def normalize(text):
    text = unicodedata.normalize("NFKC", text).casefold().replace("jpeg", "jpg")
    text = re.sub(r"\s+to\s+|->|→|转换为|转换成|转为|转成", "转", text)
    return "".join(text.split())


def search_tools(query):
    query = normalize(query)
    if query == "svg":
        return ["jpg", "png", "pdf", "resize"]
    matches = []
    for key, title in TOOLS.items():
        terms = [key, normalize(title), *ALIASES.get(key, "").split()]
        if key in GROUPS["PDF"].split():
            terms.extend(("pdf", "pdf" + normalize(title)))
        if query in terms[:2]:
            rank = 0
        elif query in terms:
            rank = 1
        elif any(query in item for item in terms):
            rank = 2
        elif any(query in normalize(t) for t in VARIANTS.get(key, [])):
            rank = 3
        elif query in normalize(NOTES.get(key, "")):
            rank = 4
        else:
            continue
        matches.append((rank, key))
    return [key for _, key in sorted(matches, key=lambda item: item[0])]


def pinned_tools(preferences):
    stored = preferences.value("pinned", "")
    if not isinstance(stored, str):
        return []
    return list(dict.fromkeys(k for k in stored.split() if k in TOOLS))[:16]
