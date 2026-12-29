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

if ! command -v brew >/dev/null 2>&1; then
  printf '%s\n' 'Homebrew를 설치하고 터미널에서 brew를 사용할 수 있게 설정하세요.' >&2
  exit 1
fi

if ! xcrun swiftc --version >/dev/null 2>&1; then
  printf '%s\n' 'Xcode를 설치하고 처음 실행할 때 필요한 구성 요소 설치를 마치세요.' >&2
  exit 1
fi

brew install python openssl@3 rust
PATH="$(brew --prefix openssl@3)/bin:$PATH"
export PATH

mkdir -p "$HOME/Applications"
staging_dir=$(mktemp -d "$HOME/Applications/.pulsedeck.XXXXXXXX")
trap 'rm -rf "$staging_dir"' EXIT
trap 'exit 1' HUP INT TERM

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
