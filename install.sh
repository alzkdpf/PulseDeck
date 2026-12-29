#!/bin/sh
set -eu

install_dir="$HOME/Applications/PulseDeck"

if [ "$(uname -s)" != Darwin ]; then
  printf '%s\n' 'PulseDeck 서버는 macOS에서 실행됩니다.' >&2
  exit 1
fi

if [ -e "$install_dir" ] || [ -L "$install_dir" ]; then
  if [ -L "$install_dir" ] || [ -e "$install_dir/.git" ] ||
      [ ! -x "$install_dir/Start.command" ] || [ ! -x "$install_dir/pulsedeck" ]; then
    printf '이 설치 프로그램에서 업데이트할 수 없는 폴더입니다: %s\n' "$install_dir" >&2
    exit 1
  fi
fi

if ! /usr/bin/xcrun --sdk macosx swiftc --version >/dev/null 2>&1; then
  /usr/bin/xcode-select --install || :
  printf '%s\n' 'macOS 명령줄 도구 설치 창에서 설치를 마친 뒤 이 명령을 다시 실행하세요.' >&2
  exit 1
fi

mkdir -p "$HOME/Applications"
staging_dir=$(mktemp -d "$HOME/Applications/.pulsedeck.XXXXXXXX")
backup_dir="$staging_dir/previous"
lock_dir="$HOME/Applications/.pulsedeck-install.lock"
if ! mkdir "$lock_dir" 2>/dev/null; then
  rmdir "$staging_dir"
  printf '%s\n' '다른 PulseDeck 설치 작업이 진행 중입니다.' >&2
  exit 1
fi
cleanup() {
  rmdir "$lock_dir"
  if [ -d "$backup_dir" ]; then
    printf '이전 설치가 보존된 위치: %s\n' "$backup_dir" >&2
    return
  fi
  rm -rf "$staging_dir"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

find_brew() {
  command -v brew && return
  for candidate in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return
    fi
  done
  return 1
}

if ! brew_bin=$(find_brew); then
  printf '%s\n' 'Homebrew 공식 설치 프로그램을 시작합니다. Mac 관리자 인증이 필요할 수 있습니다.'
  curl -fL --retry 3 -o "$staging_dir/homebrew.sh" \
    https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh
  /bin/bash "$staging_dir/homebrew.sh"
  brew_bin=$(find_brew)
fi

"$brew_bin" install python openssl@3 rust
PATH="$("$brew_bin" --prefix openssl@3)/bin:$("$brew_bin" --prefix)/bin:$PATH"
export PATH

curl -fL --retry 3 -o "$staging_dir/source.tar.gz" \
  https://codeload.github.com/alzkdpf/PulseDeck/tar.gz/refs/heads/main
if [ -d "$install_dir" ]; then
  /usr/bin/ditto "$install_dir" "$staging_dir/PulseDeck"
else
  mkdir "$staging_dir/PulseDeck"
fi
tar -xzf "$staging_dir/source.tar.gz" -C "$staging_dir/PulseDeck" --strip-components 1
(
  cd "$staging_dir/PulseDeck"
  cargo build --release --locked
  cp target/release/pulsedeck .
)
if ! python3 "$staging_dir/PulseDeck/tools/quota-input.py" install-claude; then
  printf '%s\n' 'Claude Code 수집기 설정을 완료하지 못했습니다. 위 오류를 해결한 뒤 설치 명령을 다시 실행하세요.' >&2
  exit 1
fi

was_running=false
if launchctl list local.pulsedeck.ipad >/dev/null 2>&1; then
  was_running=true
  "$staging_dir/PulseDeck/Stop.command"
fi
if [ -d "$install_dir" ]; then
  mv "$install_dir" "$backup_dir"
fi
mv -n "$staging_dir/PulseDeck" "$HOME/Applications/"
if [ -d "$staging_dir/PulseDeck" ]; then
  printf '설치 폴더가 이미 있습니다: %s\n' "$install_dir" >&2
  exit 1
fi

printf 'PulseDeck 서버 설치 위치: %s\n' "$install_dir"
if ! "$install_dir/Start.command"; then
  if [ -d "$backup_dir" ]; then
    mv "$install_dir" "$staging_dir/failed"
    mv "$backup_dir" "$install_dir"
    if [ "$was_running" = true ]; then
      "$install_dir/Start.command" || :
    fi
  fi
  exit 1
fi
rm -rf "$backup_dir"

printf '%s\n' 'Claude Code 한도 수집기를 연결했습니다. 새 Claude Code 세션에서 응답을 받은 뒤 iPad에서 확인하세요.'
printf '%s\n' 'Mac 제어 권한을 확인 중입니다. System Events 승인 창이 뜨면 허용하세요.'
printf '%s\n' '기기 제어 및 데이터 접근(손쉬운 사용)이 열리면 + → ⌘⇧G → /usr/bin/osascript를 추가하고 켜세요.'
