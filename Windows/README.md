# File Toolkit · Windows 2.3.0

[下载完整版](https://github.com/tkdzombie/File-Toolkit/releases/download/windows-v2.3.0/File-Toolkit-2.3.0-win-x64.zip)　[下载轻量版](https://github.com/tkdzombie/File-Toolkit/releases/download/windows-v2.3.0/File-Toolkit-2.3.0-win-x64-lite.zip)　[校验值](https://github.com/tkdzombie/File-Toolkit/releases/download/windows-v2.3.0/SHA256SUMS)

**完整解压 ZIP，双击 File Toolkit.exe。** 保留旁边的文件夹。无需安装 Python 或登录。Windows 可能提示未知发布者，程序尚未签名。

| 如何选择 | 完整版 | 轻量版 |
| --- | --- | --- |
| 中英文 OCR、可搜索 PDF、扫描件转 Word 和 Excel | 内置 | 内置 |
| 图片与 PDF 工具、表格汇总、Office 拆合与瘦身 | 内置 | 内置 |
| Word、Excel、PPT 转 PDF，Office 格式互转 | 内置 LibreOffice | 需另装 [64 位 LibreOffice](https://www.libreoffice.org/download/download-libreoffice/) 到默认目录 |

![Windows 首页](../Docs/Windows/home.png)

## SVG 转图片

将一张或多张 SVG 拖进首页，默认转白底 JPG。快捷盘右上转 JPG，向右转透明 PNG，向上转 PDF。支持不超过 12 MB 的独立静态 SVG，可内嵌 PNG 或 JPG。请先移除脚本、动画和外部引用。

<img src="../Docs/Windows/svg.png" width="310" alt="SVG 转 JPG 的托盘预览">

## 离线 OCR

- **粘贴截图**　在首页按 Ctrl+V，或右键托盘图标，选「粘贴并识别文字」。只想做成 PDF 时选「粘贴转 PDF」。程序只在执行粘贴时读取剪贴板。
- **复制文字**　在资源管理器中原地按住文件半秒再拖，指向左上角「OCR」松手。单页点「复制文字」。多页先翻到目标页，选「复制本页」或「复制全文」。点「详细编辑」可框选、校对。
- **保留校对**　在同一任务中切换可编辑格式时，原件版本、顺序、页码、框选和识别模式都一致才会沿用校对。条件变化时可复制上次校对，或恢复原范围后继续。只保留最近一份校对，结束任务前请先保存。
- **扫表格**　拖到「转 Excel」或「转 CSV」，框住原稿中的表格，点「校对」逐格修改。缺了空白格时点「补空格」，多了空白格时选中它点「左移」，只影响当前行。可撤销、重做或复制选区。导出前请核对金额和编号。
- **可搜索 PDF**　默认只识别没有文字的页，给扫描页加隐形文字层。已有文字层错误时选「整页重新识别」，会重绘页面并重建文字层，链接与交互内容可能丢失。校对后导出可编辑文字请使用「提取文字 OCR」等转换工具。
- **识别照片**　倾斜或有阴影的纸张可以先用「扫描增强」。手写、竖排及低清照片的结果需要人工复核。模型随包提供，首次打开无需下载。

<p align="center">
  <img src="../Docs/Windows/ocr.png" width="63%" alt="中英文识别校对">
  <img src="../Docs/Windows/ocr-tray.png" width="31%" alt="托盘 OCR">
</p>

![采购清单中的空白格、数量和单号校对](../Docs/Windows/table.png)

## 拖放和保存

把文件拖入窗口、具体工具或快捷盘。回圆心松手取消。托盘预览顶部可切换工具。检查页码、文件名和保存位置，点「确认导出」才会另存，重名自动编号。

**多份文档**　多份 Word、Excel 或 PPT 默认各存一份 PDF，照片默认合成一份。可以在预览里切换。遇到网盘还在下载，可等文件同步完成后点重试。原件在预览后被替换时，请重新加载。

**选位置**　生成预览时就能选目录。预览就绪后，也可以把一个本地文件夹直接拖到「保存到」一栏。这样只会改变保存位置，文件列表和已填的名称保持不变。

**最近位置**　点时钟选择最近使用的文件夹。托盘和编辑器共用最近 6 个位置。同名文件夹会显示路径，可以随时清空。退出程序后清空记录，新任务默认保存到原文件夹。

**复制整页**　点预览右下角的图片按钮，或按 Ctrl+Shift+C，直接粘贴到其他应用。放大时复制的仍是完整页面，不需要先导出图片。

**核对长文档**　整页预览时用滚轮翻页，放大后滚动查看细节。生成预览时可以继续输入页码或文字，等最新预览完成后再确认导出。转 JPG、PNG、灰度或常规压缩时会显示处理进度。

| 操作 | 快捷键 |
| --- | --- |
| 打开文件、粘贴截图或文件 | Ctrl+O、Ctrl+V |
| 搜索工具，支持「Word → PDF」「表格识别」 | Ctrl+K |
| 跳到指定页、前后翻页 | Ctrl+G、Page Up / Page Down |
| 放大核对、恢复整页 | Ctrl+滚轮、Ctrl+0 |
| 复制当前页为图片 | Ctrl+Shift+C |
| 编辑输出名、确认导出 | Ctrl+Shift+S、Ctrl+S |

**连续处理**　保存后拖入新文件、按 Ctrl+O 或使用快捷盘，会独立开始下一批。要继续合并，请点「添加」。尚未保存时，向工作区拖入仍会追加到当前任务。无法写入的目录可直接改选，应用的临时工作目录不能作为保存位置。

默认在原地按住文件约半秒再拖起。直接拖走、拖到文件夹上停留、按住 Ctrl 复制时都不会弹盘。首页「快捷盘」可改为「仅按 Alt 拖动」或关闭。

选「仅保留托盘」可以停用快捷盘手势。单击托盘图标恢复任务，右键可粘贴或退出。快捷盘在空闲时接收本地文件，不接收文件夹。

<p align="center">
  <img src="../Docs/Windows/wheel.png" alt="资源管理器快捷盘" width="300">
  <img src="../Docs/Windows/preview.png" alt="托盘预览和快捷保存" width="320">
</p>

## 47 个工具入口

| 任务 | 用法 |
| --- | --- |
| 转 PDF、图片转 PDF | 接收 Office 文档、UTF-8 文本、常见图片及 HEIC。长图可按 A4 或 Letter 分页。 |
| 转 Word、Excel、PPT | 提取可编辑文字、简单表格或幻灯片。Word 和 PPT 也可使用整页图片。 |
| 提取文字 OCR、转 CSV、Markdown、RTF、网页 | 自动选择文字层或 OCR。CSV 会保护可能被解释成公式的内容，网页可离线打开。 |
| 转 PNG、转 JPG、转长图 | 每页一张或横纵拼接，多个结果会保存到一个新文件夹。 |
| 合并整理、提取页面、旋转、反转页序 | 可输入 `3,1-2` 重排。点「整理页面」拖动、右转、复制或移除。合并可交错排双面扫描、按文件名建书签或移除空白和重复页。 |
| 拆分、裁剪、拼接、分割页面、多页合一 | 可按页数、奇偶、书签、体积、份数或范围拆分。支持去白边、镜像边距、对开分割、2/4/6/9 页拼版、纸张缩放和小册子。 |
| 压缩、灰度 PDF、水印页码、设置密码、清除元数据 | 支持目标 KB 和无损优化。常用 PDF 工具的「导出选项」可组合插图压缩、扫描版、清理、水印、页码和密码。请自行保管密码。 |
| 可搜索 PDF、扫描增强 | 添加 OCR 层，或自动找边、矫正透视，选择彩色、灰度、黑白。 |
| 改图尺寸、智能抠图、证件排版 | 缩放、裁切、补边或输出 HEIC。去白底或框选主体换背景。证件正反面排 A4，一寸、二寸照片排六寸相纸。 |
| 识别条码、提取图片 | 读二维码、条形码并存 CSV。图片可从 PDF 及新式 Office 文档提取、去重。 |
| 编辑图文、填写签名、填写表单 | 修改独立的 PDF 文字对象，框选放图或插字。选签名图片后可手写。表单按 `字段名=值` 每行填写一项，可固定结果。 |
| 遮盖信息、查找替换 | 逐个拖框遮盖，或按词标记、替换、遮盖。OCR 命中可能覆盖整行。遮盖会把整份文件转换为图片型 PDF。 |
| 书签目录、导出重点 | 一行一个「页码 标题」，子级加 `>`，写入新目录。摘录高亮、划线和备注到 TXT、Word 或 Excel。 |
| 文档比对、页面比对 | 两份原稿按列表顺序比较，分别输出 HTML 文字差异报告、并排标红的 PDF。 |
| 格式互转、文档拆合、文档瘦身 | 在 Office 新版、97–2003、OpenDocument 同类格式间转换。合并同类型 DOCX、XLSX、PPTX，按标题、工作表或幻灯片拆分。瘦身保留原格式，可设 KB 上限。 |
| 表格汇总 | 读取 XLSX、CSV、TSV，按列名对齐、去重、分类或分行拆表。匹配和核对接收两张表，多个匹配列用逗号隔开。含公式的表格请先另存为值。 |

![页面整理](../Docs/Windows/board.png)

## 与 Mac 版的差异

Windows 版按独立入口计数，例如 PNG 和 JPG 分列。覆盖 Mac 的 42 类工具，部分高级设置和交互仍有差异。

- 原文替换适用于能独立定位的横排文字，字体可能变化。暂不支持 Mac 版完整段落重排、嵌套图文精细编辑和可视化多级书签拖动。框选放图会覆盖原区域。手写签名仅改变外观。
- Office 拆合优先处理常规文档。带母版、主题、媒体、分节、跨表公式、图表或外链的复杂文件可能被拒绝或改变排版。表格汇总不保留公式和完整样式。扫描增强仅自动找边。
- 暂不读取加密 PDF。普通裁剪、覆盖图片和清除属性都不适合脱敏。提取原图或拆分 Office 文件可能包含隐藏或被裁掉的内容。需要遮盖时另存图片型副本并逐页核对。保留原始签名文件，有损压缩或灰度输出可能丢失文字层、链接和表单。

## 从源码构建

使用 Windows x64、Python 3.12 和 PowerShell 7，在仓库根目录执行。完整版会下载固定版本的 LibreOffice 并核对 SHA-256。依赖和模型说明见 [Readme.txt](Readme.txt) 和发行包内 Notices。

~~~powershell
python -m venv .build\win-env
.\.build\win-env\Scripts\Activate.ps1
python -m pip install -r Windows\requirements.txt
.\Windows\build.ps1 -TestLite
.\Windows\test-package.ps1 -Archive Releases\Windows\File-Toolkit-2.3.0-win-x64.zip -Report .build\full-check
~~~

## Windows 实测记录

[查看 2.3.0 发行包测试日志](https://github.com/tkdzombie/File-Toolkit/actions/runs/52574803470)

| GitHub 托管环境 | 轻量版 | 完整版 |
| --- | --- | --- |
| [Windows Server 2025 x64](https://github.com/tkdzombie/File-Toolkit/actions/runs/52574803470/job/162676033442) | 121 项通过 | 123 项通过 |
| [Windows 11 Arm64](https://github.com/tkdzombie/File-Toolkit/actions/runs/52574803470/job/162680539480) | 121 项通过 | 123 项通过 |

两台虚拟机在含中文和空格的路径中解压同一批 x64 发行包。Windows 11 Arm 使用系统的 x64 兼容模式。两边的检查项目和结果逐项一致，覆盖快速翻页、后台解码、连续输入、未同步文件重试、最近位置、剪贴板保护、OCR、表格校对、批量输出和小屏布局。示例均为合成数据。表格校对截图由同一套 Qt 界面离屏渲染，其余截图来自 Windows Server 2025 测试。

自动化测试使用 Qt 拖放事件和预设的文件夹选择结果。尚未在实体 Windows 电脑上手动验证资源管理器长按、跨屏拖拽、系统文件夹选择框和安全提示。未在 Windows 10 上验证。
