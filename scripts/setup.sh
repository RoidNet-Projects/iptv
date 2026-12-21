#!/usr/bin/env bash
# Generates the Android host project with your installed Flutter, applies the TV manifest,
# and configures release signing via android/key.properties if present.
set -e
flutter create --platforms=android --org com.roidnet --project-name iptv build_tmp
rm -rf android
cp -r build_tmp/android ./android
rm -rf build_tmp
cp tv/AndroidManifest.xml android/app/src/main/AndroidManifest.xml
cp tv/MainActivity.kt android/app/src/main/kotlin/com/roidnet/iptv/MainActivity.kt
cp -r tv/res/* android/app/src/main/res/

python3 - <<'PY'
from pathlib import Path

gradle_kts = Path("android/app/build.gradle.kts")
if gradle_kts.exists():
    text = gradle_kts.read_text(encoding="utf-8")

    imports = (
        "import java.util.Properties\n"
        "import java.io.FileInputStream\n\n"
    )
    if "java.util.Properties" not in text:
        text = imports + text

    signing_block = """    val keystorePropertiesFile = rootProject.file("key.properties")
    val keystoreProperties = Properties()
    if (keystorePropertiesFile.exists()) {
        keystoreProperties.load(FileInputStream(keystorePropertiesFile))
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = keystoreProperties.getProperty("storeFile")?.let { file(it) }
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {"""

    if 'create("release")' not in text:
        text = text.replace("    buildTypes {", signing_block, 1)

    text = text.replace(
        'signingConfig = signingConfigs.getByName("debug")',
        'signingConfig = if (keystorePropertiesFile.exists()) signingConfigs.getByName("release") else signingConfigs.getByName("debug")',
    )
    text = text.replace(
        "minSdk = flutter.minSdkVersion",
        "minSdk = maxOf(flutter.minSdkVersion, 21)",
    )
    if "isMinifyEnabled" not in text:
        text = text.replace(
            '            signingConfig = if (keystorePropertiesFile.exists()) signingConfigs.getByName("release") else signingConfigs.getByName("debug")',
            '            signingConfig = if (keystorePropertiesFile.exists()) signingConfigs.getByName("release") else signingConfigs.getByName("debug")\n            isMinifyEnabled = true\n            isShrinkResources = true',
        )
    gradle_kts.write_text(text, encoding="utf-8")

gradle_props = Path("android/gradle.properties")
if gradle_props.exists():
    props = gradle_props.read_text(encoding="utf-8")
    for flag in [
        "android.enableR8.fullMode=true",
        "android.enablePreciseShrinking=true",
        "android.nonTransitiveRClass=true",
    ]:
        if flag not in props:
            props += f"\n{flag}"
    gradle_props.write_text(props.strip() + "\n", encoding="utf-8")
PY

flutter pub get
