#!/usr/bin/env bash
# `flutter create --platforms ios` 가 만든 ios/ 폴더에 솔빗 설정을 입힌다 (안드로이드의 patch_android.sh 와 같은 역할).
# 맥에서만 돌린다 (Xcode 의 plutil 을 쓴다). 여러 번 돌려도 된다.
#
#   flutter create . --project-name study_app --org com.une.pulinote --platforms ios --no-pub
#   bash tools/patch_ios.sh && flutter pub get
#   flutter build ios --release --no-codesign
#
# ALLOW_CAPTURE=1  녹화·앱 전환 화면 가리기를 끈다 (화면을 찍어 확인하는 시험용)
# SIMULATOR=1      가상 기기용. Google ML Kit 은 애플 칩 맥의 가상 기기용 파일이 없어 이 빌드에서만 뺀다.
#                  숫자·분수·√·π·i 는 앱에 든 모델이 읽으므로 답칸 필기는 그대로 된다.
set -euo pipefail
cd "$(dirname "$0")/.."
R=ios/Runner
P=$R/Info.plist
PROJ=ios/Runner.xcodeproj/project.pbxproj
MIN=15.5 # google_mlkit_* 이 요구하는 가장 낮은 iOS
[ -f "$P" ] && [ -f "$PROJ" ] || { echo "ERROR: run flutter create --platforms ios first"; exit 1; }

# ── 코드: 공유·교재 파일·애플펜슬·화면 가리기 ──
cp tools/ios/AppDelegate.swift tools/ios/SceneDelegate.swift "$R/"
if [ "${ALLOW_CAPTURE:-}" = 1 ]; then
  perl -pi -e 's/^let kBlockCapture = true$/let kBlockCapture = false/' "$R/AppDelegate.swift"
else
  grep -q '^let kBlockCapture = true$' "$R/AppDelegate.swift" || { echo "ERROR: screen capture is not blocked"; exit 1; }
fi
perl -pi -e 's/customClass="FlutterViewController" sceneMemberID/customClass="SolvitViewController" customModule="Runner" customModuleProvider="target" sceneMemberID/' "$R/Base.lproj/Main.storyboard"
grep -q 'customClass="SolvitViewController"' "$R/Base.lproj/Main.storyboard" || { echo "ERROR: SolvitViewController is not in Main.storyboard"; exit 1; }

# ── Info.plist ──
set_() { plutil -replace "$1" "$2" "$3" "$P"; }
set_ CFBundleDisplayName -string 솔빗
set_ CFBundleDevelopmentRegion -string ko
set_ CFBundleLocalizations -json '["ko"]'
# 초대 링크 solvit://invite/<코드>. Flutter 가 이 주소를 화면 이름으로 착각하지 않게 자체 딥링크는 끈다.
set_ CFBundleURLTypes -json '[{"CFBundleURLName":"com.une.pulinote.invite","CFBundleURLSchemes":["solvit"]}]'
set_ FlutterDeepLinkingEnabled -bool NO
# 교재 파일(.pulinote): 다른 앱에서 "솔빗으로 열기"
set_ UTExportedTypeDeclarations -json '[{"UTTypeIdentifier":"com.une.pulinote.book","UTTypeDescription":"솔빗 교재","UTTypeConformsTo":["public.data"],"UTTypeTagSpecification":{"public.filename-extension":["pulinote"]}}]'
set_ CFBundleDocumentTypes -json '[{"CFBundleTypeName":"솔빗 교재","CFBundleTypeRole":"Viewer","LSHandlerRank":"Owner","LSItemContentTypes":["com.une.pulinote.book"]}]'
# 교재 보호: 앱 자료가 파일 앱이나 컴퓨터 연결에 나오지 않게
set_ UIFileSharingEnabled -bool NO
set_ LSSupportsOpeningDocumentsInPlace -bool NO
# 모든 방향. UIRequiresFullScreen 을 넣지 않아야 화면 나누기(Split View)가 된다.
set_ 'UISupportedInterfaceOrientations~ipad' -json '["UIInterfaceOrientationPortrait","UIInterfaceOrientationPortraitUpsideDown","UIInterfaceOrientationLandscapeLeft","UIInterfaceOrientationLandscapeRight"]'
# 앱은 밝은 화면 한 가지다
set_ UIUserInterfaceStyle -string Light
plutil -lint "$P" >/dev/null

# ── 최소 iOS, 기본 언어 ──
perl -pi -e "s/IPHONEOS_DEPLOYMENT_TARGET = [0-9.]+;/IPHONEOS_DEPLOYMENT_TARGET = $MIN;/; s/developmentRegion = en;/developmentRegion = ko;/; s/^(\\s*)en,\$/\$1ko,/" "$PROJ"
FLUTTER_BIN=$(command -v flutter)
cp "$(dirname "$FLUTTER_BIN")/../packages/flutter_tools/templates/cocoapods/Podfile-ios" ios/Podfile
perl -pi -e "s/^# platform :ios, .*/platform :ios, '$MIN'/" ios/Podfile
grep -q "^platform :ios, '$MIN'" ios/Podfile || { echo "ERROR: could not set the iOS version in the Podfile"; exit 1; }

# ── 아이콘, 시작 화면 (tools/make_icon.py 가 만들어 둔 것) ──
A=$R/Assets.xcassets
rm -rf "$A/AppIcon.appiconset"
mkdir -p "$A/AppIcon.appiconset"
cp assets/icon/ios/AppIcon.png "$A/AppIcon.appiconset/"
cat > "$A/AppIcon.appiconset/Contents.json" <<'JSON'
{
  "images" : [ { "filename" : "AppIcon.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" } ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON
cp assets/icon/ios/LaunchImage*.png "$A/LaunchImage.imageset/"

# ── 가상 기기: ML Kit 의 iOS 부분만 뺀 같은 꾸러미로 바꿔 끼운다 (만든 파일은 저장소에 넣지 않는다) ──
rm -f pubspec_overrides.yaml
if [ "${SIMULATOR:-}" = 1 ]; then
  flutter pub get >/dev/null
  {
    echo 'dependency_overrides:'
    echo '  flutter_math_fork:'
    echo '    path: third_party/flutter_math_fork'
  } > pubspec_overrides.yaml
  mkdir -p ios/.simulator
  for pkg in google_mlkit_digital_ink_recognition google_mlkit_commons; do
    src=$(python3 -c "
import json,sys,urllib.parse
for p in json.load(open('.dart_tool/package_config.json'))['packages']:
    if p['name'] == sys.argv[1]: print(urllib.parse.unquote(urllib.parse.urlparse(p['rootUri']).path))" $pkg)
    [ -d "$src/ios" ] || { echo "ERROR: $pkg not found"; exit 1; }
    rm -rf "ios/.simulator/$pkg"
    cp -R "$src" "ios/.simulator/$pkg"
    rm -rf "ios/.simulator/$pkg/ios" "ios/.simulator/$pkg/example"
    perl -0pi -e 's/\n      ios:\n        pluginClass: \w+//' "ios/.simulator/$pkg/pubspec.yaml"
    ! grep -q '^      ios:' "ios/.simulator/$pkg/pubspec.yaml" || { echo "ERROR: could not drop iOS from $pkg"; exit 1; }
    printf '  %s:\n    path: ios/.simulator/%s\n' "$pkg" "$pkg" >> pubspec_overrides.yaml
  done
fi
echo "ios/ patched (capture blocked: $([ "${ALLOW_CAPTURE:-}" = 1 ] && echo no || echo yes), simulator: ${SIMULATOR:-0})"
