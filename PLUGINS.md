# Pulse Deck 플러그인

기본 예제 **Pulse Counter**를 누르면 숫자가 1씩 증가합니다. 이 예제는 Mac에서 별도 Node.js 프로세스로 실행하며, 카운트는 재시작해도 유지됩니다. 예제에는 Node.js 22.4 이상이 필요합니다. 호스트는 `/opt/homebrew/bin/node`, `/usr/local/bin/node` 순서로 찾습니다.

## Mac에서 활성화하기

플러그인은 현재 Mac 사용자 권한으로 실행됩니다. 코드와 출처를 직접 신뢰하는 번들만 활성화하세요. 활성화한 번들을 교체하면 다음 시작 시 새 코드가 실행됩니다.

1. Stop.command로 종료합니다.
2. 압축을 푼 번들을 실행 파일 옆 `Plugins/<UUID>.sdPlugin/`에 넣습니다. 폴더 바로 아래에 manifest.json과 번들에 포함된 실행 코드가 있어야 합니다. 네이티브 실행 파일에는 실행 권한이 필요합니다.
3. `Plugins/enabled.json`에 사용할 UUID를 배열로 적습니다. 여러 개를 함께 쓸 수 있습니다.

```json
["local.pulsedeck.counter", "com.example.keys"]
```

4. Start.command로 다시 시작합니다. 연결이 안 되면 server.log와 Node.js 버전을 확인합니다. 모든 플러그인을 끄려면 배열을 `[]`로 바꾸고 재시작합니다.

설정은 Mac의 `Plugins/.<UUID>.json`에 평문으로 저장됩니다. 카운터를 초기화하려면 종료 후 `Plugins/.local.pulsedeck.counter.json`을 삭제하세요. iPad에는 활성화된 키의 제목, 이미지, 상태 및 식별 정보가 표시됩니다. iPad에서 임의의 파일을 실행하거나 플러그인을 설치할 수 없습니다.

## 지원 범위

- [Elgato WebSocket 프로토콜](https://docs.elgato.com/streamdeck/sdk/references/websocket/plugin/) 일부를 구현했습니다. 실제 Stream Deck 앱이나 기기가 필요하지 않습니다. 플러그인마다 Mac 내부 전용 포트와 매번 새 등록 토큰을 사용합니다. 브라우저 Origin 헤더가 있는 연결은 거부합니다.
- macOS CodePathMac 또는 CodePath를 사용합니다. 루트와 번들 폴더의 심볼릭 링크, 번들 밖으로 나가는 실행 경로는 허용하지 않습니다. 등록 제한 시간은 20초이며 연결이 끊어지면 해당 프로세스를 종료합니다.
- 최대 16개 플러그인, 각 번들당 표시 가능한 Keypad 액션 15개를 가상 5×3 장치에 하나씩 할당합니다. 액션 UUID는 플러그인 UUID와 마침표로 시작해야 합니다. 액션당 최대 8개 상태를 지원합니다.
- registerPlugin, willAppear, keyDown, keyUp, setTitle, setImage, setState, getSettings/setSettings, getGlobalSettings/setGlobalSettings를 처리합니다. 이미지는 번들 내 PNG, JPEG, GIF, WebP, SVG 파일 또는 해당 형식의 base64 데이터 URL을 사용하세요. 파일은 145,000바이트, 데이터 URL은 200,000자까지 지원합니다.
- 속성 편집창, HTML 기반 플러그인, 다이얼, 프로필 전환, 마켓 설치, 자동 상태 전환과 외부 URL 실행은 지원하지 않습니다. 별도 인증이나 전용 기기 기능에 의존하는 플러그인은 동작하지 않을 수 있습니다. 등록 정보의 앱과 OS 버전은 호환성용 가상 값입니다.
