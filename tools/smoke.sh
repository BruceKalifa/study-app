#!/usr/bin/env bash
# Runs inside the emulator (android-emulator-runner): install release APK, launch, capture logs.
set -x
APK=build/app/outputs/flutter-apk/app-release.apk
PKG=com.une.pulinote.study_app
mkdir -p ci-smoke
adb logcat -c
adb install -r "$APK" 2>&1 | tee ci-smoke/install.txt
adb shell am start -W -n "$PKG/.MainActivity" 2>&1 | tee ci-smoke/start.txt
sleep 25
{ echo "pid: $(adb shell pidof $PKG)"; adb shell dumpsys activity activities | grep -i -m5 "mResumedActivity\|topResumedActivity"; } > ci-smoke/state.txt 2>&1
adb exec-out screencap -p > ci-smoke/screen1.png
adb logcat -b crash -d > ci-smoke/crash.txt 2>&1
adb logcat -d > ci-smoke/logcat.txt 2>&1
adb logcat -d -s AndroidRuntime:E flutter:V DEBUG:F libc:F > ci-smoke/filtered.txt 2>&1

# 열쇠 교체 시험: 옛 열쇠 앱 위에 새 열쇠 앱이, 그 위에 새 열쇠만 쓴 앱(플레이 스토어)이 깔리고, 옛 열쇠 앱은 막혀야 한다.
# 진짜 열쇠 대신 한 번 쓰고 버릴 열쇠로 해 본다. 아래 값은 tools/keys/lineage.bin 과 같아야 한다.
# set-permission 이 false 면 앱이 스스로 정한 권한 때문에 옛 앱 위에 깔리지 않는다(DUPLICATE_PERMISSION, 빌드 144).
set +x
SIGNER=$(ls "$ANDROID_HOME"/build-tools/*/apksigner | sort -V | tail -1)
T=$(mktemp -d)
openssl req -new -x509 -newkey rsa:2048 -nodes -keyout "$T/k.pem" -out "$T/c.pem" -days 9999 -subj /CN=Test 2>/dev/null
openssl pkcs8 -topk8 -nocrypt -in "$T/k.pem" -outform DER -out "$T/k.pk8"
OLD=(--ks tools/keys/debug.keystore --ks-pass pass:android)
NEW=(--key "$T/k.pk8" --cert "$T/c.pem")
"$SIGNER" rotate --out "$T/lineage" --old-signer "${OLD[@]}" --set-installed-data true --set-shared-uid false \
  --set-permission true --set-rollback false --set-auth false --new-signer "${NEW[@]}"
"$SIGNER" sign --out "$T/rotated.apk" --lineage "$T/lineage" --rotation-min-sdk-version 28 --v4-signing-enabled false "${OLD[@]}" --next-signer "${NEW[@]}" "$APK"
"$SIGNER" sign --out "$T/new.apk" --v4-signing-enabled false "${NEW[@]}" "$APK"
put() { adb install -r "$1" 2>&1 | grep -oE "Success|Failure.*" | head -1; } # 실패하면 마지막 줄이 비어 있어서 결과 줄만 고른다
{
  echo "old -> rotated: $(put "$T/rotated.apk")"
  echo "rotated -> new only: $(put "$T/new.apk")"
  echo "new -> old: $(put "$APK")"
} | tee ci-smoke/rotate.txt
[ "$(grep -c ': Success' ci-smoke/rotate.txt)" = 2 ] && grep -q '^new -> old: .*UPDATE_INCOMPATIBLE' ci-smoke/rotate.txt || { echo "::error::서명 열쇠 교체 시험 실패"; exit 1; }
exit 0
