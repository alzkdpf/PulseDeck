#!/bin/zsh
set -eu
cd "${0:A:h}"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
project="$PWD/PulseDeck.xcodeproj"
if [[ ! -x "$DEVELOPER_DIR/usr/bin/xcodebuild" ]]; then
  echo 'Xcode 설치를 먼저 완료하세요.'
  exit 1
fi
if ! xcrun xcodebuild -checkFirstLaunchStatus; then
  open -a Xcode "$project"
  echo 'Xcode 초기 설정과 iOS 플랫폼 설치를 완료하세요.'
  exit 1
fi
derived="$HOME/Library/Developer/Xcode/DerivedData/PulseDeck-Local"
opts=(-project "$project" -scheme PulseDeck -configuration Debug -derivedDataPath "$derived")
if [[ "${1:-}" == --check ]]; then
  xcrun xcodebuild "${opts[@]}" -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
  exit 0
fi
device=$(xcrun xcdevice list --timeout 8 | python3 -c '
import json,sys
devices=[d for d in json.load(sys.stdin) if not d.get("simulator") and (d.get("modelCode") or d.get("modelName") or "").startswith("iPad") and d.get("available")]
if not devices:
    sys.exit("잠금 해제한 iPad를 USB로 연결하고 Mac 신뢰 및 개발자 모드를 확인하세요.")
if len(devices)>1:
    for i,d in enumerate(devices,1):
        print(i,d["name"],file=sys.stderr)
    with open("/dev/tty") as tty:
        print("설치할 iPad 번호를 입력하세요.",file=sys.stderr)
        index=tty.readline().strip()
    if not index.isdecimal() or not 1<=int(index)<=len(devices): sys.exit("선택을 취소했습니다.")
    devices=[devices[int(index)-1]]
print(devices[0]["identifier"])')
info=$(xcrun devicectl device info details --device "$device" 2>&1) || info=""
if [[ "$info" == *"Developer Mode Status: Disabled"* || "$info" == *"Developer Mode is turned off"* ]]; then
  echo 'iPad 설정 → 개인정보 보호 및 보안 → 개발자 모드를 켜고 재시동한 뒤 다시 실행하세요.'
  exit 1
fi
if ! xcrun xcodebuild "${opts[@]}" -destination "platform=iOS,id=$device" -allowProvisioningUpdates -allowProvisioningDeviceRegistration build; then
  echo 'Xcode의 Apple Account, Signing & Capabilities → Team과 빌드 오류를 확인하세요.'
  open -a Xcode "$project"
  exit 1
fi
app="$derived/Build/Products/Debug-iphoneos/PulseDeck.app"
bundle=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")
xcrun devicectl device install app --device "$device" "$app"
xcrun devicectl device process launch --device "$device" "$bundle"
