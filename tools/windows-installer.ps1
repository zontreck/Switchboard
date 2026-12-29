# Makes the Windows installer, build\windows-installer\switchboard-windows-setup.exe,
# from the app that "flutter build windows" made. With -Bot, that of the Discord
# bot, build\windows-installer\switchboardbot-windows-setup.exe, from the program
# that tools/bot-build.sh made (on any computer) in outputs\bot\windows-x64.
#
# Inno Setup doesn't have to be installed: its compiler is downloaded from
# nuget.org, as a zip file, and unpacked into build\inno-setup. Later builds use
# that copy again.
#
# For another version of Inno Setup, change both values. The hash is that of the
# whole package: (Get-FileHash <file>).Hash
param([switch]$Bot)
$innoVersion = "6.7.3"
$innoSha256 = "f780898e402ff80612cc8d9fcb8c6e02932bd1cb4c900ffdaa31f9341cfb49f4"

$ErrorActionPreference = "Stop"
# The progress bar makes downloads very slow in Windows PowerShell.
$ProgressPreference = "SilentlyContinue"

$root = Split-Path -Parent $PSScriptRoot
# The folder is named after the processor of the computer that built it.
$arch = "x64"
$release = Join-Path $root "build\windows\x64\runner\Release"
$script = "installer.iss"
# The runtime too: without it the app doesn't start on a computer that lacks it.
$needed = "switchboard.exe", "msvcp140.dll", "vcruntime140.dll"
if ($Bot) {
    $release = Join-Path $root "outputs\bot\windows-x64"
    $script = "bot.iss"
    $needed = , "switchboardbot.exe"
}
elseif (-not (Test-Path -LiteralPath $release)) {
    $arch = "arm64"
    $release = Join-Path $root "build\windows\arm64\runner\Release"
}
foreach ($file in $needed) {
    if (-not (Test-Path -LiteralPath (Join-Path $release $file))) {
        throw "$file is missing. Run flutter build windows first, or for the bot tools/bot-build.sh. The .dll files come from Visual Studio's C++ tools."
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

& $iscc /Qp "/DMyAppVersion=$version" "/DReleaseDir=$release" "/DArch=$arch" (Join-Path $root "installers/windows/$script")
if ($LASTEXITCODE -ne 0) { throw "Inno Setup ended with $LASTEXITCODE." }

if ($Bot) {
    # The bot updates itself by unpacking this, so make sure that works.
    $test = Join-Path $root "build\bot-test"
    if (Test-Path -LiteralPath $test) { Remove-Item -Recurse -Force -LiteralPath $test }
    $setup = Join-Path $root "build\windows-installer\switchboardbot-windows-setup.exe"
    $run = Start-Process -FilePath $setup -Wait -PassThru -ArgumentList "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/CURRENTUSER", "/NOICONS", "/PORTABLE=1", "/DIR=`"$test`""
    if ($run.ExitCode -ne 0) { throw "Unpacking the installer ended with $($run.ExitCode)." }
    $said = & (Join-Path $test "switchboardbot.exe") --version
    if ("$said" -notlike "$($version.Split('+')[0])+*") { throw "The bot in the installer says that its version is `"$said`"." }
    if (Test-Path -LiteralPath (Join-Path $test "unins000.exe")) { throw "Unpacking also installed the bot." }
    Remove-Item -Recurse -Force -LiteralPath $test
    Write-Host "The installer has version $said"
}
