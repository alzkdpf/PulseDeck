#!/bin/zsh
set -eu
cd "${0:A:h}"
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
python3 tools/quota-input.py install-claude
claude auth login --claudeai
echo '로그인 완료. Claude Code에서 첫 응답을 받은 뒤 한도가 갱신됩니다.'
