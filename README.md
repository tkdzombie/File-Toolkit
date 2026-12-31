<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Brand/cover-dark.png">
    <img src="Docs/Brand/cover.png" width="100%" alt="File Toolkit · Windows 与 Mac 本地文档工具箱">
  </picture>
</p>

<p align="center">
  <strong>拖入 Word 或图片转成 PDF，拖入多份 PDF 合成一份。</strong><br>
  Windows 和 Mac 均支持离线 OCR、扫描件转表格和 PDF 编辑。无需注册，文件在本机处理。
</p>

<p align="center">
  <a href="https://github.com/tkdzombie/File-Toolkit/releases/download/windows-v2.3.1/File-Toolkit-2.3.1-win-x64.zip"><img src="Docs/Brand/windows.png" width="146" alt="下载 Windows x64 完整版"></a>&nbsp;&nbsp;
  <a href="https://github.com/tkdzombie/File-Toolkit/releases/download/v4.2.2/File-Toolkit-4.2.2-arm64.zip"><img src="Docs/Brand/mac.png" width="146" alt="下载 Apple 芯片 Mac 完整版"></a>
</p>

<p align="center">
  <a href="Windows/README.md">Windows 2.3.1</a> · <a href="Docs/Guide.md">macOS 4.2.2</a> · <a href="#安装">轻量版与安装说明</a>
</p>

<p align="center">
  <a href="https://tkdzombie.github.io/File-Toolkit/#wheel">用示例 PDF 试试快捷盘</a>　·　<a href="Docs/Guide.md">使用指南</a>　·　<a href="Docs/Tools.md">Mac 工具</a>　·　<a href="https://github.com/tkdzombie/File-Toolkit/issues">问题反馈</a>
</p>

<p align="center">
  <a href="https://tkdzombie.github.io/File-Toolkit/#preview">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="Docs/Brand/window-dark.png">
      <img src="Docs/Brand/window.png" width="100%" alt="File Toolkit 的拖放区和常用工具，点击切换更多界面预览">
    </picture>
  </a>
</p>

## Windows 快速操作

在资源管理器里**原地按住文件半秒再拖**，指向工具后松手。托盘预览可以切换工具、改名和选位置，点「确认导出」才保存。也可改为只在按住 Alt 时触发，或「仅保留托盘」。

