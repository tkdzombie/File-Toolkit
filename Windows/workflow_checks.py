"""End-to-end tasks from the editor and tray, run against the packaged app."""

import os

from PIL import Image

from engine import page_image


def check_workflow(window, root, wait, passed):
    documents = root / "连续任务"
    documents.mkdir()
    out = documents / "交付"
    out.mkdir()
    file = documents / "原稿.bmp"
    Image.new("RGB", (132, 97), "red").save(file)
    window.start([file], "pdf")
    wait()
    assert window.product
    window.directory = out
    # Replacing a file through a sync client may preserve size and modified time.
    before = file.stat()
    newer = documents / "修订.bmp"
    Image.new("RGB", (132, 97), "blue").save(newer)
    os.utime(newer, ns=(before.st_atime_ns, before.st_mtime_ns))
    newer.replace(file)
    window.confirm_button.click()
    wait()
    assert not window.saved and not list(out.iterdir()), "exported stale preview"
    assert "原稿.bmp" in window.status.toolTip() and window.refresh.isVisible()
    window.refresh.click()
    wait()
    assert window.product and window.directory == out
    window.confirm_button.click()
    wait()
    assert window.saved and window.saved.parent == out
    assert page_image(window.saved).getpixel((8, 8))[2] > 220
    window.home()
    passed(
        "replaced original blocks export, refresh retains destination and shows the latest pixels"
    )
