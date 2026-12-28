<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Brand/cover-dark.png">
    <img src="Docs/Brand/cover.png" width="100%" alt="File Toolkit · Mac 上的本地文档工具箱">
  </picture>
</p>

<p align="center">
  <strong>拖入 Word 或图片转成 PDF，拖入多份 PDF 合成一份。</strong><br>
  42 项工具在 Mac 上运行，无需注册或上传文档。
</p>

<p align="center">
  <a href="https://github.com/tkdzombie/File-Toolkit/releases/download/v3.8.0/File-Toolkit-3.8.0-arm64.zip"><img src="Docs/Brand/full.png" width="146" alt="下载完整版"></a>&nbsp;&nbsp;
  <a href="https://github.com/tkdzombie/File-Toolkit/releases/download/v3.8.0/File-Toolkit-3.8.0-arm64-lite.zip"><img src="Docs/Brand/lite.png" width="146" alt="下载轻量版"></a>
</p>

<p align="center">
  Apple 芯片 · <a href="https://github.com/tkdzombie/File-Toolkit/releases/latest">v3.8.0</a> · 本地签名，未经 Apple 公证 · <a href="#安装">安装说明</a>
</p>

<p align="center">
  <a href="https://tkdzombie.github.io/File-Toolkit/">产品主页</a>　·　<a href="Docs/Guide.md">使用指南</a>　·　<a href="Docs/Tools.md">全部工具</a>　·　<a href="https://github.com/tkdzombie/File-Toolkit/issues">问题反馈</a>
</p>

<p align="center">
  <a href="https://tkdzombie.github.io/File-Toolkit/#preview">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="Docs/Brand/window-dark.png">
      <img src="Docs/Brand/window.png" width="100%" alt="File Toolkit 的拖放区和常用工具，点击切换更多界面预览">
    </picture>
  </a>
</p>

## 从拖放开始

**[访达快捷盘](Docs/Guide.md#访达快捷盘)**　拖起文件停半秒，或按住 ⌥ 拖动。指向工具后松手，回到圆心松手取消。3.9 起可在菜单栏翻页预览，确认后再导出。

直接把文件拖到应用图标，结果默认另存到原文件夹。想先看效果，关掉「拖入即导出」。要指定操作，把文件拖到对应工具上。

- **[整理 PDF](Docs/Guide.md#pdf-编辑与整理)**　改字、裁剪、拼接页面，或按目录把整本资料拆成章节。
- **[处理扫描件](Docs/Guide.md#图片和扫描件)**　框选一张表，校对识别结果后存成 Excel。长截图可以按 A4 分页。
- **[核对表格](Docs/Guide.md#office-文档与表格)**　按单号匹配两份清单，查看新增、删除和变更的字段。

[查看界面演示](https://tkdzombie.github.io/File-Toolkit/#preview) · [快捷键](Docs/Guide.md#快捷键) · [导出与隐私](Docs/Guide.md#导出与分享)

## 安装

Apple 芯片 Mac 可下载下列版本，解压后把 **File Toolkit.app** 拖到「应用程序」。

| 版本 | 大小 | 如何选择 |
| --- | ---: | --- |
| [完整版](https://github.com/tkdzombie/File-Toolkit/releases/download/v3.8.0/File-Toolkit-3.8.0-arm64.zip) | 325 MB | 内置 LibreOffice，适合将 Word、Excel 和 PPT 离线转成 PDF。 |
| [轻量版](https://github.com/tkdzombie/File-Toolkit/releases/download/v3.8.0/File-Toolkit-3.8.0-arm64-lite.zip) | 12 MB | 适合 PDF、图片和表格处理。Office 页面转换与预览需另装 LibreOffice。 |

发行包在 macOS 27.3.1 实测，采用本地临时签名，未经 Apple 公证。其他 Mac 可能阻止打开，可选择[在本机编译](Docs/Guide.md#从源码构建)。

## 从源码构建

在 Mac 上安装带 macOS 26 或更新 SDK 的 Xcode 命令行工具后，进入项目目录运行 `./build.sh --portable`。

[构建指南](Docs/Guide.md#从源码构建) · [测试与验证](Docs/Validation.md) · [第三方组件](Resources/Notices/Components.md) · [SHA-256 校验值](https://github.com/tkdzombie/File-Toolkit/releases/download/v3.8.0/SHA256SUMS)
