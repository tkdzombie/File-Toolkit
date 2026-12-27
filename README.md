# File Toolkit

在 Mac 上拖入文件，直接得到结果。默认另存到第一份原件所在的文件夹，同名自动编号。

| 拖到首页或应用图标 | 默认结果 |
| --- | --- |
| Word、Excel、PPT | 各自转成 PDF |
| JPG、PNG、HEIC 等图片 | 合成一份多页 PDF |
| 多份 PDF 或混合文件 | 按顺序合并为 PDF |
| 一份 PDF | 打开编辑，可直接改字、裁剪、重排 |
| 文件夹 | 按文件名自然顺序读取当前层支持的文件 |

**指定操作**　直接拖到工具图标。点击图标可先预览。⌘K 搜索，右键可固定到常用。

**连续处理**　把结果栏里的文件名拖到下一项工具。也可以点「继续处理」或按 ⌘C 拷贝文件。批量导出写入新文件夹。

**改变默认值**　右上角选择保存位置。关闭「拖入即导出」可总是预览。点击闪电可记住支持的设置，右键工具可清除。

**长截图**　拖入后点「调整」→「长图分页 · A4」，可按空白处分页。点闪电记住后，下次拖入自动分页。

## 安装

推荐解压完整版，将 **File Toolkit.app** 移到个人的「应用程序」文件夹。完整版内置 LibreOffice。轻量版导入 Office、RTF、OpenDocument、CSV 和 TSV 时需要单独安装 [LibreOffice](https://www.libreoffice.org/download/)，可放在 `/Applications` 或 `~/Applications`。

本地包针对 Apple 芯片，在 macOS 27.3.1 实机测试。使用本机临时签名，未经 Apple 公证。迁移到其他 Mac 时系统可能阻止启动。可从源码在目标 Mac 本地构建。

## 常用操作

| 快捷键 | 操作 |
| --- | --- |
| ⌘O · ⌘V | 选文件、粘贴文件或截图 |
| ⌘K · ⌘F | 搜索工具、查找文档内容 |
| ⌘1 · ⌘2 | 单页、页面总览 |
| ⌘J · ⌘[ · ⌘] | 跳至指定页、上一页、下一页。拼版预览按输出纸张跳转 |
| ⌘+ · ⌘− · ⌘0 | 放大、缩小、适合窗口。也可以双指缩放 |
| ⌘D · ⌘R | 复制页、向右旋转 |
| ⌘Z · ⇧⌘Z | 撤销、重做 |
| ⌘S · ⇧⌘S | 快速导出、另存为 |
| ⌘P · ⌘/ | 打印、帮助 |

**隐私提示**　普通裁剪可以恢复框外内容。只想导出可见范围时，请勾选「只保留框内图像」。要移除敏感信息，请用「遮盖信息」，再检查导出的新文件及文件名。

工作区随应用退出而关闭，请先导出。应用在本机处理文档，无需注册。文件若在云盘目录，仍可能由系统或云盘客户端同步。

[38 项工具与适用范围](Docs/Tools.md) · [构建、测试与验证记录](Docs/Validation.md) · [第三方组件](Resources/Notices/Components.md)

## 从源码构建

需要 macOS 和带 macOS 26 或更新 SDK 的 Xcode 命令行工具。普通源码包首次构建需要联网下载依赖，脚本会按本机架构校验文件。

```sh
./build.sh --portable
Scripts/verify-app.sh ".build/portable/File Toolkit.app" full
```

网络不稳定时可用同架构的离线源码包（offline-build.zip）。解压进入 FileToolkit 目录，执行 `TOOLKIT_OFFLINE=1 ./build.sh --portable`。程序构建所需的四份第三方归档随包提供。独立测试使用的 Python 库与 Poppler 需另备。

若已有独立的 LibreOffice，可执行 `./build.sh` 生成 `.build/File Toolkit.app`。软件不自动修改文件关联，也不会向 GitHub 发布构建。