**[Word 转 PDF](Windows/README.md#word-转-pdf)**　默认使用已安装的桌面版 Microsoft Word，导出 DOC 和 DOCX 后核对页数。可在首页「Word 排版」切换程序。用 LibreOffice 时请先检查图注、表格和页末文字。

**批量转 PDF**　多份 Office 文档默认分别保存，也能合成一份。生成预览时就能选位置。预览就绪后可把文件夹直接拖到「保存到」一栏。

**SVG 转 JPG**　直接拖进首页，或在快捷盘向右上拖。向右转透明 PNG，向上转 PDF。Mac 和 Windows 的方向相同。

**[离线 OCR](Windows/README.md#离线-ocr)**　Ctrl+V 粘贴截图识字，多页文档可选「复制本页」或「复制全文」。想连版式一起贴进邮件，按 Ctrl+Shift+C 复制当前页图片。

<p align="center">
  <a href="Windows/README.md"><img src="Docs/Windows/ocr.png" alt="Windows 原图与中英文识别结果" width="63%"></a>&nbsp;
  <a href="Windows/README.md"><img src="Docs/Windows/ocr-tray.png" alt="托盘 OCR 快速预览" width="31%"></a>
</p>

[Windows 功能与限制](Windows/README.md) · [运行测试](https://github.com/tkdzombie/File-Toolkit/actions/workflows/windows.yml)

## Mac 快速操作

**[Word 转 PDF](Docs/Guide.md#word-转-pdf-的分页)**　装有 Microsoft Word 时，默认用它导出 DOC 和 DOCX，并核对页数。首页「Word 排版」可切换程序。用 LibreOffice 转换时会先显示预览，请检查页末的图片、图注和表格，再按 `⌘S` 保存。

**[访达快捷盘](Docs/Guide.md#访达快捷盘)**　原地按住文件半秒再拖，松手预览。也能把文件直接拖到菜单栏图标。想让访达拖动完全照旧，选「仅保留菜单栏」。

**菜单栏预览**　读取文件时就能选位置。预览里直接改文件名或批量文件夹名，点「确认导出」才保存。点「详细编辑」会带上刚才填的名称和位置。

**复制一页**　只要文字，选「提取文字」后复制本页或全文。要保留版式，点预览中的「复制当前页为图片」，或在详细编辑按 ⇧⌘C。

<p align="center">
  <a href="https://tkdzombie.github.io/File-Toolkit/#wheel"><img src="Docs/WheelPreview.png" width="40%" alt="Word 转 PDF 的菜单栏预览及保存位置"></a>&nbsp;&nbsp;
  <a href="Docs/Guide.md#访达快捷盘"><img src="Docs/WheelText.png" width="40%" alt="菜单栏复制本页文字或全文"></a>
</p>

直接把文件拖到应用图标，结果默认另存到原文件夹。想先看效果，关掉「拖入即导出」。要指定操作，把文件拖到对应工具上。

- **[整理 PDF](Docs/Guide.md#pdf-编辑与整理)**　改字、裁剪、拼接页面，或按目录把整本资料拆成章节。
- **[处理扫描件](Docs/Guide.md#图片和扫描件)**　框选一张表，校对识别结果后存成 Excel。长截图可以按 A4 分页。
- **[核对表格](Docs/Guide.md#office-文档与表格)**　按单号匹配两份清单，查看新增、删除和变更的字段。

[查看界面演示](https://tkdzombie.github.io/File-Toolkit/#preview) · [快捷键](Docs/Guide.md#快捷键) · [导出与隐私](Docs/Guide.md#导出与分享)

## 安装

### Windows x64

[完整版](https://github.com/tkdzombie/File-Toolkit/releases/download/windows-v2.3.1/File-Toolkit-2.3.1-win-x64.zip) · [轻量版](https://github.com/tkdzombie/File-Toolkit/releases/download/windows-v2.3.1/File-Toolkit-2.3.1-win-x64-lite.zip) · [校验值](https://github.com/tkdzombie/File-Toolkit/releases/download/windows-v2.3.1/SHA256SUMS)

完整解压 ZIP，双击 **File Toolkit.exe**。两版都内置中英文 OCR。已安装桌面版 Word 时，两版都能将普通 DOC、DOCX 转为 PDF。未安装 Word 或需要转换 Excel、PPT 时，建议下载内置 LibreOffice 的完整版。轻量版执行这些操作需另装 64 位 LibreOffice。程序未使用商业代码签名，Windows 可能提示未知发布者。

### macOS

Apple 芯片 Mac 可下载下列版本，解压后把 **File Toolkit.app** 拖到「应用程序」。

| 版本 | 大小 | 如何选择 |
| --- | ---: | --- |
| [完整版](https://github.com/tkdzombie/File-Toolkit/releases/download/v4.2.2/File-Toolkit-4.2.2-arm64.zip) | 325 MB | 内置 LibreOffice，可转换 Excel 和 PPT，未安装 Word 时也能预览并导出 DOC 和 DOCX。 |
| [轻量版](https://github.com/tkdzombie/File-Toolkit/releases/download/v4.2.2/File-Toolkit-4.2.2-arm64-lite.zip) | 12 MB | 装有 Microsoft Word 即可转换普通 DOC 和 DOCX。其他 Office 页面转换与预览需另装 LibreOffice。 |

发行包在 macOS 27.3.1 实测，采用本地临时签名，未经 Apple 公证。其他 Mac 可能阻止打开，可选择[在本机编译](Docs/Guide.md#从源码构建)。

## 从源码构建

[Windows 构建与验证步骤](Windows/README.md#从源码构建)。

在 Mac 上安装带 macOS 26 或更新 SDK 的 Xcode 命令行工具后，进入项目目录运行 `./build.sh --portable`。

[构建指南](Docs/Guide.md#从源码构建) · [测试与验证](Docs/Validation.md) · [第三方组件](Resources/Notices/Components.md) · [SHA-256 校验值](https://github.com/tkdzombie/File-Toolkit/releases/download/v4.2.2/SHA256SUMS)
