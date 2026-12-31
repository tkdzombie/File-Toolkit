File Toolkit 2.3.1   /   Windows x64
解压整个文件夹，然后双击 File Toolkit.exe。请保留 _internal 和 Office 文件夹。
拖入文件，看过预览后改名、选保存位置，再点「确认导出」。同名文件自动编号。
多份 Word、Excel 或 PPT 默认分别转 PDF。照片默认合成一份，可在预览中切换。
Ctrl+V 粘贴截图识字，Ctrl+K 搜工具。首页右键工具可固定到常用。
整页预览时滚轮翻页，放大后滚轮在页内移动。Ctrl+滚轮缩放，Ctrl+0 适应整页。
Ctrl+G 输入页码，Ctrl+Shift+S 编辑输出名。预览生成时仍可修改页码范围。
Ctrl+Shift+C 复制当前页图片。多页识别可以只复制本页，也可以复制全文。
生成预览时就能选保存位置。也可以把一个文件夹直接拖到「保存到」一栏。
保存位置旁的时钟可选最近用过的六个文件夹，退出程序后清空。新任务默认保存在原文件夹。
保存后拖入下一批会新开任务。需要合并到上一批时，点「添加」。
转 Excel 或 CSV 时点「校对」，可对照原稿改数字、纠正整行错列。结束前请先保存或复制。
相同原件、页码、区域和识别模式下可沿用校对。换过原件请先刷新预览。
快捷盘启用后，在原处按住文件半秒再拖动，或在首页改成仅按 Alt 触发。
拖入 SVG 默认转 JPG，快捷盘还可选透明 PNG 或 PDF。
点托盘图标恢复预览，在预览顶部可直接换工具。右击托盘图标可粘贴截图或退出。
不需要快捷盘时，在首页选择「仅保留托盘」。
首页「Word 排版」可选择 Microsoft Word 或 LibreOffice，重新导入时生效。
已安装桌面版 Microsoft Word 时，默认用它导出普通 DOC 和 DOCX，并核对页数。
Word 导出失败或页数不一致时会停止。只用 Word 打开可信文档，请先保存原件中的修改。
LibreOffice 排版可能不同，请在预览中核对页末图片和图注。完整版内置 LibreOffice，
轻量版使用兼容模式或转换 Excel 和 PPT 时需另装 64 位 LibreOffice。
裁剪只改变 PDF 可见范围。灰度及有损压缩会使页面变为图片。请保留原件。

Project and corresponding build instructions
https://github.com/tkdzombie/File-Toolkit/tree/windows-v2.3.1/Windows

Third-party notices and license terms are in Notices, _internal and Office (when included).
Qt for Python and Qt are dynamically linked under LGPLv3. Recipients may replace the
libraries and reverse engineer for debugging modifications to them. Source code:
https://download.qt.io/official_releases/QtForPython/pyside6/PySide6-6.10.2-src/
https://download.qt.io/official_releases/qt/6.10/6.10.2/single/
LibreOffice is an independent, unmodified program distributed under its own licenses.
https://download.documentfoundation.org/libreoffice/src/26.8.4/
https://www.libreoffice.org/about-us/licenses/
Python https://www.python.org/   Pillow https://python-pillow.org/
pypdf https://github.com/py-pdf/pypdf
pypdfium2 and PDFium https://github.com/pypdfium2-team/pypdfium2
PyInstaller https://pyinstaller.org/

OCR uses bundled RapidOCR 1.4.4 and PaddleOCR PP-OCRv4 models via ONNX Runtime.
https://github.com/RapidAI/RapidOCR
https://github.com/PaddlePaddle/PaddleOCR
https://github.com/microsoft/onnxruntime
RapidOCR and PaddleOCR are distributed under the Apache License 2.0.
See Notices/Apache-2.0.txt. Additional library notices are in Notices.
