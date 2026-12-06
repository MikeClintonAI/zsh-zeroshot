#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

# 1. Zsh syntax check
zsh -n "$ROOT_DIR/zeroshot.plugin.zsh"

# 2. Functional test of quoted-string and full-buffer rewriting in real zsh
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

MOCK_ZS="$TMP_DIR/mock-zs"
cat <<'MOCK' > "$MOCK_ZS"
#!/usr/bin/env bash
text="$(cat)"
printf 'POLISHED(%s)' "$text"
MOCK
chmod +x "$MOCK_ZS"

zsh -c "
  set -e
  export ZEROSHOT_BIN='$MOCK_ZS'
  source '$ROOT_DIR/zeroshot.plugin.zsh'

  out1=\$(_zeroshot_rewrite_string 'git commit -m \"fix dumb auth bug\"' commit-message)
  [[ \"\$out1\" == 'git commit -m \"POLISHED(fix dumb auth bug)\"' ]] || { echo \"FAIL out1: \$out1\"; exit 1; }

  out2=\$(_zeroshot_rewrite_string \"gh pr comment 5 --body 'pls fix this'\" diplomat)
  [[ \"\$out2\" == \"gh pr comment 5 --body 'POLISHED(pls fix this)'\" ]] || { echo \"FAIL out2: \$out2\"; exit 1; }

  out3=\$(_zeroshot_rewrite_string 'raw prompt text' polish)
  [[ \"\$out3\" == 'POLISHED(raw prompt text)' ]] || { echo \"FAIL out3: \$out3\"; exit 1; }
"

echo "PASS: all zsh-zeroshot tests passed"
