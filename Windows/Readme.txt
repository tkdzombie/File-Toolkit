File Toolkit 2.0.2   /   Windows x64
解压整个文件夹，然后双击 File Toolkit.exe。请保留 _internal 和 Office 文件夹。
将文件拖入主窗口，或拖到指定工具。预览后选择保存位置，点「确认导出」。
保存后拖入下一批会新开任务。需要合并到上一批时，点「添加」。
校对结果可在相同原件、页码、区域和识别模式下沿用。结束任务前请先保存或复制。
快捷盘启用后，在原处按住文件半秒再拖动，或在首页改成仅按 Alt 触发。
拖入 SVG 默认转 JPG，快捷盘还可选透明 PNG 或 PDF。
点右下角托盘图标恢复预览，右击可以退出。处理中的文件请等任务完成后再关闭。
轻量版的 Office 转 PDF 需要安装 64 位 LibreOffice。完整版已内置。
裁剪只改变 PDF 可见范围。灰度及有损压缩会使页面变为图片。请保留原件。

Project and corresponding build instructions
https://github.com/tkdzombie/File-Toolkit/tree/windows-v2.0.2/Windows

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
