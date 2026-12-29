param(
    [Parameter(Mandatory)] [string] $UnsignedApk,
    [Parameter(Mandatory)] [string] $OutputApk,
    [string] $SigningDirectory = (Join-Path $env:LOCALAPPDATA 'DriveLink\Signing'),
    [string] $AndroidSdk = (Join-Path $env:LOCALAPPDATA 'Android\sdk'),
    [string] $JavaHome = 'C:\Program Files\Android\Android Studio\jbr'
)

$ErrorActionPreference = 'Stop'
$source = (Resolve-Path -LiteralPath $UnsignedApk).Path
$destination = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputApk)
if ($source -eq $destination) { throw 'Use a separate path for the signed APK.' }
if (Test-Path -LiteralPath $destination) { throw 'The signed output already exists.' }

$keystore = (Resolve-Path -LiteralPath (Join-Path $SigningDirectory 'drivelink-production.p12')).Path
$credential = Import-Clixml -LiteralPath (Join-Path $SigningDirectory 'drivelink-password.xml')
$tools = Join-Path $AndroidSdk 'build-tools\36.0.0'
$signer = Join-Path $tools 'apksigner.bat'
$zipalign = Join-Path $tools 'zipalign.exe'
$previousJava = $env:JAVA_HOME
$staging = "$destination.pending"
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destination) | Out-Null
try {
    $env:JAVA_HOME = $JavaHome
    $env:DRIVELINK_SIGN_PASSWORD = [Net.NetworkCredential]::new('', $credential).Password
    & $zipalign -c -P 16 4 $source
    if ($LASTEXITCODE -ne 0) { throw 'The unsigned APK did not pass 16 KB ZIP alignment verification.' }
    & $signer sign --ks $keystore --ks-key-alias drivelink --ks-pass env:DRIVELINK_SIGN_PASSWORD `
        --key-pass env:DRIVELINK_SIGN_PASSWORD --out $staging $source
    if ($LASTEXITCODE -ne 0) { throw 'APK signing failed.' }
    & $signer verify --verbose --print-certs $staging
    if ($LASTEXITCODE -ne 0) { throw 'The signed APK did not pass signature verification.' }
    Move-Item -LiteralPath $staging -Destination $destination
    Get-Item -LiteralPath $destination
} finally {
    Remove-Item Env:DRIVELINK_SIGN_PASSWORD -ErrorAction SilentlyContinue
    $env:JAVA_HOME = $previousJava
    if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging }
    if (Test-Path -LiteralPath "$staging.idsig") { Remove-Item -LiteralPath "$staging.idsig" }
}
