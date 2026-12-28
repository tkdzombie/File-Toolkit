param([Parameter(Mandatory)][string]$Archive, [Parameter(Mandatory)][string]$Report)
$ErrorActionPreference = 'Stop'
$dest = Join-Path $env:TEMP ("文档 测试-" + [guid]::NewGuid().ToString('N').Substring(0,6))
$env:TOOLKIT_REPORT = [IO.Path]::GetFullPath($Report)
$exe = Join-Path $dest "File Toolkit\File Toolkit.exe"
try {
    [IO.Compression.ZipFile]::ExtractToDirectory([IO.Path]::GetFullPath($Archive), $dest)
    if (!(Test-Path $exe)) { throw "Archive layout error" }
    if ($Archive -notlike '*-lite.zip' -and !(Test-Path (Join-Path $dest "File Toolkit\Office\program\soffice.com"))) {
        throw "Missing bundled Office runtime"
    }
    $p = Start-Process -FilePath $exe -ArgumentList '--self-test' -PassThru
    if (!$p.WaitForExit(240000)) { $p.Kill($true); throw 'Application test timed out' }
    $log = Join-Path $env:TOOLKIT_REPORT 'results.txt'
    if (!(Test-Path $log)) { throw "Application could not start, exit $($p.ExitCode)" }
    Get-Content $log
    if ($p.ExitCode -ne 0 -or (Get-Content $log -Tail 1) -ne 'OK') { throw "Self-test failed" }
} finally {
    Remove-Item -Recurse -Force -LiteralPath $dest -ErrorAction SilentlyContinue
    Remove-Item Env:TOOLKIT_REPORT -ErrorAction SilentlyContinue
}
