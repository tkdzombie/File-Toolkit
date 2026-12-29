param([switch]$TestLite)
$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")
$work = Join-Path $PWD ".build\win-package"
$dist = Join-Path $work "dist"
$target = Join-Path $dist "File Toolkit"
$out = Join-Path $PWD "Releases\Windows"
New-Item -ItemType Directory -Path $out -Force | Out-Null
python -m PyInstaller --noconfirm --noupx --windowed --onedir --name "File Toolkit" --icon "$PWD/Site/media/icon.png" --distpath "$dist" --workpath "$work\bundle" --specpath "$work" --collect-all pypdfium2_raw --collect-all pypdfium2 --collect-data rapidocr_onnxruntime --collect-data docxcompose --collect-data pptx --collect-data docx --collect-data reportlab --collect-binaries onnxruntime --hidden-import PySide6.QtSvg Windows/main.py
if ($LASTEXITCODE) { throw "Build failed" }
Copy-Item Site/media/icon.png "$target\icon.png"
Copy-Item Windows/fixture.png "$target\_internal\fixture.png"
Copy-Item Windows/Readme.txt "$target\Readme.txt"
python Windows/notices.py "$target"
if ($LASTEXITCODE) { throw "License collection failed" }
function New-ToolkitZip([string]$Name) {
    $zip = Join-Path $out $Name
    if (Test-Path $zip) { Remove-Item -LiteralPath $zip }
    [IO.Compression.ZipFile]::CreateFromDirectory($target, $zip, [IO.Compression.CompressionLevel]::Optimal, $true)
    Write-Host "Packaged $Name"
}
New-ToolkitZip 'File-Toolkit-2.2.0-win-x64-lite.zip'
if ($TestLite) {
    & "$PSScriptRoot\test-package.ps1" -Archive "$out\File-Toolkit-2.2.0-win-x64-lite.zip" -Report reports/lite
}
$office = Join-Path $target 'Office'
& "$PSScriptRoot\office.ps1" -Destination $office
Remove-Item -LiteralPath "$office\LibreOffice_26.8.4_Win_x86-64.msi" -ErrorAction SilentlyContinue
New-ToolkitZip 'File-Toolkit-2.2.0-win-x64.zip'
Get-ChildItem "$out\File-Toolkit-2.2.0-win-x64*.zip" | ForEach-Object {
    (Get-FileHash $_.FullName).Hash.ToLowerInvariant() + "  " + $_.Name
} | Set-Content -Encoding ascii "$out\SHA256SUMS"
Get-Content "$out\SHA256SUMS"
