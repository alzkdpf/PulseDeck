#!/bin/sh
set -eu

install_dir="$HOME/Applications/PulseDeck"

if [ "$(uname -s)" != Darwin ]; then
  printf '%s\n' 'PulseDeck 서버는 macOS에서 실행됩니다.' >&2
  exit 1
fi

if [ -e "$install_dir" ] || [ -L "$install_dir" ]; then
  printf '설치 폴더가 이미 있습니다: %s\n' "$install_dir" >&2
  exit 1
fi

if ! /usr/bin/xcrun --sdk macosx swiftc --version >/dev/null 2>&1; then
  /usr/bin/xcode-select --install || :
  printf '%s\n' 'macOS 명령줄 도구 설치 창에서 설치를 마친 뒤 이 명령을 다시 실행하세요.' >&2
  exit 1
fi

mkdir -p "$HOME/Applications"
staging_dir=$(mktemp -d "$HOME/Applications/.pulsedeck.XXXXXXXX")
trap 'rm -rf "$staging_dir"' EXIT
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
mkdir "$staging_dir/PulseDeck"
tar -xzf "$staging_dir/source.tar.gz" -C "$staging_dir/PulseDeck" --strip-components 1
(
  cd "$staging_dir/PulseDeck"
  cargo build --release --locked
  cp target/release/pulsedeck .
)
mv -n "$staging_dir/PulseDeck" "$HOME/Applications/"
if [ -d "$staging_dir/PulseDeck" ]; then
  printf '설치 폴더가 이미 있습니다: %s\n' "$install_dir" >&2
  exit 1
fi

printf 'PulseDeck 서버 설치 위치: %s\n' "$install_dir"
"$install_dir/Start.command"
