"""Check the app's freshly generated samples using independent parsers and pixels."""
from pathlib import Path
from io import BytesIO
import subprocess
import sys
if not __debug__:
    sys.exit("Run without -O to enable verification.")
from docx import Document
from openpyxl import load_workbook
from pptx import Presentation
from pypdf import PdfReader
import pypdfium2 as pdfium
from PIL import Image, ImageChops, ImageStat

base = Path(__file__).resolve().parents[1]
qa = Path((base/".build/current-qa").read_text().strip())
qpdf = base/".build/qpdf/bin/qpdf"
assert qa.parent.resolve() == (base/".build").resolve() and qa.name.startswith("qa-")
expected = {"材料": 4, "joined": 1, "notes": 1, "covered": 1, "rotated-cover": 1, "visual": 1, "search-cover": 1,
            "form": 1, "filled": 1, "flattened": 1, "characters": 1, "chapters": 4, "positioned": 2,
            "layout": 1, "divided": 8, "marked": 4, "booklet": 2, "scan": 1, "mono": 1, "prints": 1}
for name, pages in expected.items():
    path = qa / (name + ".pdf")
    subprocess.run([qpdf, "--check", path], check=True, stdout=subprocess.DEVNULL)
    pdf = PdfReader(path, strict=True)
    assert len(pdf.pages) == pages, name
    subprocess.run(["pdftoppm", "-singlefile", "-scale-to", "720", "-cropbox", "-png", path, qa / name], check=True)
    if name in ("covered", "rotated-cover", "search-cover"):
        page = pdf.pages[0]
        assert not page.extract_text() and not page.get("/Annots")
        assert len(page.images) == 1
        xy = (0.83, 0.34) if name == "rotated-cover" else (0.34, 0.17)
        for img in [page.images[0].image, Image.open(qa / (name + ".png"))]:
            rgb = img.convert("RGB")
            assert max(rgb.getpixel((int(xy[0]*img.width), int(xy[1]*img.height)))) < 5, name
        assert b"PRIVATE-" not in path.read_bytes()
    elif name == "chapters":
        assert [(entry.title, pdf.get_destination_page_number(entry)) for entry in pdf.outline] == [
            ("说明 A", 0), ("第二部分 🗂", 2)]
    elif name == "positioned":
        doc = Document(qa / "positioned.docx")
        assert len(doc.sections) == 2 and len(doc._element.xpath("//w:txbxContent")) >= 20
        assert all(s.page_height.pt == 640 and s.page_width.pt == 480 for s in doc.sections)
        for i, page in enumerate(pdf.pages):
            txt = "".join(page.extract_text().split())
            assert "材料清单" in txt and f"PRIVATE-{i+1}82" in txt and "经办人" in txt, txt
    elif name == "booklet":
        for index, pair in enumerate([("482", "182"), ("282", "382")]):
            text = pdf.pages[index].extract_text()
            assert text.index(pair[0]) < text.index(pair[1])
    elif name == "filled":
        fields = {k: v.get("/V") for k,v in pdf.get_fields().items()}
        assert fields == dict(Name="测试中文 Sample", City="Shanghai", Room="/B", Copy="/Yes",
                              Locked="READ ONLY", Password=None, Signature=None)
        appearances = [ref.get_object()["/AS"] for ref in pdf.pages[0]["/Annots"] if "/AS" in ref.get_object()]
        assert appearances == ["/Yes", "/Off", "/B"]
    elif name == "flattened":
        assert not pdf.get_fields() and not pdf.pages[0].get("/Annots")
        text = pdf.pages[0].extract_text()
        assert "测试中文 Sample" in text and "Shanghai" in text and "READ ONLY" in text
    elif name == "characters":
        assert ''.join(pdf.pages[0].extract_text().split()) == "第1页文件夹牛皮纸袋日期经办人"
    elif name == "visual":
        assert "页面比对" in pdf.pages[0].extract_text()
    elif name == "layout":
        text = pdf.pages[0].extract_text()
        assert all(f"PRIVATE-{i}82" in text for i in range(1,5))
    elif name == "notes":
        text = pdf.pages[0].extract_text()
        assert "样本签注" in text and "PRIVATE-182" in text
    elif name == "scan":
        scan = pdf.pages[0].extract_text().replace(" ", "").replace("\n", "")
        assert all(str(511+i) in scan for i in range(10)), scan
    elif name == "prints":
        page = pdf.pages[0]
        cells = [a for a, op in page.get_contents().operations if op == b"re" and float(a[2]) < 300]
        assert (page.mediabox.width,page.mediabox.height) == (432,288) and len(cells) == 8
        assert all(abs(float(a[2])*25.4/72 - 25)<0.01 and abs(float(a[3])*25.4/72 - 35)<0.01 for a in cells)
    elif name == "mono":
        image = Image.open(qa / "mono.png").convert("L")
        for x in (0, 1, image.width-2, image.width-1):
            assert min(image.getpixel((x, y)) for y in range(160, image.height - 60)) >= 240
