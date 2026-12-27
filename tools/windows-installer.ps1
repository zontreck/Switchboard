# Makes the Windows installer, build\windows-installer\switchboard-windows-setup.exe,
# from the app that "flutter build windows" made.
#
# Inno Setup doesn't have to be installed: its compiler is downloaded from
# nuget.org, as a zip file, and unpacked into build\inno-setup. Later builds use
# that copy again.
#
# For another version of Inno Setup, change both values. The hash is that of the
# whole package: (Get-FileHash <file>).Hash
$innoVersion = "6.7.3"
$innoSha256 = "f780898e402ff80612cc8d9fcb8c6e02932bd1cb4c900ffdaa31f9341cfb49f4"

$ErrorActionPreference = "Stop"
# The progress bar makes downloads very slow in Windows PowerShell.
$ProgressPreference = "SilentlyContinue"

$root = Split-Path -Parent $PSScriptRoot
# The folder is named after the processor of the computer that built it.
$arch = "x64"
$release = Join-Path $root "build\windows\x64\runner\Release"
if (-not (Test-Path -LiteralPath $release)) {
    $arch = "arm64"
    $release = Join-Path $root "build\windows\arm64\runner\Release"
}
# The runtime too: without it the app doesn't start on a computer that lacks it.
foreach ($file in "switchboard.exe", "msvcp140.dll", "vcruntime140.dll") {
    if (-not (Test-Path -LiteralPath (Join-Path $release $file))) {
        throw "$file is missing. Run flutter build windows first. The .dll files come from Visual Studio's C++ tools."
    }
}
$version = (Select-String -Path (Join-Path $root "pubspec.yaml") -Pattern '^version: *([0-9.]+(\+[0-9]+)?)').Matches[0].Groups[1].Value

$folder = Join-Path $root "build/inno-setup"
$inno = Join-Path $folder $innoVersion
$iscc = Join-Path $inno "tools/ISCC.exe"

if (-not (Test-Path -LiteralPath $iscc)) {
    Write-Host "Downloading Inno Setup $innoVersion"
    New-Item -ItemType Directory -Force -Path $folder | Out-Null
    $zip = Join-Path $folder "download.zip"
    $unpacked = Join-Path $folder "unpacking"

    # Older Windows versions don't offer TLS 1.2 by themselves.
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $url = "https://api.nuget.org/v3-flatcontainer/tools.innosetup/$innoVersion/tools.innosetup.$innoVersion.nupkg"
    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $zip

    $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash
    if ($hash -ne $innoSha256) {
        Remove-Item -LiteralPath $zip
        throw "The Inno Setup download has the hash $hash instead of $innoSha256."
    }

    # Moved into place once complete, so an interrupted build leaves no half copy.
    foreach ($old in $unpacked, $inno) {
        if (Test-Path -LiteralPath $old) { Remove-Item -Recurse -Force -LiteralPath $old }
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($zip, $unpacked)
    Move-Item -LiteralPath $unpacked -Destination $inno
    Remove-Item -LiteralPath $zip
}

& $iscc /Qp "/DMyAppVersion=$version" "/DReleaseDir=$release" "/DArch=$arch" (Join-Path $root "installers/windows/installer.iss")
if ($LASTEXITCODE -ne 0) { throw "Inno Setup ended with $LASTEXITCODE." }
