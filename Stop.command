#!/bin/zsh
set -eu
cd "${0:A:h}"
if launchctl list local.pulsedeck.ipad >/dev/null 2>&1; then
  launchctl remove local.pulsedeck.ipad
fi
echo 'Pulse Deck 서버 중지 완료'
