param([string] $Version = '1.0.0-rc.1')

$ErrorActionPreference = 'Stop'
if ($Version -notmatch '^[0-9A-Za-z.-]+$') { throw 'Invalid release version.' }
$receiver = Split-Path -Parent $PSScriptRoot
$root = Split-Path -Parent $receiver
$buildRoot = Join-Path $receiver 'build\portable'
$dist = Join-Path $buildRoot 'dist'
$name = 'DriveLink Receiver'
$package = Join-Path $dist $name
$outputs = Join-Path $root 'build\release'
New-Item -ItemType Directory -Force -Path $outputs | Out-Null

Push-Location $receiver
try {
    uv run --locked --extra desktop --extra package -- python -m PyInstaller --noconfirm --onedir --windowed `
        --name $name --distpath $dist --workpath (Join-Path $buildRoot 'work') `
        --specpath $buildRoot (Join-Path $PSScriptRoot 'receiver_entry.py')
    if ($LASTEXITCODE -ne 0) { throw 'PyInstaller failed.' }

    uv run --locked --extra desktop --extra package -- python (Join-Path $PSScriptRoot 'copy_notices.py') (Join-Path $package 'Notices')
    if ($LASTEXITCODE -ne 0) { throw 'Could not collect license notices.' }
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'WINDOWS-README.txt') -Destination (Join-Path $package 'README.txt')
    $exe = Join-Path $package "$name.exe"
    $smoke = Start-Process -FilePath $exe -ArgumentList '--smoke-check' -WindowStyle Hidden -PassThru
    if (!$smoke.WaitForExit(30000)) { $smoke.Kill(); throw 'Receiver smoke check timed out.' }
    if ($smoke.ExitCode -ne 0) { throw "Receiver smoke check failed with exit code $($smoke.ExitCode)." }

    $archive = Join-Path $outputs "DriveLink-$Version-Windows-x64.zip"
    Compress-Archive -LiteralPath $package -DestinationPath $archive -Force
    Get-Item -LiteralPath $archive
} finally {
    Pop-Location
}
