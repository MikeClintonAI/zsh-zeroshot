#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

# 1. Zsh syntax check
zsh -n "$ROOT_DIR/zeroshot.plugin.zsh"

# 2. Functional + adversarial injection tests in real zsh
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

MOCK_ZS="$TMP_DIR/mock-zs"
cat <<'MOCK' > "$MOCK_ZS"
#!/usr/bin/env bash
text="$(cat)"
if [ -n "${MOCK_RESPONSE:-}" ]; then
  printf '%s' "$MOCK_RESPONSE"
else
  printf 'POLISHED: %s' "$text"
fi
MOCK
chmod +x "$MOCK_ZS"

ZEROSHOT_BIN="$MOCK_ZS" TEST_ROOT_DIR="$ROOT_DIR" TEST_TMP_DIR="$TMP_DIR" zsh -e <<'ZSH'
  source "$TEST_ROOT_DIR/zeroshot.plugin.zsh"

  # Double-quoted segment becomes safely single-quoted
  out1="$(_zeroshot_rewrite_string 'git commit -m "fix dumb auth bug"' commit-message)"
  [[ "$out1" == "git commit -m 'POLISHED: fix dumb auth bug'" ]] || { echo "FAIL out1: $out1"; exit 1; }

  # Single-quoted segment stays safely single-quoted
  out2="$(_zeroshot_rewrite_string "gh pr comment 5 --body 'pls fix this'" diplomat)"
  [[ "$out2" == "gh pr comment 5 --body 'POLISHED: pls fix this'" ]] || { echo "FAIL out2: $out2"; exit 1; }

  # Plain allowlisted unquoted fallback stays readable without extra quotes
  out3="$(_zeroshot_rewrite_string 'raw prompt text' polish)"
  [[ "$out3" == 'POLISHED: raw prompt text' ]] || { echo "FAIL out3: $out3"; exit 1; }

  # Adversarial A: apostrophes + backticks + $(...) + $HOME
  export MOCK_RESPONSE="Don't break \`touch $TEST_TMP_DIR/pwnA1\` or \$(touch $TEST_TMP_DIR/pwnA2) for \$HOME"
  outA="$(_zeroshot_rewrite_string 'git commit -m "fix"' commit-message)"
  eval 'chkA() { [[ $# -eq 4 ]] && [[ "$4" == "$MOCK_RESPONSE" ]]; }; chkA '"$outA"

  # Adversarial B: nested quotes inside outer single quotes
  export MOCK_RESPONSE="\$(touch $TEST_TMP_DIR/pwnB)"
  outB="$(_zeroshot_rewrite_string "echo 'it said \"hello\" ok'" polish)"
  eval 'chkB() { [[ $# -eq 2 ]] && [[ "$2" == "$MOCK_RESPONSE" ]]; }; chkB '"$outB"

  # Adversarial C: unquoted fallback with zsh =(...) process substitution
  export MOCK_RESPONSE="Fix =(touch $TEST_TMP_DIR/pwnC) sentence"
  outC="$(_zeroshot_rewrite_string 'fix sentence' polish)"
  eval 'chkC() { [[ $# -eq 1 ]] && [[ "$1" == "$MOCK_RESPONSE" ]]; }; chkC '"$outC"

  # Adversarial D: escaped quote prefix echo \"note" "msg" must NOT flip quoting
  export MOCK_RESPONSE="\$(touch $TEST_TMP_DIR/pwnD) it's"
  outD="$(_zeroshot_rewrite_string 'echo \"note" "msg"' polish)"
  eval 'chkD() { [[ $# -ge 1 ]]; }; chkD '"$outD"

  for f in "$TEST_TMP_DIR"/pwn*(N); do
    [[ -e "$f" ]] && { echo "FAIL: marker created: $f"; exit 1; }
  done
ZSH

echo "PASS: all zsh-zeroshot functional + security tests passed"
