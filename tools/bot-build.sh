#!/usr/bin/env bash
# Builds the Discord bot as one program that needs nothing else, for every
# system, in outputs/bot/<platform>. Any computer with the .NET SDK can build all
# of them.
#
#   tools/bot-build.sh [platform...]
#
# For Linux that is everything: outputs/bot/switchboardbot-linux.tar.gz. The
# installers come from tools/bot-macos.sh, on a Mac, and from
# tools/windows-installer.ps1 -Bot, on Windows.
set -euo pipefail
cd "$(dirname "$0")/.."

[ $# -gt 0 ] || set -- linux-x64 windows-x64 macos-arm64 macos-x64
for platform in "$@"; do
  out="outputs/bot/$platform"
  rid="${platform/windows/win}"
  rid="${rid/macos/osx}"
  rm -rf "$out"
  # Invariant: without that it needs libicu, which not every Linux has.
  dotnet publish bot/Main/switchboard.csproj -c Release -r "$rid" --self-contained -o "$out" \
    -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:InvariantGlobalization=true -p:DebugType=embedded
  suffix=""
  case "$platform" in windows-*) suffix=.exe ;; esac
  mv "$out/switchboard$suffix" "$out/switchboardbot$suffix"
  if [ "$(ls "$out" | wc -l | tr -d ' ')" != 1 ]; then
    echo "ERROR: $out has more than the program, which the installers would leave out:" >&2
    ls "$out" >&2
    exit 1
  fi
  if [ "$platform" = linux-x64 ]; then
    tar -czf outputs/bot/switchboardbot-linux.tar.gz -C "$out" switchboardbot
  fi
done