print("PASS  independent PDF parsing, syntax, rendered cover & embedded image, reading order")
source, result = (Image.open(qa / f"{stem}.png").convert("RGB") for stem in ["材料","positioned"])
assert abs(source.width-result.width) <= 1 and source.height == result.height
assert max(ImageStat.Stat(ImageChops.difference(source,result)).mean) < 6
print("PASS  positioned DOCX vs original rendered page, custom paper and Chinese text boxes")
report = (qa/"comparison.html").read_text()
assert report.count('<tr class="diff">') == report.count("<del>") == report.count("<ins>") == 6
assert "PRIVATE-<del>1</del>82" in report and "PRIVATE-<ins>3</ins>82" in report
image = Image.open(qa/"visual.png").convert("RGB")
red = [(x,y) for y in range(100,image.height-30) for x in range(20,image.width//2)
       if (lambda r,g,b: r > g+20 and g < 232)(*image.getpixel((x,y)))]
assert len(red) > 60
print("PASS  visual highlights & escaped character comparison")
with Image.open(qa / "object-alpha.png") as im:
    assert im.mode == "RGBA" and im.getpixel((0,0))[-1] == 0 and im.getpixel((400,340))[-1] > 220
assert (qa/"compressed.jpg").stat().st_size <= 22000
print("PASS  scan, physical photo dimensions, alpha and output budget")
doc = Document(qa / "table.docx")
assert len(doc.tables) == 4 and "102" in doc.tables[0].cell(2, 1).text
book = load_workbook(qa / "table.xlsx", data_only=False)
assert len(book.worksheets) == 4
assert str(book.active["B4"].value) == "102" and str(book.worksheets[3]["B4"].value) == "402"
assert book.active["B4"].data_type == "s"
holes = load_workbook(qa / "holes.xlsx", data_only=False).active
assert holes["B2"].value is None and holes["C2"].value == 12.5 and holes["C2"].number_format == "0.00"
assert holes["C3"].value == -7.2 and holes["C3"].data_type == "n" and holes["B4"].value == 0
summary = load_workbook(qa / "combined.xlsx", data_only=False)
assert summary.sheetnames == ["汇总"]
tab = summary.active
assert tab.freeze_panes == "A2" and tab.auto_filter.ref == "A1:C7"
assert tab.max_row == 7 and tab["C6"].value == "总价" and tab["A2"].value == "001"
assert tab["B3"].value is None and tab["C3"].value == 18.5 and tab["A7"].value == "004"
deck = Presentation(qa / "slides.pptx")
assert len(deck.slides) == 4 and all(len(slide.shapes) >= 1 for slide in deck.slides)
editable = Presentation(qa / "editable.pptx")
assert len(editable.slides) == 2
for i, slide in enumerate(editable.slides):
    boxes = [s for s in slide.shapes if s.has_text_frame]
    assert {"经办人", "日期", "PRIVATE-"+str(i+1)+"82", "材料清单"} <= {s.text for s in boxes}
    assert all(s.rotation == i*90 for s in boxes)
assert "PRIVATE-182" in PdfReader(qa / "editable.pdf").pages[0].extract_text()
print("PASS  DOCX tables, XLSX worksheets, PPTX slide contents")
assert "Report 516" in [p.text for p in Document(qa / "native.docx").paragraphs]
xl = load_workbook(qa / "native.xlsx", data_only=False).active
assert xl["A1"].value == "Report 517" and xl["B1"].value == "=1+2"
slide = Presentation(qa / "native.pptx").slides[0]
assert any(s.has_text_frame and "Report 518" in s.text for s in slide.shapes)
print("PASS  native document text, active spreadsheet formula, editable slide")


def render(stem):
    path = qa / (stem + ".pdf")
    subprocess.run([qpdf, "--check", path], check=True, stdout=subprocess.DEVNULL)
    document = pdfium.PdfDocument(path)
    try:
        assert len(document) == 1
        page = document[0]
        return page.render(scale=2).to_pil().convert("RGB"), page.get_textpage().get_text_bounded()
    finally:
        document.close()


for before, after in [("clip-vector", "clip-pixels"), ("nested", "nested-compressed")]:
    image, text = render(before)
    updated, actual = render(after)
    assert image.size == updated.size and text
    diff = ImageStat.Stat(ImageChops.difference(image, updated)).mean
    assert max(diff) < 2, (after, diff)
    if after == "clip-pixels":
        assert image.size == (720, 800) and not actual and "102" in text
        page = PdfReader(qa / "clip-pixels.pdf", strict=True).pages[0]
        assert not page.extract_text() and len(page.images) == 1
        assert abs(page.images[0].image.width / page.images[0].image.height - 0.9) < .001
    else:
        assert actual == text and text.count("FileToolkit") == 4
        assert 0 < (qa / "nested-compressed.pdf").stat().st_size <= 125000
print("PASS  PDFium pixels, visible-only crop, nested image compression and text fidelity")

# The new text should still be in the same position in reading order, not
# merely drawn at the same place. Use the PDFium reader and the pypdf parser.
import unicodedata
source = pdfium.PdfDocument(qa / "材料.pdf")
first = source[0]
original = first.render(scale=2).to_pil().convert("RGB")
reading = "".join(first.get_textpage().get_text_bounded().split())
source.close()
for name, previous, replacement, bound in [
    ("native-title", "材料清单", "采购明细", (60, 48, 252, 100)),
    ("native-cell", "文件夹", "档案袋", (80, 406, 178, 445)),
]:
    current, mapped = render(name)
    assert "".join(mapped.split()) == reading.replace(previous, replacement), (name, mapped)
    text = PdfReader(qa / (name+".pdf"),strict=True).pages[0].extract_text()
    words = unicodedata.normalize("NFKC", "".join(text.split()))
    assert replacement in words and previous not in words and words.index(replacement) < words.index("102")
    box = ImageChops.difference(original, current).getbbox()
    assert box and all(box[i] >= bound[i] for i in (0, 1)) and all(box[i] <= bound[i] for i in (2, 3)), box
    assert original.getpixel((40, 40)) == current.getpixel((40, 40))
unmoved = pdfium.PdfDocument(qa / "native-picture.pdf")
before = unmoved[0].render(scale=2).to_pil().convert("RGB")
unmoved.close()
moved, caption = render("native-moved")
assert "Keep156" in "".join(caption.split())
assert before.getpixel((800, 460)) == moved.getpixel((620, 460)) == (255, 0, 0)
assert before.getpixel((620, 460)) == moved.getpixel((800, 460)) != (255, 0, 0)
print("PASS  native PDF edits, order of substituted text, original colors and isolated movement of images")

# A white heading on navy, and navy table headers on pale blue, in four pages.
# No change may spill into the interposed identifier or other page furniture.
source = pdfium.PdfDocument(qa / "材料.pdf")
batch = pdfium.PdfDocument(qa / "native-batch.pdf")
strict = PdfReader(qa / "native-batch.pdf", strict=True)
assert len(source) == len(batch) == len(strict.pages) == 4
for i in range(len(source)):
    prior, edited = source[i], batch[i]
    expected = "".join(prior.get_textpage().get_text_bounded().split()).replace("材料", "物料")
    assert expected.count("物料") == 2
    assert "".join(edited.get_textpage().get_text_bounded().split()) == expected
    updated = unicodedata.normalize("NFKC", "".join(strict.pages[i].extract_text().split()))
    assert updated.count("物料") == 2 and "材料" not in updated
    assert not strict.pages[i].images
    left, right = (p.render(scale=2).to_pil().convert("RGB") for p in (prior,edited))
    delta = ImageChops.difference(left, right)
    for r in ((60, 48, 252, 100), (80, 306, 202, 348)):
        assert delta.crop(r).getbbox() is not None
        delta.paste((0,0,0),r)
    assert delta.getbbox() is None, delta.getbbox()
source.close()
batch.close()
print("PASS  eight editable replacements, original text sequence and exact pixels outside their bounds")

# Rebuild the image from just the page XObjects. This catches off-by-one
# clipping, order errors, unexpected resampling and hidden full-image copies.
with Image.open(qa / "scroll.png") as original:
    for rotation in range(4):
        source = original.convert("RGB").rotate(-90*rotation, expand=True)
        doc = PdfReader(qa / f"scroll-{rotation}.pdf",strict=True)
        assert len(doc.pages)==4
        canvas = Image.new("RGB",source.size)
        offset = 0
        for page in doc.pages:
            assert len(page.images) == 1
            part = page.images[0].image.convert("RGB")
            if rotation % 2:
                assert part.height == source.height
                canvas.paste(part, (offset,0))
                offset += part.width
            else:
                assert part.width == source.width
                canvas.paste(part, (0,offset))
                offset += part.height
        assert offset==max(source.size)
        delta = ImageChops.difference(source,canvas)
        assert not delta.getbbox(), (rotation,delta.getbbox(),delta.getextrema())
print("PASS  reassembled 16 paginated photo sections equal the four oriented originals in every pixel")

parts = sorted((qa / "拆分").glob("*.pdf"))
assert len(parts) == 5 and all(0 < p.stat().st_size <= 100_000 for p in parts)
whole = pdfium.PdfDocument(qa / "capacity.pdf")
original = PdfReader(qa / "capacity.pdf",strict=True)
offset = 0
for p in parts:
    subprocess.run([qpdf, "--check", p], check=True, stdout=subprocess.DEVNULL)
    part = pdfium.PdfDocument(p)
    strict = PdfReader(p, strict=True)
    assert len(part)==len(strict.pages)
    for i,page in enumerate(strict.pages):
        source = original.pages[offset]
        assert source.extract_text() == page.extract_text()
        assert len(source.images)==len(page.images)==1
        assert not ImageChops.difference(source.images[0].image.convert("RGB"),
                                         page.images[0].image.convert("RGB")).getbbox()
        left = whole[offset].render(scale=2).to_pil().convert("RGB")
        right = part[i].render(scale=2).to_pil().convert("RGB")
        assert not ImageChops.difference(left,right).getbbox(), (offset,i)
        offset += 1
    part.close()
assert offset==len(whole)==len(original.pages)==9
whole.close()
print("PASS  each part under 100 KB, page order, native text, original scan pixels and identical renders")

# A Chinese paragraph is reflowed as real PDF text. Header and footer must
# remain selectable, in the same order and unchanged in every output pixel.
before, source_text = render("paragraph")
after, reflowed = render("reflow")
target = "Heading采购材料将于周四送达。请当场核对数量，在清单上签字后留存本页。Othernotes"
assert "全部到齐" in unicodedata.normalize("NFKC", source_text)
assert unicodedata.normalize("NFKC","".join(reflowed.split())) == unicodedata.normalize("NFKC",target)
page = PdfReader(qa / "reflow.pdf",strict=True).pages[0]
assert not page.images and not page.get("/Annots")
assert unicodedata.normalize("NFKC","".join(page.extract_text().split())) == unicodedata.normalize("NFKC",target)
poppler = subprocess.check_output(["pdftotext","-raw",qa/"reflow.pdf","-"]).decode()
assert unicodedata.normalize("NFKC","".join(poppler.split())) == unicodedata.normalize("NFKC",target)
delta = ImageChops.difference(before,after)
box = (78,158,596,324)
assert delta.crop(box).getbbox()
delta.paste((0,0,0),box)
assert not delta.getbbox(), delta.getbbox()
print("PASS  paragraph read by PDFium, Poppler and pypdf, no raster substitute or changed pixels outside the text")

prior, old_words = render("art")
adjusted, words = render("art-trimmed")
assert "".join(old_words.split()) == "".join(words.split()) == "BeforeAfter"
assets = PdfReader(qa / "art-trimmed.pdf",strict=True).pages[0].images
art = [asset.image.convert("RGBA") for asset in assets if asset.image.size == (160,40)]
assert len(art) == 1
left, right = (art[0].getpixel((x,20)) for x in (30,130))
assert left[1] > 245 and left[0] < 8 and right[0] > 245 and right[1] < 8
assert abs(left[3]-153) <= 1 and abs(right[3]-153) <= 1
assert adjusted.getpixel((150,440)) == prior.getpixel((78,438))
diff = ImageChops.difference(prior,adjusted)
assert diff.getbbox()
diff.paste((0,0,0),(96,256,584,504))
assert not diff.getbbox(),diff.getbbox()
print("PASS  isolated image trim, transparency, source resolution, horizontal flip and exact pixels at other placements")

# A form placed twice inside another form which is also placed twice. Three
# independent readers check that each changed instance stays in exactly one
# slot. These documents still contain fonts and reusable vector forms.
def check_placed(stem, titles):
    path = qa / (stem + ".pdf")
    pixels, words = render(stem)
    page = PdfReader(path, strict=True).pages[0]
    plain = page.extract_text()
    poppler = subprocess.check_output(["pdftotext", "-raw", path, "-"]).decode()
    assert pixels.size == (2320, 510)
    xobjs = page["/Resources"]["/XObject"]
    assert len(xobjs) == 2 and all(x.get_object()["/Subtype"] == "/Form" for x in xobjs.values())
    for label, raw in (("pdfium", words), ("Poppler", poppler), ("pypdf", plain)):
        data = unicodedata.normalize("NFKC", "".join(raw.split()))
        for title in set(titles):
            assert data.count(title) == titles.count(title), (stem, label, data)
        assert data.count("Project2026") == data.count("Keep156") == 4, (stem, label, data)
    return pixels

def check_deltas(old, new, boxes):
    diff = ImageChops.difference(old, new)
    for box in boxes:
        assert diff.crop(box).getbbox(), box
        diff.paste((0, 0, 0), box)
    assert diff.getbbox() is None, diff.getbbox()

old_panels = check_placed("placed", ["材料清单"] * 4)
new_panels = check_placed("placed-title", ["材料清单","采购清单","材料清单","材料清单"])
check_deltas(old_panels, new_panels, [(657,178,789,224)])
batch_panels = check_placed("placed-batch", ["库房清单","材料清单","材料清单","发货确认"])
check_deltas(old_panels, batch_panels, [(117,178,249,224),(1797,178,1929,224)])
print("PASS  two levels of reused forms, single and batch text replacements, three readers and exact outside pixels")
flip_panels = check_placed("placed-art", ["材料清单"] * 4)
artbox = (1530,250,1640,320)
check_deltas(old_panels, flip_panels, [artbox])
original_art = old_panels.crop(artbox).transpose(Image.Transpose.FLIP_LEFT_RIGHT)
assert ImageChops.difference(original_art, flip_panels.crop(artbox)).getbbox() is None
print("PASS  all 7700 pixels in one flipped placement, unaffected text and identical pixels across the rest of the sheet")

# Different rasterizers may include the final pixel of the painted rectangle.
# Derive Poppler's coverage from the original picture (red and black on
# light blue). Check the same mask after the flip at four resolutions.
for factor in (1, 2, 3, 4):
    frame = []
    for name in ("placed", "placed-art"):
        image = subprocess.check_output(["pdftoppm", "-r", str(72*factor), "-singlefile", qa / (name+".pdf")])
        frame.append(Image.open(BytesIO(image)).convert("RGB"))
    window = (760*factor,120*factor,825*factor,165*factor)
    masks = [item.crop(window).getchannel("G").point(lambda green: 255 if green<10 else 0) for item in frame]
    assert not ImageChops.difference(*masks).getbbox()
    inner = masks[0].getbbox()
    assert inner[:2] == (5*factor,5*factor)
    assert inner[2] in (60*factor,60*factor+1) and inner[3] in (40*factor,40*factor+1)
    painted = tuple(v+window[i % 2] for i,v in enumerate(inner))
    check_deltas(*frame,[painted])
    for index, item in enumerate(frame):
        assert item.getpixel(((768 if index==0 else 817)*factor,155*factor))[0] < 20
        assert item.getpixel(((817 if index==0 else 768)*factor,155*factor))[0] > 230
print("PASS  Poppler preserves every pixel outside the original picture footprint at 72, 144, 216 and 288 dpi")

# Use the declared sample password and verify the entire visible output against
# its marked counterpart in a renderer independent of PDFKit.
locked = qa / "delivery-protected.pdf"
assert PdfReader(locked,strict=True).is_encrypted
subprocess.run([qpdf,locked,"@-","--check"],input=b"--password=sample-open-2026\n",
               check=True,stdout=subprocess.DEVNULL)
scan = qa / "delivery-scan.pdf"
paper = PdfReader(scan,strict=True)
assert not paper.metadata and "/Metadata" not in paper.root_object
marked = pdfium.PdfDocument(qa / "marked.pdf")
protected = pdfium.PdfDocument(locked,password="sample-open-2026")
scanned = pdfium.PdfDocument(scan)
assert len(marked) == len(protected) == len(scanned) == 4
for n,page in enumerate(paper.pages):
    assert not page.extract_text() and not page.get("/Annots")
    assert len(page.images)==1 and page.images[0].image.size==(1050,1400)
    expected = marked[n].render(scale=2).to_pil().convert("RGB")
    obtained = protected[n].render(scale=2).to_pil().convert("RGB")
    assert not ImageChops.difference(expected,obtained).getbbox(),n
    picture = scanned[n].render(scale=2).to_pil().convert("RGB")
    assert max(ImageStat.Stat(ImageChops.difference(expected,picture)).mean) < 4,n
for document in [marked,protected,scanned]:
    document.close()
print("PASS  password-protected delivery matches the marked PDF exactly, metadata-free scans keep page numbers and 1400 px images")


# A catalog-level PieceInfo requires a fresh modification date. Do not strip
# application data or link annotations along with the document's Info dictionary.
from pypdf import PdfWriter
from pypdf.generic import DictionaryObject, NameObject, TextStringObject, DecodedStreamObject
from pypdf.annotations import Link
from tempfile import TemporaryDirectory
with TemporaryDirectory(dir=qa) as directory:
    folder = Path(directory)
    source, target = folder / "source.pdf", folder / "cleaned.pdf"
    sample = PdfWriter()
    sample.add_blank_page(width=255,height=390)
    sample.add_metadata({"/Author":"SAMPLE AUTHOR","/ModDate":"D:20010101140510Z"})
    data = DictionaryObject({NameObject("/Private"):TextStringObject("Workflow"),
                             NameObject("/LastModified"):TextStringObject("D:20010101140510Z")})
    sample.root_object[NameObject("/PieceInfo")] = DictionaryObject({NameObject("/Publisher"):data})
    xmp = DecodedStreamObject()
    xmp.set_data(b"<x:xmpmeta xmlns:x='adobe:ns:meta/'><x:author>QA_XMP</x:author></x:xmpmeta>")
    xmp.update({NameObject("/Type"):NameObject("/Metadata"),NameObject("/Subtype"):NameObject("/XML")})
    sample.root_object[NameObject("/Metadata")] = sample._add_object(xmp)
    sample.add_annotation(page_number=0,annotation=Link(rect=(0,10,150,32),url="https://example.com/"))
    sample.write(source)
    subprocess.run([qpdf.parent / "PageComposer","clean",source,target],check=True)
    subprocess.run([qpdf,"--check",target],check=True,stdout=subprocess.DEVNULL)
    result = PdfReader(target,strict=True)
    assert list(result.metadata)==["/ModDate"] and result.metadata.modification_date.year != 2001
    assert result.root_object["/PieceInfo"]["/Publisher"]["/Private"]=="Workflow"
    assert "/Metadata" not in result.root_object and b"QA_XMP" not in target.read_bytes()
    annot = result.pages[0]["/Annots"][0].get_object()
    assert annot["/Subtype"]=="/Link" and annot["/A"]["/URI"]=="https://example.com/"
print("PASS  clean XMP and original dates while preserving links and PieceInfo with a fresh modification time")

if (qa / "table-area.png").is_file():
    typed = load_workbook(qa / "table-area.xlsx",data_only=False)
    assert len(typed.worksheets)==2
    for sheet in typed.worksheets:
        assert list(sheet.values)==[
            ("材料名称","数量","单位"),("文件夹","102","个"),("牛皮纸袋","105","只"),
            ("标签纸","108","张"),("资料盒","111","个")
        ], list(sheet.values)
    print("PASS  PDF area and pure raster OCR in one workbook, all 30 cells and four single-character counter instances")

for stem in ["review", "review-base", "review-flat"]:
    subprocess.run([qpdf,"--check",qa / (stem + ".pdf")],check=True,stdout=subprocess.DEVNULL)
doc = PdfReader(qa / "review.pdf",strict=True)
base = pdfium.PdfDocument(qa / "review-base.pdf")
marked = pdfium.PdfDocument(qa / "review.pdf")
assert len(doc.pages)==len(marked)==len(base)==4
annotations=["/Highlight","/Underline","/StrikeOut","/Squiggly"]
slots=[(60,60,180,115),(205,60,325,115),(60,330,220,385),(60,770,350,825)]
names=set()
def check_marks(diff,i):
    assert diff.size==(870,880), diff.size
    for j,(a,b,c,d) in enumerate(slots):
        extent=diff.crop((a,b,c,d)).getbbox()
        assert extent and extent[2]-extent[0]>(c-a)*0.8,(i,j,extent)
        lo,hi=[(0,55),(42,55),(20,36),(41,55)][j]
        assert extent[1]>=lo and extent[3]<=hi,(i,j,extent)
        diff.paste((0,0,0),(a-1,b-1,c+1,d+1))
    assert diff.getbbox() is None, (i,diff.getbbox())

for i,page in enumerate(doc.pages):
    notes=[r.get_object() for r in page["/Annots"]]
    assert [a["/Subtype"] for a in notes]==annotations
    for item in notes:
        assert item.raw_get("/P")==page.indirect_reference
        assert len(item["/QuadPoints"])==8 and item["/F"]==4
        appearance=item["/AP"]["/N"]
        assert appearance["/Subtype"]=="/Form" and appearance["/BBox"]==item["/Rect"]
        assert item["/Contents"]=="核对数量 📝\n(1) /Contents，=2+2，< > & \\ /P"
        names.add(item["/NM"])
    expected=base[i].render(scale=2).to_pil().convert("RGB")
    rendered=marked[i].render(scale=2,draw_annots=True).to_pil().convert("RGB")
    hidden=marked[i].render(scale=2,draw_annots=False).to_pil().convert("RGB")
    assert ImageChops.difference(expected,hidden).getbbox() is None
    diff=ImageChops.difference(expected,rendered)
    if i: diff=diff.rotate(i*90,expand=True)
    check_marks(diff,i)
with TemporaryDirectory() as tmp:
    for mode in [[],["-hide-annotations"]]:
        dest=Path(tmp)/str(len(mode))
        subprocess.run(["pdftoppm","-png","-r","144","-cropbox",*mode,qa/"review.pdf",dest],check=True)
    for i in range(4):
        a,b=[Image.open(Path(tmp)/("%d-%d.png"%(k,i+1))).convert("RGB") for k in [0,1]]
        check_marks(ImageChops.difference(a,b).rotate(90*i,expand=True),i)
assert len(names)==16
flat=PdfReader(qa / "review-flat.pdf",strict=True)
assert len(flat.pages)==1 and not flat.pages[0].get("/Annots") and not flat.pages[0].extract_text()
assert len(flat.pages[0].images)==1
print("PASS  16 removable vector markups, rotated crop alignment, Unicode comments and a flattened redacted copy")

from zipfile import ZipFile

word_report=Document(qa / "excerpts.docx")
paragraphs=[p.text for p in word_report.paragraphs]
assert len(word_report.inline_shapes)==2 and "Alpha" in paragraphs and "PUBLIC" in paragraphs
assert "独立批注" in paragraphs and "报价 & 期限" in paragraphs and "=2+2" in paragraphs
assert paragraphs.index("Alpha")<paragraphs.index("独立批注")<paragraphs.index("PUBLIC")
text_report=(qa / "excerpts.txt").read_text(encoding="utf8")
for term in ["Covered","do not include","隐藏内容","链接不作为批注","审阅人 A","校对组"]:
    assert term not in "\n".join(paragraphs) and term not in text_report
for word in ["Alpha","=2+2","独立批注","PUBLIC","报价 & 期限"]:
    assert word in text_report
for name,sizes in [("excerpts",[(317,130),(1404,208)]),("picture-note",[(1300,624)])]:
    with ZipFile(qa/(name+".docx")) as pkg:
        assert pkg.testzip() is None
        assert [Image.open(BytesIO(pkg.read(n))).size for n in sorted(pkg.namelist()) if n.endswith(".png")]==sizes
        assert b"External" not in pkg.read("word/_rels/document.xml.rels")
sheet=load_workbook(qa / "excerpts.xlsx",data_only=False).active
assert sheet.freeze_panes=="A2" and sheet.auto_filter.ref=="A1:G4"
rows=[row[:6] for row in sheet.values]
assert rows==[
    ("文件","原页码","标记","摘录","备注","批注人"),
    ("reader.pdf","1","高亮","Alpha","=2+2","校对组"),
    ("reader.pdf","1","便笺",None,"独立批注","审阅人 A"),
    ("多层.pdf","1","波浪线","PUBLIC","报价 & 期限",None)]
assert sheet["E2"].data_type=="s"
doc=PdfReader(qa/"review.pdf",strict=True)
assert all("/T" not in item.get_object() for page in doc.pages for item in page["/Annots"])
print("PASS  cross-file note reports, literal formula, no implicit author, clipped pictures, separate highlights and visible sticky notes")

for version in ("reader","revised","removed"):
    reader=PdfReader(qa/(version+".pdf"), strict=True)
    assert len(reader.pages)==2 and "/Annots" not in reader.pages[1]
    items=[entry.get_object() for entry in reader.pages[0]["/Annots"]]
    assert len(items)==(3 if version=="removed" else 4)
    assert items[-1]["/A"]["/URI"]=="https://example.com/"
    assert items[-2]["/Contents"]=="隐藏内容" and items[-2]["/F"] & 32
    sticky=items[-3]
    assert sticky["/Subtype"]=="/Text" and sticky["/Rect"]==[165,195,189,219]
    if version=="reader":
        assert sticky["/Contents"]=="独立批注" and sticky["/T"]=="审阅人 A"
    else:
        assert sticky["/Contents"]=="第二轮\n修改 🖇" and sticky["/M"].endswith("Z")
        assert "/T" not in sticky and "/RC" not in sticky
    if version!="removed":
        assert items[0]["/Subtype"]=="/Highlight" and items[0]["/T"]=="校对组"
        assert items[0]["/Contents"]=="=2+2" and items[0]["/QuadPoints"]==[40,455,101,455,40,430,101,430]
    else:
        assert all(item["/Subtype"]!="/Highlight" for item in items)
    if version=="reader":
        body=[page.get_contents().get_data() for page in reader.pages]
    else:
        assert body==[page.get_contents().get_data() for page in reader.pages]
print("PASS  edited and removed an imported note in a copy, preserving source, page streams, links and hidden comments")

for kind,nimages in [("docx",2),("xlsx",1),("pptx",1)]:
    source=qa/("slim."+kind)
    result=qa/("small."+kind)
    assert result.stat().st_size < source.stat().st_size
    with ZipFile(source) as src,ZipFile(result) as dst:
        assert src.namelist()==dst.namelist() and dst.testzip() is None
        altered=[n for n in dst.namelist() if src.read(n)!=dst.read(n)]
        assert len(altered)==nimages and all("/media/" in n for n in altered)
        for name in altered:
            a=Image.open(BytesIO(src.read(name)))
            b=Image.open(BytesIO(dst.read(name)))
            assert a.format==b.format and a.width>b.width and b.width==1800
            assert abs(b.height-1200)<=1
            if name.endswith("transparent.png"):
                assert b.convert("RGBA").getpixel((10,10))[3]==0
            aa=a.convert("RGBA").resize((90,60))
            bb=b.convert("RGBA").resize((90,60))
            avg=ImageStat.Stat(ImageChops.difference(aa,bb)).mean
            assert max(avg)<6, (name,avg)
    before=pdfium.PdfDocument(qa/("slim-"+kind+".pdf"))
    after=pdfium.PdfDocument(qa/("small-"+kind+".pdf"))
    assert len(before)==len(after)>0
    for name in ("slim","small"):
        printed=PdfReader(qa/(name+"-"+kind+".pdf"),strict=True)
        assert sum(len(page.images) for page in printed.pages)>=nimages,(kind,name,"missing printed image")
    for one,two in zip(before,after):
        assert one.get_size()==two.get_size()
        assert one.get_textpage().get_text_bounded()==two.get_textpage().get_text_bounded()
        aa=one.render(scale=1.3).to_pil().convert("RGB")
        bb=two.render(scale=1.3).to_pil().convert("RGB")
        assert aa.size==bb.size
        region=lambda im: ImageChops.difference(im,Image.new('RGB',im.size,'white')).convert('L').point(lambda v:255 if v>48 else 0).getbbox()
        l,r=region(aa),region(bb)
        assert l and r and max(abs(a-b) for a,b in zip(l,r))<=3,(kind,l,r)
    print("PASS  ",kind,source.stat().st_size,"→",result.stat().st_size,"bytes, media only, original text and print extent")
doc=Document(qa/"small.docx")
assert len(doc.inline_shapes)==2 and doc.paragraphs[0].text=="批量压缩 · 保留原文"
book=load_workbook(qa/"small.xlsx")
assert book.sheetnames==["库存"] and len(book.active._images)==1
assert book.active["A4"].value=="=SUM(A2:A3)" and book.active["B1"].value=="000523"
assert load_workbook(qa/"small.xlsx",data_only=True).active["A4"].value==52
ppt=Presentation(qa/"small.pptx")
assert len(ppt.slides)==1 and len(ppt.slides[0].shapes)==1 and ppt.slides[0].shapes[0].image.size[0]==1800
print("PASS  editable paragraphs, formula, cached value, leading zeros, images and slides in compressed Office documents")

originals=[]
for ext in ["docx","xlsx","pptx"]:
    with ZipFile(qa/("slim."+ext)) as source:
        originals.extend(source.read(n) for n in sorted(source.namelist()) if "/media/" in n)
images=sorted((qa/"gallery").iterdir())
assert len(images)==6 and len(originals)==4
assert [i.read_bytes() for i in images[:4]]==originals
soft=Image.open(images[4]).convert("RGBA")
solid=Image.open(images[5]).convert("RGB")
assert soft.size==solid.size==(3,2) and soft.getpixel((0,0))[3]==0
assert soft.getpixel((1,0))==(255,0,0,128) and soft.getpixel((0,1))==(0,0,255,255)
assert solid.getextrema()==((0,0),(255,255),(0,0))
print("PASS  mixed image gallery, original Office bytes, nested PDF images with soft mask, source order")

distinct=list(dict.fromkeys(originals))
filtered=sorted((qa/"gallery-selected").iterdir())
assert len(filtered)==len(distinct) and len(filtered)<4
for data,target in zip(distinct,filtered):
    old=Image.open(BytesIO(data))
    new=Image.open(target)
    assert new.format=="PNG" and old.size==new.size
    delta=ImageChops.difference(old.convert("RGBA"),new.convert("RGBA"))
    assert max(ImageStat.Stat(delta).mean)<1.0
    if old.format=="JPEG":
        assert max(high for low,high in delta.getextrema())<=8
    assert delta.getchannel("A").getbbox() is None
print("PASS  lossless size and alpha, minimum-edge filter, content deduplication and conversion to PNG")

# Reopen the rebuilt Open XML packages with independent readers. Follow
# relationship parts relative to their owners and render against the inputs.
import posixpath
from lxml import etree as ET

def verify_rels(path):
    with ZipFile(path) as parts:
        assert parts.testzip() is None
        names=set(parts.namelist())
        for key in names:
            if key.endswith(".xml"):
                ET.fromstring(parts.read(key))
            if not key.endswith(".rels"):
                continue
            folder=posixpath.dirname(posixpath.dirname(key))
            rels=ET.fromstring(parts.read(key))
            assert len(set(item.get("Id") for item in rels))==len(rels)
            for item in rels:
                link=item.get("Target")
                if item.get("TargetMode")=="External":
                    assert item.get("Type").endswith("/hyperlink") and link.startswith("https://")
                else:
                    target=posixpath.normpath(posixpath.join(folder,link)).lstrip("/")
                    assert target in names,(key,link,target)

def compare_pages(a,b):
    assert a.get_size()==b.get_size()
    assert a.get_textpage().get_text_bounded()==b.get_textpage().get_text_bounded()
    left=a.render(scale=2).to_pil().convert("RGB")
    right=b.render(scale=2).to_pil().convert("RGB")
    assert left.size==right.size
    error=ImageChops.difference(left,right)
    assert not error.getbbox(), error.getbbox()

word=qa/"word-assembly"
for file in word.rglob("*.docx"):
    verify_rels(file)
combined=Document(word/"combined.docx")
assert len(combined.sections)==2 and len(combined.tables)==2 and len(combined.inline_shapes)==2
assert [s.header.paragraphs[0].text for s in combined.sections]==["HEADER Alpha","HEADER Beta"]
assert combined.sections[0].page_width<combined.sections[0].page_height
assert combined.sections[1].page_width>combined.sections[1].page_height
group=pdfium.PdfDocument(word/"combined.pdf")
assert len(group)==2
chapters=sorted((word/"chapters").glob("*.docx"))
assert len(chapters)==2
for i,expected_name in enumerate(["Alpha","Beta"]):
    original=word/(expected_name[0]+".docx")
    chapter=Document(chapters[i])
    assert len(chapter.sections)==1 and len(chapter.inline_shapes)==1 and len(chapter.tables)==1
    assert chapter.paragraphs[0].text==expected_name
    assert chapter.tables[0].cell(0,0).text=="Table "+expected_name
    assert chapter.sections[0].header.paragraphs[0].text=="HEADER "+expected_name
    assert str(chapter.paragraphs[0].style.font.color.rgb)==["D91C42","215BDC"][i]
    with ZipFile(original) as a, ZipFile(chapters[i]) as b, ZipFile(word/"combined.docx") as c:
        picture=a.read("word/media/picture.png")
        assert picture==b.read("word/media/image1.png")==c.read(f"word/media/image{i+1}.png")
    source_page=pdfium.PdfDocument(original.with_suffix(".pdf"))
    result_page=pdfium.PdfDocument(chapters[i].with_suffix(".pdf"))
    assert len(source_page)==len(result_page)==1
    compare_pages(source_page[0],group[i])
    compare_pages(source_page[0],result_page[0])
print("PASS  editable Word, separate portrait and landscape sections, header, style, table, media and exact page pixels")

sections=sorted((word/"sections").glob("*.docx"))
assert len(sections)==2
for i,label in enumerate(["One","Two"]):
    with ZipFile(sections[i]) as part:
        for story in ("comments","footnotes","endnotes"):
            body=part.read("word/"+story+".xml")
            assert label.encode() in body and b"ORPHAN" not in body and [b"Two",b"One"][i] not in body
        for story in ("footnotes","endnotes"):
            rels=part.read("word/_rels/"+story+".xml.rels")
            assert ("https://example.com/"+label).encode() in rels and [b"Two",b"One"][i] not in rels
    src=pdfium.PdfDocument(word/(label.lower()+".pdf"))
    dst=pdfium.PdfDocument(sections[i].with_suffix(".pdf"))
    assert len(src)==len(dst)==1
    compare_pages(src[0],dst[0])
print("PASS  Word comments, footnotes, endnotes, no unintended links and pixel-exact restored sections")

slides_dir=qa/"slide-assembly"
for file in slides_dir.rglob("*.pptx"):
    verify_rels(file)
deck=Presentation(slides_dir/"combined.pptx")
combined_pdf=pdfium.PdfDocument(slides_dir/"combined.pdf")
assert len(deck.slide_masters)==2 and len(deck.slides)==len(combined_pdf)==4
assert len(set(s.slide_id for s in deck.slides))==4
decks=sorted((slides_dir/"parts").glob("*.pptx"))
assert len(decks)==2
for i,name in enumerate(["Orders","Totals"]):
    src=Presentation(slides_dir/(name+".pptx"))
    split=Presentation(decks[i])
    assert len(src.slides)==len(split.slides)==2 and len(split.slide_masters)==1
    left=pdfium.PdfDocument(slides_dir/(name+".pdf"))
    right=pdfium.PdfDocument(decks[i].with_suffix(".pdf"))
    assert len(left)==len(right)==2
    for j,slide in enumerate(src.slides):
        shapes=lambda s:[(sh.text if sh.has_text_frame else "",getattr(getattr(sh,"image",None),"blob",None),
                          sh.left,sh.width,sh.top,sh.height) for sh in s.shapes]
        assert shapes(slide)==shapes(deck.slides[i*2+j])==shapes(split.slides[j])
        assert name in "".join(sh.text for sh in slide.shapes if sh.has_text_frame)
        compare_pages(left[j],combined_pdf[i*2+j])
        compare_pages(left[j],right[j])
print("PASS  PPTX source order, independent masters, editable slide text, original media and exact page pixels")

books_dir=qa/"book-assembly"
for file in books_dir.rglob("*.xlsx"):
    verify_rels(file)
books=load_workbook(books_dir/"joined.xlsx")
values=load_workbook(books_dir/"joined.xlsx",data_only=True)
assert books.sheetnames==["收款 明细","汇总","收款 明细 (2)","汇总 (2)"]
assert [books.defined_names[x].attr_text for x in ["Rate","Rate_2"]]==["16","42"]
pages=pdfium.PdfDocument(books_dir/"joined.pdf")
assert len(pages)==4
groups=sorted((books_dir/"pairs").glob("*.xlsx"))
tabs=sorted((books_dir/"individual").glob("*.xlsx"))
assert len(groups)==2 and len(tabs)==4
for i,(file,number,code,format_code,ink) in enumerate([("first",16,"00060","0.00","FF2175BD"),
                                                        ("second",42,"00078","0.000","FFB12943")]):
    original=pdfium.PdfDocument(books_dir/(file+".pdf"))
    split=pdfium.PdfDocument(groups[i].with_suffix(".pdf"))
    assert len(original)==len(split)==2
    detail,summary=books.worksheets[2*i:2*i+2]
    assert detail["A1"].value==code and detail["B1"].value==number
    assert detail["B1"].font.color.rgb==ink and detail["B1"].number_format==format_code
    assert detail["B2"].value=="=SUM(B1,B1)" and detail["B3"].value==["=Rate*2","=Rate_2*2"][i]
    assert detail["A1"].hyperlink.location=="'"+detail.title+"'!B2"
    assert detail.print_area=="'"+detail.title+"'!$A$1:$B$3"
    assert summary["B1"].value=="='"+detail.title+"'!B2"
    assert summary["A2"].value=='=IF(B1>0,"收款 明细!B2","")'
    assert values.worksheets[2*i+1]["B1"].value==2*number
    one=load_workbook(tabs[i*2])
    two=load_workbook(tabs[i*2+1])
    assert len(one.worksheets)==len(two.worksheets)==1
    assert one.active["A1"].value==code and one.active["B2"].value=="=SUM(B1,B1)"
    assert two.active["B1"].value==2*number and two.active["B1"].data_type=="n"
    assert two.active["A2"].value==summary["A2"].value
    with ZipFile(tabs[i*2+1]) as parts:
        assert not any(b"PRIVATE" in parts.read(name) or code.encode() in parts.read(name)
                       for name in parts.namelist() if name.endswith(".xml"))
    for j in [0,1]:
        compare_pages(original[j],pages[i*2+j])
        compare_pages(original[j],split[j])
print("PASS  XLSX shared strings, leading zeros, styles, print ranges, hyperlinks, formula isolation and exact print pixels")

reports=qa/"rows"
monthly=load_workbook(reports/"汇总.xlsx").active
assert monthly.max_row==11 and monthly.max_column==7
assert monthly.freeze_panes=="A2" and monthly.auto_filter.ref=="A1:G11" and monthly.print_title_rows=="$1:$1"
assert monthly["A2"].value=="0001" and monthly["D8"].value=="65" and monthly["E8"].value=="四月.tsv"
assert monthly["F8"].value=="四月" and monthly["G8"].value==3
groups=load_workbook(reports/"拆分.xlsx")
assert groups.sheetnames==["销售","采购","财务","行政"]
assert [sheet.max_row for sheet in groups]==[5,4,3,2]
for table in groups:
    assert all(row[1]==table.title for row in list(table.values)[1:])
    assert table.print_title_rows=="$1:$1" and table.freeze_panes=="A2"
print("PASS  aligned source headers, row provenance, isolated groups, filters and repeated print titles")
matched=load_workbook(reports/"匹配.xlsx").active
assert [r[-1] for r in list(matched.values)[1:]]==["已匹配"]*4+["未匹配"]
assert matched.cell(3,5).value=="65"
changes=load_workbook(reports/"核对.xlsx").active
assert [r[:2] for r in list(changes.values)[1:]]==[("变化","0002"),("变化","0003"),("删除","0005"),("新增","0006")]
assert changes["H2"].value=="60" and changes["I2"].value=="65" and changes["C2"].value=="数量"
assert changes["H2"].fill.fgColor.rgb=="FFFFE7A8" and changes["I2"].fill.fgColor.rgb=="FFFFE7A8"
assert changes["A4"].fill.fgColor.rgb=="FFFFDCDC" and changes["A5"].fill.fgColor.rgb=="FFCCF2DF"
fixed=load_workbook(reports/"固定.xlsx").active
assert fixed.max_column==5 and fixed.max_row==2
assert fixed["B2"].value==81 and fixed["B2"].number_format=="000000"
assert fixed["C2"].value.strftime("%Y%m%d")=="20110705"
assert fixed["D2"].value==0.25 and fixed["D2"].number_format=="0.00%" and fixed["E2"].value==10
with ZipFile(reports/"固定.xlsx") as z:
    assert z.testzip() is None
    xml=b"".join(z.read(n) for n in z.namelist()).decode()
    assert "<f>" not in xml and all(text not in xml for text in ["隐藏列","私有工作表","3*9","E3*40"])
print("PASS  paired results, missing keys, added and deleted rows, changed-cell styling, 1904 dates and confirmed values only")

visible=load_workbook(reports/"可见日期.xlsx").active
assert visible.max_column==3 and visible.max_row==3 and visible["C2"].value is None
assert visible["A2"].value.strftime("%Y%m%d")=="20240229"
assert visible["B2"].value.strftime("%Y%m%d-%H%M%S.%f")=="20240229-141652.138000"
assert visible["B3"].value.strftime("%H%M%S.%f")=="171300.150000"
assert visible["C3"].data_type=="s" and visible["C3"].value=="=1+1"
with ZipFile(reports/"可见日期.xlsx") as z:
    assert "隐藏的备注".encode() not in b"".join(z.read(n) for n in z.namelist())
compact=load_workbook(reports/"逐项核对.xlsx").active
assert compact.max_row==7 and compact.max_column==6
assert list(compact.values)[:3]==[("状态","单号","部门","字段","原值","新值"),
                                  ("变化","0002","采购","数量","60","65"),
                                  ("变化","0003","销售","项目","附件","说明")]
print("PASS  exact ISO millisecond timestamps, masked values, inert text and composite-key cell differences")
