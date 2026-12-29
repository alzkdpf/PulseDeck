# Pulse Deck · 네이티브 iPad 전용

## Mac 앱과 QR 등록

[GitHub Releases의 Mac 앱 DMG](https://github.com/alzkdpf/PulseDeck/releases/tag/v0.3.0-mac.3)를 내려받고 **PulseDeck.app**을 **Applications** 폴더로 옮긴 뒤 실행합니다. 이 빌드는 Apple Silicon 및 macOS 14 이상용이며 서버와 Python 런타임을 포함합니다. 개발용 DMG는 Developer ID 공증을 거치지 않았습니다. macOS가 실행을 차단하면 파일 출처를 확인한 뒤 시스템 설정에서 해당 앱의 실행을 승인하세요.

1. Mac 앱에서 **서버 시작**을 누릅니다. 단축키 권한 안내 창과 시스템 설정이 함께 열리면 안내 창의 **osascript** 파일 카드를 시스템 설정의 **기기 제어 및 데이터 접근** 목록으로 드래그하고 스위치를 켭니다. 안내 창을 닫았다면 Mac 앱의 **Mac 제어 권한**에서 다시 열 수 있습니다. 목록에서 드롭을 받을 수 없으면 안내 창의 **경로 복사**를 누르고 설정 목록의 **+ → ⌘⇧G**에서 붙여넣습니다.
2. **등록 QR 만들기**를 누릅니다. USB는 iPad를 케이블로 연결하고, LAN을 선택한 경우에는 두 기기를 같은 사설 네트워크에 연결합니다.
3. 최신 iPad PulseDeck의 **Mac 연결 관리 → Mac 등록 QR 스캔**에서 QR을 읽으면 암호 입력 없이 등록과 연결을 시작합니다. 처음 연결할 때는 QR 발급 후 2분 이내에 연결하세요. QR에는 등록에 필요한 정보가 들어 있으므로 자신의 iPad에서만 스캔하고 공유하지 마세요. 첫 연결에 성공하면 인증서는 해당 iPad에 묶입니다. 기존 연결 파일과 이미 등록한 Mac도 계속 사용할 수 있습니다.

Mac 앱 메뉴 **PulseDeck → 업데이트 확인…**에서 즉시 확인할 수 있습니다. **설정**에서는 자동 확인과 자동 설치를 선택할 수 있습니다. 앱은 Sparkle을 사용해 서명된 업데이트 목록과 다운로드를 검증합니다. iPad 앱 업데이트는 Mac 앱과 별도로 진행합니다.

AI 모니터에서 세션을 선택하면 상세가 오른쪽 패널에 열립니다. 상세의 세션 상태와 사용량은 서버 갱신 주기에 따라 업데이트됩니다. 지원되는 CLI 로그에서 확인한 스킬과 MCP 도구 호출 이름을 표시합니다. 대화 본문과 도구 입출력은 상세 화면에 제공되지 않습니다.

## 새 Mac에 서버 설치하기

Mac 터미널에서 아래 한 줄을 실행하면 PulseDeck 서버를 설치하거나 업데이트하고, 서버를 시작한 뒤 Claude Code 한도 수집기를 연결합니다. iPad에 최신 PulseDeck 앱이 이미 설치되어 있다면 그대로 사용하세요.

```sh
(installer=$(mktemp) && trap 'rm -f "$installer"' EXIT && curl -fsSL https://raw.githubusercontent.com/alzkdpf/PulseDeck/main/install.sh -o "$installer" && sh "$installer")
```

macOS 명령줄 도구가 없으면 시스템 설치 창이 열립니다. 설치를 마치고 같은 명령을 다시 실행하세요. Homebrew가 없으면 공식 설치 프로그램을 실행합니다. 이 과정에서 관리자 암호나 설치 확인을 요청할 수 있습니다.

스크립트가 Python, OpenSSL 3, Rust를 설치하고 GitHub의 소스 압축 파일을 내려받아 서버를 빌드합니다. Git 클론과 GitHub 로그인 없이 `~/Applications/PulseDeck`에 설치합니다. 같은 명령을 다시 실행하면 그 위치에 설치된 서버를 업데이트하고 재시작합니다. 기존 iPad 등록은 유지됩니다. 설치 후에는 그 폴더의 `./Start.command`와 `./Stop.command`로 서버를 관리할 수 있습니다.

### USB로 처음 등록하기

1. 최신 PulseDeck 앱이 설치된 iPad의 잠금을 풀고 데이터 전송이 가능한 USB 케이블로 Mac에 연결합니다. iPad에 **이 컴퓨터를 신뢰**가 표시되면 승인합니다.
2. 터미널에서 아래 명령을 실행합니다. iPad 이름을 입력하고 주소에는 `usb`를 입력합니다.

   ```sh
   "$HOME/Applications/PulseDeck/Register.command"
   ```
3. Finder에서 생성된 `.pulsedeck` 파일을 **iPad → 파일 → PulseDeck**으로 드래그합니다. iPad 앱의 **Mac 연결 관리 → 연결 파일 선택**에서 파일을 가져오고 터미널에 표시된 암호를 입력합니다.
4. 앱에 **연결됨**이 표시되면 Finder 키를 눌러 해당 Mac에서 Finder가 열리는지 확인합니다. 확인 후 양쪽의 전송용 파일을 삭제합니다.

iPad 앱은 한 번 설치해 여러 Mac에서 사용할 수 있습니다. Mac마다 서버 설치와 최초 등록을 한 번씩 진행하세요. 이후에는 서버가 실행 중인 Mac에 USB를 꽂고 앱에서 해당 Mac을 선택하면 됩니다. USB 연결에는 Wi‑Fi가 필요하지 않습니다. 앱 설치가 필요하면 [iPad 설치 안내](iPad/README.md)를 따르세요.

## Wi-Fi로 처음 연결하기

1. Mac에서 Register.command를 열고 iPad 이름과 Mac의 사설 IPv4 주소를 확인합니다. 기기마다 새로 발급하세요.
2. Finder에서 선택된 .pulsedeck 파일을 AirDrop으로 해당 iPad에 보내고 파일 앱에 저장합니다. 암호는 Mac 화면에서 직접 읽어 iPad에 입력합니다. 암호는 다시 표시되지 않습니다.
3. Mac에서 Start.command를 실행합니다. iPad에서 앱을 열고 로컬 네트워크 접근을 허용한 뒤 등록 파일을 가져오고 암호를 입력합니다. 첫 연결에서 해당 인증서가 이 앱의 키체인 값에 연결됩니다.
4. Finder 키로 연결을 확인하고 양쪽의 전송용 파일을 삭제합니다. Mac에서 기기를 해지하려면 Devices.command를 열어 ID를 입력하세요. 서버를 멈추려면 Stop.command를 실행하세요.

## USB 케이블로 연결하기

1. Mac 서버와 iPad 앱을 새 버전으로 빌드합니다. 기존 서버가 실행 중이면 `Stop.command` 후 `Start.command`를 실행하세요.
2. 데이터 전송이 가능한 USB 케이블로 잠금 해제한 iPad를 Mac에 연결하고, iPad에서 Mac을 신뢰합니다.
3. 이미 이 Mac을 등록했다면 iPad에서 **Mac 연결 관리 → USB 케이블로 연결**을 켜고 해당 Mac을 선택하세요. 처음 등록할 때는 [Wi-Fi 없이 등록하기](iPad/README.md#wi-fi-없이-등록하기)를 따르세요.
4. PulseDeck을 iPad 화면에 열어 두고 **연결됨**이 표시되면 사용하세요. 케이블을 뺐다가 다시 연결하면 앱이 다시 연결을 시도합니다.

## 접속 정책

- LAN 제어는 사설 IPv4의 TCP 8744를 사용하고, USB 제어는 macOS의 usbmuxd를 사용합니다. 두 연결 모두 TLS 1.3 상호 인증을 적용합니다. 브라우저 접속과 과거 QR 키는 지원하지 않습니다. 플러그인 통신은 Mac 루프백 전용입니다.
- Mac은 인증서 체인, 등록된 인증서 지문, 만료 시각, 첫 기기 연결 값을 검사합니다. 해지하면 이미 연결된 세션도 종료합니다. 이미 시작된 Mac 작업은 계속될 수 있습니다.
- 등록 파일과 암호를 모두 가진 사람이 먼저 접속하면 그 기기에 연결됩니다. 하드웨어 증명은 사용하지 않습니다. 파일을 다른 사람에게 전달했거나 암호를 잃었거나 키체인 값이 사라졌다면 해지하고 새로 발급하세요.
- 기기 인증서 유효기간은 365일입니다. Mac의 인증서와 등록 데이터는 ~/.config/pulsedeck/tls 아래에 있습니다. 다른 Mac에는 별도로 등록하세요.
- 단축키는 macOS 손쉬운 사용과 자동화 권한이 필요할 수 있습니다. [플러그인 안내](PLUGINS.md)를 확인하세요. 기본 카운터는 Node.js 22.4 이상이 필요합니다.

`Start.command`로 서버를 시작하면 단축키에 필요한 권한을 확인합니다. 한 줄 설치 명령에도 이 확인이 포함되어 있습니다. macOS 자동화 요청이 뜨면 **허용**을 누르세요. 이미 거부한 권한이 있으면 서버가 **시스템 설정 → 개인정보 보호 및 보안**의 해당 화면을 엽니다. **자동화**에서는 System Events를 허용하세요. **기기 제어 및 데이터 접근**(macOS 버전에 따라 **손쉬운 사용**)이 열리면 **+ → ⌘⇧G**에서 `/usr/bin/osascript`를 찾아 추가하고 스위치를 켜세요. 권한 승인 중에도 서버는 연결을 받습니다.

앱 전환이 동작하지 않으면 서버가 실행되는 Mac에서 아래 명령을 실행하고 iPad에서 **앱 전환**을 누르세요.

```sh
tail -n 0 -F "$HOME/Library/Application Support/PulseDeck/runtime/server.log" | grep --line-buffered 'app-switch:'
```

AppleScript가 실패하면 종료 상태와 오류 번호가 로그에 남습니다. `frontmost=unchanged`는 AppleScript가 ⌘Tab 요청을 오류 없이 마쳤지만 활성 앱의 변화가 관측되지 않았다는 뜻입니다. `frontmost=unknown`은 활성 앱을 확인할 수 없었던 경우입니다. 로그에는 앱 이름과 PID를 기록하지 않습니다.

## 빌드와 검증

```sh
cargo build --release --locked
cp target/release/pulsedeck .
cargo test --locked
python3 tools/test-mtls.py
python3 tools/test-mtls.py --usb
```

통합 테스트는 임시 인증서를 사용합니다. 기본 테스트는 루프백 TCP에서 실행되므로 실행 전에 서버를 중지하세요. `--usb`는 usbmuxd를 모의 실행해 USB 전용 경로를 검사합니다.

## 수집 범위

- 현재 Mac의 로컬 CLI 세션 기록을 30초마다 읽습니다. 최근 5분의 이벤트로 활동을 추정합니다. 종료 이벤트가 없는 오래된 세션은 유휴로 표시합니다. 캐시 입력이 포함되어 구독 한도와 토큰 수는 비례하지 않습니다. 브라우저 사용량과 다른 Mac의 로그는 포함되지 않습니다.
- 계정 한도는 3분 간격으로 갱신합니다. Codex CLI는 로그인된 앱 서버에서 조회합니다. Claude Code는 상태 표시줄의 마지막 유효한 5시간 및 주간 데이터를 각 초기화 시각까지 표시합니다.
- Gemini는 Antigravity CLI의 agy usage --json으로 공유 한도를 확인합니다. 별도 Mac은 brew install --cask antigravity-cli 후 agy login을 실행하세요. 자동 조회 실패 시 수동 파일은 15분간 유효합니다.
- 대화 본문을 iPad로 보내지 않습니다. Claude Code의 로컬 세션과 기록, Gemini CLI 기록과 Antigravity CLI 1.6의 로컬 단계 메타데이터를 집계합니다. 웹과 다른 기기의 토큰은 포함하지 않습니다. 세션 상태가 없는 기록은 최근 5분 활동으로 추정합니다. CLI 형식이 바뀌면 일부 누락될 수 있습니다.
- Start.command는 실행 파일, 플러그인 및 수집기를 ~/Library/Application Support/PulseDeck/runtime에 복사합니다. 변경 후 Stop.command 및 Start.command로 재시작하세요. 실행 로그는 해당 폴더의 server.log입니다.

### Claude Code 5시간·주간 한도 연결하기

한 줄 설치 명령이 수집기를 자동으로 연결합니다. 소스 폴더에서 직접 서버를 실행하는 경우에는 그 폴더에서 다음 명령으로 수집기를 연결하세요.

```sh
python3 tools/quota-input.py install-claude
```

수집기는 기존 Claude Code 상태 표시줄을 유지합니다. 새 Claude Code 세션에서 질문을 보내 응답을 한 번 받은 뒤 iPad의 **AI 모니터**를 확인하세요. 서버가 한도를 갱신하기까지 최대 3분 정도 걸릴 수 있습니다. 이 설정은 Mac에서 적용되며 현재 iPad 앱에서 확인할 수 있습니다.

한도가 비어 있으면 AI 모니터의 Claude 카드에 표시된 안내를 확인하세요. **수집기 응답 대기**라면 새 Claude Code 세션에서 응답을 받으세요. 계속 대기 상태라면 Claude Code의 `/status`에서 프로젝트 또는 조직 설정이 사용자 상태 표시줄 설정을 덮어쓰는지 확인하세요. **상태 표시줄에서 한도 값을 받지 못했습니다**는 수집기는 실행됐지만 해당 응답에 한도 값이 없었다는 의미입니다. `/usage`에 5시간·주간 한도가 보여도 Claude Code가 상태 표시줄에 값을 전달해야 PulseDeck에 표시됩니다. Claude apps gateway가 지출 한도를 전달하면 AI 모니터에 **지출 한도**도 표시됩니다.

아래 명령은 Mac에서 마지막 수집 상태를 확인합니다. 계정 정보나 한도 수치는 출력하지 않습니다.

```sh
cat "$HOME/.config/pulsedeck/claude-collector.json"
```

수집기를 제거하고 기존 상태 표시줄 설정으로 복원하려면 아래 명령을 실행하세요.

```sh
python3 "$HOME/Applications/PulseDeck/tools/quota-input.py" uninstall-claude
```

Gemini 한도를 수동으로 가져오려면 PulseDeck 폴더에서 `python3 tools/quota-input.py gemini < quota.json`을 실행하세요.

### 프로세스와 세션
프로세스 탭은 현재 Mac 계정의 프로세스 목록을 열려 있는 동안 5초 간격으로 조회합니다. 이름이나 PID로 검색하고 CPU나 메모리 순으로 정렬할 수 있습니다. 잠금 표시가 없는 항목은 상세 화면에서 확인 후 종료 요청(SIGTERM)을 보낼 수 있습니다. 저장 전 내용이 사라질 수 있으며 강제 종료로 재시도하지 않습니다.
AI 모니터에서 전체 목록을 펼친 뒤 세션을 탭하세요. Claude Code 세션 등록 정보나 Codex 및 Antigravity의 열린 파일로 연결되는 단독 프로세스만 세션 종료를 지원합니다. 공유 프로세스, 종료된 기록, 연결이 불명확한 항목은 조회만 가능합니다.

세션 카드와 상세 화면은 로컬 CLI 기록에서 마지막으로 확인한 모델을 표시합니다. 기록에 모델이 없으면 **모델 미확인**으로 표시합니다. Claude 계정이 Fable 전용 주간 한도를 제공하면 Claude 카드에 **Fable 주간**이 추가됩니다. Mac 서버는 상태 표시줄을 우선 사용하고, Fable 값이 빠진 경우 Claude Code의 실험적 `get_usage` 요청을 사용합니다. 세션별 모델을 보려면 Mac 서버와 iPad 앱을 모두 업데이트하세요.

## 홈 키 편집

홈에는 **네트워크 상태**, **Mac 제어**, **내 단축키**가 표시됩니다. 왕복 지연은 iPad와 Mac 서버 사이의 응답 시간입니다. 다운로드·업로드는 선택한 Mac 네트워크 어댑터의 실시간 사용량입니다. 기존 CPU·메모리·음량 패널도 함께 표시됩니다. 어댑터 선택과 권한 진단을 사용하려면 Mac 서버와 iPad 앱을 모두 업데이트하세요.

네트워크 상태의 **자동** 메뉴에서 Mac의 어댑터(`en0`, `en1` 등)를 직접 고를 수 있습니다. 선택은 Mac별로 저장됩니다. 자동 모드는 기본 경로가 사용하는 어댑터를 우선합니다. USB로 제어할 때도 다운로드·업로드는 Mac에서 선택한 네트워크 어댑터의 사용량을 표시합니다.

상단의 **iPad 화면 켜두기**를 켜면 PulseDeck이 앞에 열려 있는 동안 자동 잠금을 방지합니다. 화면을 좌우로 밀어 탭을 바꿀 수 있습니다. 키 배치 편집 중에는 탭 전환을 잠시 끄며, 플러그인 탭에서는 상단을 밀어 플러그인 키를 누르지 않고 이동할 수 있습니다.

**Mac 제어**의 앱 전환은 화면에 창이 있는 다른 앱을 앞으로 가져옵니다. **데스크탑 보기**는 Mac의 F11 데스크탑 보기 단축키를 사용합니다. **숨긴 앱 복원**은 PulseDeck이 숨긴 앱을 다시 표시합니다. **Mac 화면 잠금**은 길게 눌러 실행합니다.

키가 동작하지 않으면 **Mac 제어 → 권한 진단**을 누르세요. 이 검사는 System Events에서 활성 앱의 창을 읽을 수 있는지 확인합니다. 개별 키가 실패하는 원인은 Mac에서 다음 명령을 실행한 상태로 해당 키를 눌러 확인할 수 있습니다.

```sh
tail -n 0 -F "$HOME/Library/Application Support/PulseDeck/runtime/server.log" |
  grep --line-buffered -E 'mac-control:|app-switch:'
```

데스크탑 보기만 실패한다면 Mac의 **시스템 설정 → 키보드 → 키보드 단축키 → Mission Control**에서 **데스크탑 보기**가 F11로 설정되어 있는지도 확인하세요.

- `mac-control: checkMacControls:`는 창 조회 권한 검사 결과입니다. 창 조회 성공과 단축키 입력 성공은 별도로 확인합니다.
- 서버는 진단 요청을 받는 즉시 `request received`를 기록합니다. iPad는 검사 중 **진단 중**을 표시하고, 연결이 없거나 응답을 받지 못하면 이유를 알려줍니다.
- `System Events accepted the shortcut`은 AppleScript가 입력 요청을 완료했다는 뜻입니다. 화면이 그대로라면 해당 줄과 누른 키 이름을 확인해 주세요.
- 앱 전환에서 **전환 대상이 활성화되지 않았습니다**가 출력되면 앱 열기 요청이 끝난 뒤에도 대상 앱이 앞에 오지 않은 경우입니다.
- 새 서버를 시작하면 로그에 `mac-control: diagnostics ready`가 기록됩니다. 이 줄이나 `request received`가 없다면 iPad에서 연결된 Mac 이름을 확인하고 아래 명령으로 해당 Mac의 서버와 최근 로그를 확인하세요. 로그는 제어 대상 Mac에 기록됩니다.

```sh
launchctl list local.pulsedeck.ipad
tail -n 30 "$HOME/Library/Application Support/PulseDeck/runtime/server.log"
```

이전 설치에서 Rust의 `default_provider()`에 대한 `warning: use of deprecated function`이 표시되어도, 뒤에 서버 실행 완료 문구가 나오면 설치가 성공한 것입니다.

1. 연결할 Mac을 선택하고 홈 우측의 **편집**을 누릅니다. 기존 키를 누르면 교체하고, **＋**를 누르면 맨 끝에 추가합니다.
2. Mac 앱을 검색해 선택하거나 웹사이트, 기본 동작, 플러그인을 선택하세요. 이름과 강조색을 설정한 뒤 **저장**합니다.
3. 편집 중 키를 드래그하면 서로 위치가 바뀝니다. **빈 키로 변경**으로 동작을 지울 수 있습니다. 마지막에 추가한 키는 비우면 줄어듭니다. **완료**를 눌러 실행 모드로 돌아갑니다.

설정은 이 iPad에 등록 Mac과 프로필별로 저장됩니다. 기존 설정은 변경 전까지 공통 기본값으로 유지됩니다. 웹사이트에는 전체 HTTPS 주소 또는 도메인을 입력하세요. 도메인만 입력하면 https://가 자동으로 붙습니다. 웹 주소는 iPad에 저장되므로 비밀 링크나 토큰을 넣지 마세요.

Mac은 시작할 때 Xcode의 swiftc로 tools/Launcher.swift를 빌드합니다. 연결 시 등록된 iPad에 표준 앱 폴더(/Applications, /System/Applications, ~/Applications) 및 하위 두 단계의 앱 이름과 아이콘, 식별자를 전달합니다. 심볼릭 링크와 백그라운드 전용 앱은 제외합니다. 설치 또는 이동 후 편집 화면에서 새로고침하세요. Mac은 실행할 때 목록을 다시 검사합니다. 웹사이트는 사용자 이름과 암호를 포함하지 않는 https:// 주소만 허용합니다.
