# File Toolkit · Windows

[下载完整版](https://github.com/tkdzombie/File-Toolkit/releases/download/windows-v1.0.0/File-Toolkit-1.0.0-win-x64.zip)　[下载轻量版](https://github.com/tkdzombie/File-Toolkit/releases/download/windows-v1.0.0/File-Toolkit-1.0.0-win-x64-lite.zip)　[校验值](https://github.com/tkdzombie/File-Toolkit/releases/download/windows-v1.0.0/SHA256SUMS)

Windows x64 首版提供 16 个本地文档工具。完整解压 ZIP 后，双击 **File Toolkit.exe**，保留旁边的文件夹。无需安装 Python 或登录。应用没有商业代码签名，Windows 可能提示未知发布者。

- **完整版**包含 LibreOffice，可将 Word、Excel、PowerPoint 和 OpenDocument 文档转成 PDF。排版会受字体和格式兼容性影响。
- **轻量版**可直接处理图片和 PDF。转换 Office 文档需要另装 [64 位 LibreOffice](https://www.libreoffice.org/download/download-libreoffice/)，使用默认安装目录。

![Windows 工具首页](../Docs/Windows/home.png)

## 从拖放开始

把文件拖入窗口，或直接拖到指定工具。先预览，点「确认导出」才会保存。默认写入第一份原件所在目录。重名时自动编号，原件保持不变。多个输入按列表顺序合成一份文档，拆分或批量转图片会创建独立文件夹。

**快捷盘**　首页勾选「资源管理器快捷盘」。从资源管理器或桌面拖起文件后停半秒，也可以按住 Alt 拖动。指向工具松手，回圆心松手取消。仅空闲时接收新任务，支持本地文件，不接收文件夹。

**托盘预览**　在右下角翻页，点原文件夹、桌面、下载或其他文件夹。想调页码、裁剪边距或输出设置，点「详细编辑」继续，保留当前页和保存位置。点托盘图标收起或恢复，右键可退出。快捷盘开启时，关掉主窗口后程序仍可在后台运行。

<p align="center">
  <img src="../Docs/Windows/wheel.png" alt="资源管理器快捷盘" width="300">
  <img src="../Docs/Windows/preview.png" alt="托盘预览和快捷保存" width="320">
</p>

## 操作速查

| 工具 | 用法 |
| --- | --- |
| 转 PDF、合并整理 | 拖入 JPG、PNG、TIFF、BMP、WebP、PDF 和 Office 文档，按上下箭头排顺序。 |
| 裁剪、拼接 | 分别设置左、上、右、下裁剪比例。拼接可选横向或纵向。裁剪只调整可见区域，不能用来永久删除敏感信息。 |
| 拆分、提取页面、反转页序、旋转 | 选页留空处理全部。输入 `3,1-2` 可按 3、1、2 的顺序输出。拆分每页一份。 |
| 多页合一 | 每张排 2、4 或 6 页。 |
| 压缩、灰度 PDF | 选择质量档位。灰度输出及有效的有损压缩会将页面转为图片，文字无法选中。 |
| 转 PNG、转 JPG、转长图 | 可逐页导出或拼成一张竖向长图。 |
| 提取文字、清除元数据 | 提取现有文字层为 TXT。清除文档属性及页面元数据不能替代隐私审查。 |

首版不支持加密 PDF、扫描件 OCR、PDF 原文改写或 Mac 版的表格核对。请保留原件，导出签名、表单、书签或批注文档后须核对结果。

![编辑页与保存位置](../Docs/Windows/editor.png)

## 从源码构建

在 Windows x64 上使用 Python 3.12 和 PowerShell 7，在仓库根目录执行以下命令。完整版构建会下载固定版本的 LibreOffice MSI，核对 SHA-256，解包到发行目录。

~~~powershell
python -m venv .build\win-env
.\.build\win-env\Scripts\Activate.ps1
python -m pip install -r Windows\requirements.txt
.\Windows\build.ps1
.\Windows\test-package.ps1 -Archive Releases\Windows\File-Toolkit-1.0.0-win-x64.zip -Report .build\full-check
.\Windows\test-package.ps1 -Archive Releases\Windows\File-Toolkit-1.0.0-win-x64-lite.zip -Report .build\lite-check
~~~

产物在 `Releases\Windows`。组件说明见 [Readme.txt](Readme.txt) 和压缩包内随附的许可文件。

## Windows 实测记录

[查看 1.0.0 构建和验证日志](https://github.com/tkdzombie/File-Toolkit/actions/runs/52283116248)

| GitHub 托管虚拟机 | 轻量版 | 完整版 |
| --- | --- | --- |
| [Windows Server 2025 x64](https://github.com/tkdzombie/File-Toolkit/actions/runs/52283116248/job/161687973692) | 24 项通过 | 24 项通过 |
| [Windows 11 Enterprise 26200 Arm64](https://github.com/tkdzombie/File-Toolkit/actions/runs/52283116248/job/161690098553) | 24 项通过 | 24 项通过 |

两台机器运行同一批 x64 压缩包，Windows 11 Arm 使用系统的 x64 兼容能力。每次测试把程序解压到含中文和空格的目录后启动，使用合成样本检查页面尺寸、像素、顺序、原件保护、重名编号和导出失败重试。完整版实测将两页 DOCX 转为 PDF 并读回文字，轻量版在未安装 LibreOffice 时检查提示。

上面的截图来自 Windows Server 实际运行的程序。拖放测试使用 Qt 模拟事件，文件夹选择器使用预设返回值。尚未在实体电脑上手动检查资源管理器长按、跨屏拖动、系统文件夹对话框和安全提示。未在 Windows 10 上验证。
