# File Toolkit 3.0 · 验证记录

测试机使用 Apple 芯片、macOS 27.3.1（26C91）、Apple Swift 6.4.4。使用合成的中文、英文、数字、表格、矢量、照片和混合扫描样本。未使用用户原稿。

## 已验证

| 检查 | 方式与结果 |
| --- | --- |
| 全量回归 | 优化编译并将警告视为错误，63 组通过。另用 AddressSanitizer 跑完同一批测试。 |
| 独立回读 | 8 组通过。用 Poppler、PDFium、pypdf、qpdf 和 Pillow 对照语法、像素、文字顺序和尺寸。用 python-docx、openpyxl、python-pptx 检查可编辑对象和公式。 |
| 原生组件 | 对两个 C++ 辅助程序启用 AddressSanitizer 与 UndefinedBehaviorSanitizer，检查内容流、资源导入、几何变换、裁剪、书签和拼版。通过。预编译的第三方库没有重新插桩。 |
| 大批量 | 1,203 页拆成 1,203 份单页 PDF，逐份重新打开。另对 1,203 页原生文字逐页核对页码。 |
| 真实窗口 | 验证工具搜索、打开、拖入、拖到下一项工具、连续导出、编辑原文、精确裁剪、表单、遮盖、四角校正、批量换格式和表格校对。实际打开并取消打印面板，未向打印机发送任务。 |
| 故障恢复 | 覆盖取消、损坏输入、空页、超长名称、同名输出、软链接和硬链接、目录误选、处理中原稿被改动、导出时目标被占用。 |
| 组件自检 | 轻量版和完整版均通过签名、动态库路径、资源、JPG、OCR、PDF 原文修改、裁剪、合并和书签检查。完整版额外检查内置 LibreOffice 及中文 Word、Excel、PPT 转 PDF。 |
| 独立目录 | 解压源码，仅复制四份经 SHA-256 校验的原始依赖。重新构建并通过完整版自检、63 组测试与 8 组回读。 |
| 下载故障 | 模拟中断后重试、断网、错误摘要、缓存损坏、软链接与残留临时文件。分别在默认语言环境与 C 语言环境下通过。 |

## 重现方法

使用带 macOS 26 或更新 SDK 的 Xcode 命令行工具。独立回读还需要 Python 3、下列依赖和在 PATH 中可用的 Poppler `pdftoppm` 与 `pdftotext`。

```sh
./build.sh --portable
Scripts/verify-app.sh ".build/portable/File Toolkit.app" full
./build.sh
Scripts/verify-app.sh ".build/File Toolkit.app" lite

python3 -m venv .build/venv
Scripts/test-fetch.sh
.build/venv/bin/python3 -m pip install -r Scripts/requirements.txt
export TOOLKIT_SAMPLES=1 TOOLKIT_BULK_SIZE=1203
TOOLKIT_TEST_CONFIG=release ./test.sh
.build/venv/bin/python3 Scripts/verify.py
ASAN_OPTIONS=halt_on_error=1 TOOLKIT_TEST_CONFIG=asan ./test.sh
.build/venv/bin/python3 Scripts/verify.py
Scripts/test-native.sh
```

`./test.sh` 无参数会运行全部测试。按名称选择时，例如 `./test.sh safe bulk workflow`。两轮测试应按顺序运行，因为独立回读总是读取最近一次生成的样本。损坏样本可能触发 CoreGraphics 诊断，请同时检查退出码和末尾的 PASS。

`Scripts/package.sh --use-build` 会分别压缩、解压并自检两个应用，写入 `Releases`。在干净的 Git 工作树内还会导出白名单内的已提交源文件。将发布文件留在同一目录，执行 `shasum -a 256 -c SHA256SUMS` 可检查完整性。

## 覆盖边界

- 测试仅代表上述样本、设备与系统版本。未在 Intel Mac、其他系统版本、其他打印机或全部第三方阅读器上验证。
- 临时签名用于本机。签名校验通过与 Apple 公证是两项不同的检查。
- OCR、复杂表格、特殊字体与混合版式仍需校对。PDF 编辑不保证恢复任意文档的段落结构或保留数字签名。更多细节见[工具说明](Tools.md)。
