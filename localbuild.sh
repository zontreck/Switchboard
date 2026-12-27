#!/bin/bash

rel="$RELEASE"
failed=""

flutter clean
true
while ! flutter pub get; do sleep 1; done

flutter doctor
flutter doctor --android-licenses


rm -rf outputs
mkdir -pv outputs

dart compile exe -o outputs/dlocto cli/backupOctocon.dart
dart compile exe -o outputs/sbprojgen cli/generate_build_inf.dart
dart run cli/generate_build_inf.dart

cd switchboardd
dart pub get
dart compile exe -o ../outputs/switchboardd-linux-x64 cli/switchboardd.dart
cd ..

cd bot
dotnet build -c Release
cd Main/bin/Release/net10.0
tar -czvf ../../../../../outputs/proxybot-linux-x64.tgz .
cd ../../../../../

flutter build linux || true
flutter build web
flutter build apk || failed="$failed apk"
if [ "$rel" = "1" ]
then
	flutter build aab --release --obfuscate --split-debug-info=build/app/outputs/symbols || failed="$failed aab"
fi



cd build/web
tar -czvf ../../outputs/web.tgz .

cd ../linux/x64/release/bundle
tar -czvf ../../../../../outputs/linux.tgz .

cd ../../../../../

rm -rf build/web
flutter build web -t lib/web.dart
cd build/web
tar -czvf ../../outputs/website.tgz .
cd ../../

rm -rf build/linux
flutter build linux -t lib/web.dart
cd build/linux/x64/release/bundle
tar -czvf ../../../../../outputs/website-linux.tgz .
cd ../../../../..

if [ "$rel" = "1" ]
then
	cp build/app/outputs/bundle/release/app-release.aab outputs/switchboard.aab
fi

cp build/app/outputs/flutter-apk/app-release.apk outputs/switchboard.apk

cd installers/macos
appdmg config.json "Switchboard.dmg" || true # Expected fail on anywhere but mac
mv Switchboard.dmg ../../outputs/ || true
cd ../../

# Only now, so that everything else is still built and archived
if [ -n "$failed" ]
then
	echo "Android build failed:$failed" >&2
	exit 1
fi
