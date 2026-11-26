#!/usr/bin/env bash
# Generates the Android host project with your installed Flutter, then applies the TV manifest.
set -e
flutter create --platforms=android --org com.roidnet --project-name iptv build_tmp
rm -rf android
cp -r build_tmp/android ./android
rm -rf build_tmp
cp tv/AndroidManifest.xml android/app/src/main/AndroidManifest.xml
flutter pub get
