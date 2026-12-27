# Components

File Toolkit is an independent app. Component names identify the original projects. No affiliation or endorsement is implied.

## PDF

The app includes the [qpdf 12.4.4](https://github.com/qpdf/qpdf/releases/tag/v12.4.4) command, library and a separately written helper that uses the qpdf API. The command's runtime library search path is adjusted for the macOS app bundle. File Toolkit applies local ad hoc signatures to these binaries. See qpdf-LICENSE.txt, qpdf-NOTICE.md, OpenSSL-LICENSE.txt, libjpeg-turbo.md and README.ijg in this directory.

This software is based in part on the work of the Independent JPEG Group.

The ContentEditor helper uses [PDFium](https://pdfium.googlesource.com/pdfium/+/main/public/fpdf_edit.h) for read-only inspection of text and image geometry. The [PDFium binary package 162.0.8230.0](https://github.com/bblanchon/pdfium-binaries/releases/tag/chromium/8230) is built without V8 or XFA. File Toolkit signs its library locally. In the built app, see the pdfium directory alongside this notice for the package license, build settings and all accompanying third-party notices.

## Character data

Unicode-Radicals.txt contains Unicode Character Database information. See Unicode-License.txt. The [official data file](https://www.unicode.org/Public/UCD/latest/ucd/CJKRadicals.txt) describes the mapping used for Chinese text.

## Office

The full build includes a separate, unaltered [LibreOffice 26.8.4.1](https://www.libreoffice.org/download/) application from The Document Foundation. Its signed bundle is under Contents/Helpers/LibreOffice.app. Its LICENSE, LICENSE.html, NOTICE and CREDITS.fodt files are in that bundle's Contents/Resources directory. The Document Foundation provides [source code for this release](https://download.documentfoundation.org/libreoffice/src/26.8.4/) and [licensing details](https://www.libreoffice.org/licenses/). The local build script verifies the original installer digest and the signature. The small build uses a separately installed copy if available.
