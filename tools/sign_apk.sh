#!/usr/bin/env bash
# 배포할 APK 에 비공개 열쇠로 서명한다.  bash tools/sign_apk.sh 넣을.apk 나올.apk
#   SOLVIT_SIGNING_KEY  비공개 열쇠(PKCS#8 DER)의 base64. 저장소에 넣지 않는다 (GitHub Actions 비밀값).
#   APKSIGNER           apksigner 실행 파일. 없으면 ANDROID_HOME 에서 찾는다.
#
# 빌드 142 까지는 저장소에 있는 시험용 열쇠(tools/keys/debug.keystore)로 서명했다. tools/keys/lineage.bin 은
# "옛 열쇠 → 새 열쇠" 증명서라서, 안드로이드 9 이상은 옛 앱을 지우지 않고 새 열쇠로 넘어간다.
# 안드로이드 8 이하는 이 기능이 없어 옛 서명을 그대로 본다. 두 파일을 지우거나 바꾸면 업데이트가 안 깔린다.
set -euo pipefail
IN=$1 OUT=$2
KEYS="$(cd "$(dirname "$0")" && pwd)/keys"
SIGNER=${APKSIGNER:-$(ls "$ANDROID_HOME"/build-tools/*/apksigner | sort -V | tail -1)}
[ -n "${SOLVIT_SIGNING_KEY:-}" ] || { echo "ERROR: SOLVIT_SIGNING_KEY is not set"; exit 1; }
# 옛 열쇠의 permission 이 꺼져 있으면 옛 앱 위에 깔리지 않는다 (빌드 144 가 그랬다)
CAPS=$("$SIGNER" lineage --in "$KEYS/lineage.bin" --print-certs -v | grep -i 'permission capability' | head -1)
[[ $CAPS == *true* ]] || { echo "ERROR: lineage.bin: old key has no permission capability"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
(umask 077 && printf %s "$SOLVIT_SIGNING_KEY" | base64 -d > "$T/release.pk8")

"$SIGNER" sign --out "$OUT" --lineage "$KEYS/lineage.bin" --rotation-min-sdk-version 28 --v4-signing-enabled false \
  --ks "$KEYS/debug.keystore" --ks-pass pass:android \
  --next-signer --key "$T/release.pk8" --cert "$KEYS/release.cert.pem" "$IN"

# 안드로이드 버전마다 보게 될 서명을 확인한다
signer() { "$SIGNER" verify --print-certs "$@" "$OUT" | grep -oiE 'certificate SHA-256 digest: [0-9a-f]{64}' | awk '{print $NF}' | sort -u; }
OLD=cc5d7cdde334e33f120b36c46d59c22ca90b15e56f6794b39fded0ff4efd1389
NEW=dad8a9f0371d810bf9224bfda30616bf177b1f83842705b0144aad16c53e94c2
A=$(signer --min-sdk-version 28) B=$(signer --min-sdk-version 24 --max-sdk-version 27)
echo "Android 9+: $A"
echo "Android 7-8: $B"
[ "$A" = "$NEW" ] && [ "$B" = "$OLD" ] || { echo "ERROR: wrong signer"; exit 1; }
