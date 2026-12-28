#!/bin/bash
#
# Builds everything into outputs, or only the parts that are named:
#   ./localbuild.sh [tools] [linux] [web] [android]
# RELEASE=1 also builds the Android bundle for Google Play.

rel="$RELEASE"
failed=""
parts=" ${*:-tools linux web android} "

wanted() { [[ "$parts" == *" $1 "* ]]; }

for part in $parts
do
	case "$part" in
		tools|linux|web|android) ;;
		*) echo "Unknown part: $part" >&2; exit 2 ;;
	esac
done

flutter clean
while ! flutter pub get; do sleep 1; done

flutter doctor
if wanted android
then
	flutter doctor --android-licenses
fi


rm -rf outputs
mkdir -pv outputs

dart run cli/generate_build_inf.dart

if wanted tools
then
	dart compile exe -o outputs/dlocto cli/backupOctocon.dart
	dart compile exe -o outputs/sbprojgen cli/generate_build_inf.dart

	cd switchboardd
	dart pub get
	dart compile exe -o ../outputs/switchboardd-linux-x64 cli/switchboardd.dart
	cd ..

	cd bot
	dotnet build -c Release
	cd Main/bin/Release/net10.0
	tar -czvf ../../../../../outputs/proxybot-linux-x64.tgz .
	cd ../../../../../
fi

if wanted linux
then
	flutter build linux || true
	tar -czvf outputs/linux.tgz -C build/linux/x64/release/bundle .

	rm -rf build/linux
	flutter build linux -t lib/web.dart
	tar -czvf outputs/website-linux.tgz -C build/linux/x64/release/bundle .
fi

if wanted web
then
	flutter build web --no-wasm-dry-run
	tar -czvf outputs/web.tgz -C build/web .

	rm -rf build/web
	flutter build web --no-wasm-dry-run -t lib/web.dart
	tar -czvf outputs/website.tgz -C build/web .
fi

if wanted android
then
	flutter build apk || failed="$failed apk"
	cp build/app/outputs/flutter-apk/app-release.apk outputs/switchboard.apk

	if [ "$rel" = "1" ]
	then
		flutter build aab --release --obfuscate --split-debug-info=build/app/outputs/symbols || failed="$failed aab"
		cp build/app/outputs/bundle/release/app-release.aab outputs/switchboard.aab
	fi
fi

if [ "$(uname)" = "Darwin" ]
then
	cd installers/macos
	appdmg config.json "Switchboard.dmg" || true
	mv Switchboard.dmg ../../outputs/ || true
	cd ../../
fi

# Only now, so that everything else is still built and archived
if [ -n "$failed" ]
then
	echo "Android build failed:$failed" >&2
	exit 1
fi
