# PulseDeck iPad

iPadOS 17 이상에서 실행하는 SwiftUI 앱입니다. Mac에서 `Start.command`를 실행한 뒤 사설 Wi-Fi 또는 USB 케이블로 연결하세요.

## Mac에서 실기기 테스트

1. Xcode 첫 실행에서 라이선스와 필수 구성 요소 설치를 완료합니다. Xcode 설정의 Apple Accounts에서 개발용 계정을 추가합니다.
2. PulseDeck.xcodeproj에서 PulseDeck 타깃의 Signing & Capabilities → Team을 선택합니다. Automatically manage signing을 사용합니다.
3. 잠금 해제한 iPad를 USB로 연결하고 신뢰 요청을 확인합니다. 필요한 경우 iPad 설정 → 개인정보 보호 및 보안 → 개발자 모드에서 활성화한 후 재시동합니다.
4. Install-iPad.command를 더블클릭하면 연결된 iPad를 찾고 개발용 빌드 서명, 설치 및 실행을 진행합니다. 여러 대이면 번호를 선택합니다. 기기 등록 및 프로비저닝은 선택한 Apple 개발 팀을 사용합니다.
5. 첫 실행이 거부되면 iPad 설정 → 일반 → VPN 및 기기 관리 → 개발자 앱에서 본인의 개발용 계정을 선택하고 신뢰를 승인합니다.
6. 앱 서명과 Pulse Deck 연결 인증은 별개입니다. 최초 연결은 Mac의 Register.command로 등록 파일을 만든 뒤 Start.command를 실행하고 iPad 앱에서 파일을 가져오세요.

## 설치

- **Xcode**에서 `PulseDeck.xcodeproj`를 열고 Signing & Capabilities에서 본인 Team을 지정하세요. 연결한 iPad를 실행 대상으로 선택해 Run을 누릅니다. 식별자가 충돌하면 본인 고유 Bundle Identifier로 바꾸세요.
- **Swift Playgrounds**를 사용하는 경우 `PulseDeck.swiftpm` 패키지 전체를 iPad로 옮겨 여세요. 두 프로젝트는 같은 Swift 소스를 사용합니다.

## 첫 연결

1. Mac에서 `Register.command`를 열고 iPad 이름과 Mac의 사설 IPv4 주소를 확인합니다. iPad마다 새 파일을 발급하세요.
2. Finder에서 선택된 `.pulsedeck` 파일을 AirDrop으로 본인 iPad에 보내고 파일 앱의 ‘나의 iPad’에 저장합니다. 터미널에 표시된 암호는 별도로 확인하세요. 파일과 암호를 함께 공유하지 마세요.
3. 앱에서 **Mac 연결 관리 → 연결 파일 선택**을 누릅니다. 본인 Mac에서 보낸 파일인지 확인하고 암호를 입력한 뒤 **이 iPad에 등록하고 연결**을 누릅니다. 로컬 네트워크 접근을 허용하세요.
4. **연결됨** 표시와 Mac 이름을 확인하세요. 연결 후 Mac과 iPad의 전송용 파일 및 최근 삭제된 항목을 지워두세요. 등록 창도 닫으세요.

## Wi-Fi 없이 등록하기

1. Mac과 잠금 해제한 iPad를 USB로 연결하고 기기에서 신뢰를 확인합니다. iPad에 최신 PulseDeck 앱을 설치하고 Mac에서 최신 서버를 실행합니다.
2. Mac의 `Register.command`에서 iPad 이름을 입력하고 주소에 `usb`를 입력합니다. 기존 사설 IPv4 등록이 있다면 그 파일과 인증서를 그대로 사용하고, iPad에서 **USB 케이블로 연결**을 켤 수 있습니다.
3. Mac의 Finder에서 **iPad → 파일 → PulseDeck**으로 새 `.pulsedeck` 파일을 드래그합니다. iPad PulseDeck에서 **Mac 연결 관리 → 연결 파일 선택**을 누르고 파일 앱의 **나의 iPad → PulseDeck**에서 파일을 선택합니다.
4. Mac에 표시된 암호로 등록한 뒤 **연결됨**을 확인하고 양쪽의 전송용 파일을 삭제합니다. USB로 제어하는 동안 PulseDeck을 앞에 열어 두세요.

## 사용과 관리

- 우측 메뉴에서 Mac을 추가하거나 전환합니다. Mac 주소가 바뀌면 Mac 서버를 재시작하고 **Mac 연결 관리 → 주소 변경**에서 새 사설 IPv4를 저장합니다.
- 일상·편집·AI 프로필의 **키 편집**에서 동작을 지정합니다. 음량 다이얼은 손을 떼면 적용됩니다. 플러그인 키는 누름과 뗌을 각각 전송합니다. AI 모니터에서 사용량·한도·에이전트 상태를 확인합니다.
- 앱은 TCP 8744에서 TLS 1.3으로 양측 인증서를 확인합니다. 서버 인증서는 파일의 SHA-256 지문 및 인증서 체인과 일치해야 합니다. 첫 연결 시 Mac은 이 앱이 생성한 난수를 기기에 연결합니다. 앱은 인증서 묶음, 암호, 난수를 잠금 해제 시에만 접근할 수 있는 이 기기의 키체인에 저장합니다.
- **잊기**는 iPad에 저장한 등록 정보를 삭제합니다. Mac에서 권한을 회수하려면 **Devices.command**로 해당 기기 ID를 해지하세요. 분실·파일 유출·인증서 만료·기기 교체 시에도 기존 등록을 해지하세요. 다시 연결하려면 새 파일을 발급합니다.

## 검증 범위

Swift 구문, macOS SDK의 연결 코드 타입 검사, 권한 및 프로젝트 파일 검사를 통과했습니다. macOS에서 임시 인증서로 상호 TLS 연결, 기기 난수 전송, 상태 수신과 잘못된 암호·서버 지문 거부를 확인했습니다. Xcode 27.3에서 실기기용 서명 전 빌드와 시뮬레이터용 빌드가 성공했습니다. iPad Air 13형(M2)에서 개발용 서명과 설치를 확인했습니다. USB로 등록한 iPad Air M2에서 키체인 재연결과 mTLS 상태 수신, 테스트 빌드의 카운터 명령 및 화면 갱신을 검증했습니다. 파일 선택을 통한 수동 등록, 시뮬레이터 실행과 Swift Playgrounds 실행은 미확인입니다.
