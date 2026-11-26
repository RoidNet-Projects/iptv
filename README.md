# RoidNet TV (Android TV, Flutter) - first version, UNTESTED

Written without a Flutter/Android SDK, so it has not been compiled or run. Expect small fixes on first build.

## What it does
- One flat, numbered list of Arabic channels. IPTV and YouTube-live sources look the same; a channel with several sources tries them in order and moves on when one fails.
- Remote: Up/Down (or CH+/CH-) = next/previous channel, digits = jump to channel, OK/Left/Right = channel list (Up/Down + OK, Back closes).
- Channel list is loaded from a URL you host (edit it online, no rebuild). Order: remote URL, last good copy on the device, built-in assets/channels.json.

## Build the APK
Needs Flutter (stable) and the Android SDK.

    bash scripts/setup.sh
    flutter build apk --release
    # result: build/app/outputs/flutter-apk/app-release.apk

Install on the TV: `adb connect TV_IP:5555` then `adb install -r build/app/outputs/flutter-apk/app-release.apk`.
Signing: no keys in this repo. Sign the release the way you normally do. A GitHub Actions workflow is in .github/workflows/build-apk.yml (signing step is commented, uses secrets you create).

## Edit channels online
1. Put assets/channels.json in a public GitHub repo (or any host that allows CORS-free direct download).
2. Open it, press Raw, copy the URL (raw.githubusercontent.com/...).
3. Put it in lib/config.dart as kListUrl, rebuild once. After that, edit channels.json on GitHub; the app reads it at each start (GitHub caches a few minutes).

Entry format:

    { "name": "Channel", "logo": "", "group": "News",
      "sources": [
        { "type": "hls", "url": "https://.../index.m3u8", "ref": "" },
        { "type": "yt",  "id": "UCxxxxxxxxxxxxxxxxxxxxxx" } ] }

## Known risks
- YouTube uses a WebView embed; D-pad keys inside it are ignored on purpose so zapping keeps working, but some channels refuse embedding.
- The built-in list comes from the public iptv-org Arabic playlist; many such streams are unlicensed rebroadcasts. Your call to use them.
- Playback not tested on a real TV.

## App id
Application id is com.roidnet.iptv (ASCII form of the name you gave; Android package ids cannot contain the dotted capital I). Change it in scripts/setup.sh (--org and --project-name) if needed. If you install it next to an app with the same id, Android will treat it as the same app.
