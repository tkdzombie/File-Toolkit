"""Regression checks for the frozen SVG import and export path."""

from PIL import Image
from pypdf import PdfReader
from engine import Options, page_image, publish


def svg_fixture(root):
    file = root / "透明 矢量.SVG"
    file.write_text(
        """<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 120 60">
      <defs><linearGradient id="ink"><stop stop-color="#175ddd" offset="0"/><stop stop-color="#175ddd" offset="1"/></linearGradient>
      <rect id="tile" x="30" y="10" width="60" height="40" fill="url(#ink)"/></defs>
      <use xlink:href="#tile"/>
    </svg>""",
        encoding="utf-8",
    )
    return file


def exercise_svg(work, root, passed):
    source = svg_fixture(root)
    original = source.read_bytes()
    for ext in ("jpg", "png"):
        result = work.build([source], Options(ext))
        assert result.render(0).size == (1320, 660)
        with Image.open(result.source) as image:
            assert image.size == (2200, 1100)
            r, g, b = image.getpixel((1100, 550))[:3]
            assert b > 190 and r < 50
            if ext == "png":
                assert image.getpixel((5, 5))[3] == 0
            else:
                assert min(image.getpixel((5, 5))) >= 250
        passed(f"SVG to {ext} with preserved proportions and correct background")
    pdf = publish(work.build([source], Options()), root)
    page = PdfReader(pdf).pages[0]
    assert tuple(page.mediabox)[2:] == (90, 45)
    assert page_image(pdf).getpixel((600, 300))[2] > 190
    assert source.read_bytes() == original
    mixed = work.build(
        [pdf, source], Options("png", pages="2,1", choice=2, rotations=(90, 0))
    )
    assert mixed.count == 2
    with Image.open(mixed.views[0]) as im:
        assert im.size == (700, 1400) and im.mode == "RGBA"
    assert mixed.render(1).width > 0
    passed("SVG to PDF, mixed input, selected page order and original protection")
    broken = root / "bad.svg"
    for text in [
        "<svg>",
        "<svg width='1000000000' height='50'/>",
        "<svg><image href='file:///outside.jpg'/></svg>",
        "<svg xmlns:xlink='http://www.w3.org/1999/xlink'><use xlink:href='https://example.invalid/#asset'/></svg>",
        "<svg><style>rect{fill:url(https://example.invalid/x)}</style></svg>",
        "<svg><script/></svg>",
        "<!DOCTYPE svg [<!ENTITY e 'example'>]><svg>&e;</svg>",
    ]:
        broken.write_text(text, encoding="utf-8")
        try:
            work.build([broken], Options("jpg"))
        except ValueError:
            continue
        raise AssertionError("Unexpected SVG acceptance " + text)
    passed(
        "invalid SVG, excessive canvas, entities, scripts and external references rejected"
    )
