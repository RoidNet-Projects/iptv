set -eu
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH"
bt=$(ls -d "$ANDROID_HOME"/build-tools/[0-9]* | grep -E '/[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -1)
jar=$(ls "$ANDROID_HOME"/platforms/android-*/android.jar | sort -V | tail -1)
mkdir -p probe/{classes,res/{xml,raw},assets}
cp assets/channels.json probe/assets/
cp tv/res/raw/isrg_root_x2.pem probe/res/raw/
cp tv/res/raw/isrg_root_x1.pem probe/res/raw/
cp tv/res/xml/stream_security.xml probe/res/xml/
if [ "$MODE" = compat ]; then
  cp qa/isrg_root_x1.pem probe/res/raw/
  echo '<network-security-config><base-config cleartextTrafficPermitted="true"><trust-anchors><certificates src="system"/><certificates src="@raw/isrg_root_x1"/><certificates src="@raw/isrg_root_x2"/></trust-anchors></base-config></network-security-config>' > probe/res/xml/stream_security.xml
fi
cd probe
cat >AndroidManifest.xml <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="tv.check">
<uses-permission android:name="android.permission.INTERNET"/>
<uses-sdk android:minSdkVersion="24" android:targetSdkVersion="35"/>
<application android:networkSecurityConfig="@xml/stream_security"><activity android:name=".Probe" android:exported="true"/></application></manifest>
XML
javac -source 8 -target 8 -bootclasspath "$jar" -d classes ../qa/Probe.java
"$bt/d8" --min-api 24 --lib "$jar" classes/tv/check/*.class
"$bt/aapt2" compile --dir res -o res.zip
"$bt/aapt2" link -I "$jar" --manifest AndroidManifest.xml -A assets -o test.apk res.zip
zip -q test.apk classes.dex
"$bt/zipalign" -f 4 test.apk ready.apk
keytool -genkeypair -keystore local.jks -storepass android -keypass android -alias test -keyalg RSA -dname CN=Test -validity 1
"$bt/apksigner" sign --ks local.jks --ks-pass pass:android ready.apk
sudo chmod a+rw /dev/kvm
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH"
sdkmanager 'system-images;android-24;default;x86_64' 'emulator' 'platform-tools' >/dev/null
export ANDROID_AVD_HOME="$HOME/.android/avd"
export ANDROID_USER_HOME="$HOME/.android"
mkdir -p "$ANDROID_AVD_HOME"
echo no | avdmanager create avd --force -n tv7 -k 'system-images;android-24;default;x86_64' --path "$ANDROID_AVD_HOME/tv7.avd"
avdmanager list avd
printf 'avd.ini.encoding=UTF-8\npath=%s/tv7.avd\ntarget=android-24\n' "$ANDROID_AVD_HOME" > "$ANDROID_AVD_HOME/tv7.ini"
test -e "$ANDROID_AVD_HOME/tv7.avd/config.ini"
"$ANDROID_HOME/emulator/emulator" -list-avds
"$ANDROID_HOME/emulator/emulator" -avd tv7 -gpu swiftshader_indirect -no-window -noaudio -no-boot-anim -no-snapshot >emulator.log 2>&1 &
trap 'tail -18 emulator.log' EXIT
timeout 180 adb wait-for-device
timeout 180 bash -c 'until adb shell getprop sys.boot_completed | grep -q 1; do sleep 2; done'
adb shell input keyevent 82

adb install ready.apk
adb logcat -c
adb shell am start -n tv.check/.Probe
for i in $(seq 1 330); do
  adb logcat -d -s HlsCheck:I AndroidRuntime:E -v raw >scan.log
  if grep -qE '^(DONE|FAIL|FATAL EXCEPTION)' scan.log; then break; fi
  sleep 4
done
grep '^R ' scan.log |sort -V
grep '^DONE 445' scan.log || { tail -20 scan.log;exit 1; }
test "$(grep -c '^R ' scan.log)" = 445
