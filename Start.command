#!/bin/zsh
set -eu
cd "${0:A:h}"
umask 077
label=local.pulsedeck.ipad
dest="$HOME/Library/Application Support/PulseDeck/runtime"
python_executable="${PULSE_PYTHON:-python3}"
"$python_executable" tools/devices.py init
if ! launchctl list "$label" >/dev/null 2>&1; then
  mkdir -p "$dest/tools/bin" "$dest/Plugins"
  if [[ -x tools/Launcher ]]; then
    cp tools/Launcher "$dest/tools/Launcher.new"
  else
    /usr/bin/xcrun swiftc tools/Launcher.swift -o "$dest/tools/Launcher.new"
  fi
  mv "$dest/tools/Launcher.new" "$dest/tools/Launcher"
  cp pulsedeck "$dest/pulsedeck.new"
  mv "$dest/pulsedeck.new" "$dest/pulsedeck"
  cp tools/live.py tools/processes.py "$dest/tools/"
  if [[ -x tools/bin/agy ]]; then
    cp -c tools/bin/agy "$dest/tools/bin/agy.new" || cp tools/bin/agy "$dest/tools/bin/agy.new"
    mv "$dest/tools/bin/agy.new" "$dest/tools/bin/agy"
  fi
  for plugin in Plugins/*(N); do
    cp -R "$plugin" "$dest/Plugins/"
  done
  rm -f "$dest/permission-status.json" "$dest/permission-status.new"
  : > "$dest/server.log"
  if [[ -n "${PULSE_PYTHON:-}" ]]; then
    launchctl submit -l "$label" -e "$dest/server.log" -- /usr/bin/env "PULSE_PYTHON=$PULSE_PYTHON" "$dest/pulsedeck" --check-shortcut-permissions
  else
    launchctl submit -l "$label" -e "$dest/server.log" -- "$dest/pulsedeck" --check-shortcut-permissions
  fi
fi
for attempt in {1..40}; do
  pid=$(launchctl list "$label" | awk '/"PID" =/ {gsub(";", "", $3); print $3}')
  if [[ -n "$pid" ]] && {
    /usr/bin/grep -Fxq 'PulseDeck ready' "$dest/server.log" ||
      /usr/sbin/lsof -nP -a -p "$pid" -iTCP:8744 -sTCP:LISTEN >/dev/null
  }; then
    echo 'Pulse Deck · mTLS 전용 서버가 실행 중입니다. 등록은 Register.command, 해지는 Devices.command에서 진행하세요.'
    exit 0
  fi
  sleep 0.25
done
echo '서버 시작 실패. server.log를 확인하세요.'
launchctl remove "$label" || true
exit 1
