param([Parameter(Mandatory)][string]$Destination)
$ErrorActionPreference = "Stop"
$msi = Join-Path $env:TEMP "LibreOffice_26.8.4_Win_x86-64.msi"
$sha = "EE44CBDB322E78EB730CCC4F6A3363443F71918B8AC7970DD3297A44DA4588DB"
$mirrors = @(
    "https://ftp.osuosl.org/pub/tdf/libreoffice/stable/26.8.4/win/x86_64",
    "https://download.documentfoundation.org/libreoffice/stable/26.8.4/win/x86_64",
    "https://downloadarchive.documentfoundation.org/libreoffice/old/26.8.4.1/win/x86_64",
    "https://www.mirrorservice.org/sites/download.documentfoundation.org/tdf/libreoffice/stable/26.8.4/win/x86_64"
)
foreach ($url in $mirrors) {
    if ((Test-Path $msi) -and (Get-FileHash $msi).Hash -eq $sha) { break }
    Write-Host "Fetching verified Office component from $url"
    curl.exe --proto "=https" --proto-redir "=https" --connect-timeout 15 --max-time 420 --speed-time 30 --speed-limit 400000 -fsSL "$url/LibreOffice_26.8.4_Win_x86-64.msi" -o $msi
}
if (!(Test-Path $msi) -or (Get-FileHash $msi).Hash -ne $sha) { throw "LibreOffice MSI verification failed" }
$folder = [IO.Path]::GetFullPath($Destination)
New-Item -ItemType Directory -Force -Path $folder | Out-Null
$process = Start-Process msiexec.exe -ArgumentList ('/a "' + $msi + '" /qn TARGETDIR="' + $folder + '"') -Wait -PassThru
if ($process.ExitCode -ne 0) { throw "MSI extraction failed: $($process.ExitCode)" }
$exe = Get-ChildItem -Path $folder -Recurse -Filter soffice.com | Select-Object -First 1
if (!$exe) { throw "Missing soffice.com" }
Write-Host $exe.FullName
& $exe.FullName --headless --version
if ($LASTEXITCODE) { throw "LibreOffice did not start" }
