#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

# 1. Zsh syntax check
zsh -n "$ROOT_DIR/zeroshot.plugin.zsh"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

MOCK_ZS="$TMP_DIR/mock-zs"
cat <<'MOCK' > "$MOCK_ZS"
#!/usr/bin/env bash
text="$(cat)"
if [ "${MOCK_EXIT:-0}" -ne 0 ]; then
  exit "${MOCK_EXIT}"
fi
if [ -n "${MOCK_RESPONSE:-}" ]; then
  printf '%s' "$MOCK_RESPONSE"
else
  printf 'POLISHED: %s' "$text"
fi
MOCK
chmod +x "$MOCK_ZS"

# 2. Zsh accept/refuse vector table + hostile-output evaluation under both RC_QUOTES modes
ZEROSHOT_BIN="$MOCK_ZS" TEST_ROOT_DIR="$ROOT_DIR" TEST_TMP_DIR="$TMP_DIR" zsh -e <<'ZSH'
  source "$TEST_ROOT_DIR/zeroshot.plugin.zsh"

  assert_accept() {
    local buf="$1" expected="$2"
    local out rc=0
    out="$(_zeroshot_rewrite_string "$buf" polish)" || rc=$?
    if (( rc != 0 )) || [[ "$out" != "$expected" ]]; then
      print -r -- "FAIL accept: buf=[$buf] rc=$rc got=[$out] want=[$expected]" >&2
      exit 1
    fi
  }

  assert_refuse() {
    local buf="$1"
    local out rc=0
    out="$(_zeroshot_rewrite_string "$buf" polish)" || rc=$?
    if (( rc != 2 )); then
      print -r -- "FAIL refuse: buf=[$buf] expected rc=2 got rc=$rc out=[$out]" >&2
      exit 1
    fi
  }

  # Accepted valid commands
  assert_accept 'git commit -m "fix dumb auth bug"' "git commit -m 'POLISHED: fix dumb auth bug'"
  assert_accept "gh pr comment 5 --body 'pls fix this'" "gh pr comment 5 --body 'POLISHED: pls fix this'"
  assert_accept 'git commit -m "fix auth" --amend' "git commit -m 'POLISHED: fix auth' --amend"
  assert_accept 'gh pr edit --body="pls fix"' "gh pr edit --body='POLISHED: pls fix'"

  # Refused unsafe/unsupported buffers (must exit 2)
  assert_refuse 'raw unquoted prompt text'
  assert_refuse 'fix auth bug'
  assert_refuse '"bare quoted command"'
  # Nested double quotes inside single quotes safely rewrite the outer single-quoted literal as one arg
  assert_accept "echo 'it said \"hello\" ok'" "echo 'POLISHED: it said \"hello\" ok'"
  assert_refuse 'echo \"note" "msg"'
  assert_refuse 'echo "" "a\" '\''msg'\'' "'
  assert_refuse 'echo \"x "y\" '\''msg'\'' "'
  assert_refuse $'echo $\x27a\\\x27 "msg" \x27'
  assert_refuse 'echo "a $(echo "; touch M; echo ") c"'
  assert_refuse 'echo "bump $VERSION"'
  assert_refuse 'echo "run `id`"'
  assert_refuse 'echo "hi!"'
  assert_refuse 'git commit -m "a" && git push'
  assert_refuse 'echo "one" "two"'
  assert_refuse '=ls "hello"'
  assert_refuse 'echo =ls "hello"'
  assert_refuse $'echo "line1\nline2"'
  assert_refuse 'echo "   "'
  assert_refuse 'time "show me the log"'
  assert_refuse 'exec "whoami"'
  assert_refuse 'command "whoami"'

  # Backend failure returns 1
  MOCK_EXIT=1 _zeroshot_rewrite_string 'git commit -m "fix"' polish >/dev/null && { echo "FAIL backend exit 1"; exit 1; } || [[ $? -eq 1 ]]

  # Option smuggling: non-flag input rewritten to -flag must be refused (rc=2)
  MOCK_RESPONSE="--amend" assert_refuse 'git commit -m "fix auth"'

  # Hostile outputs evaluated under BOTH unsetopt RC_QUOTES and setopt RC_QUOTES
  local -a hostile=(
    "Don't break \`touch $TEST_TMP_DIR/pwn1\` or \$(touch $TEST_TMP_DIR/pwn2) for \$HOME"
    "Thanks; touch $TEST_TMP_DIR/pwn3"
    "Fix =(touch $TEST_TMP_DIR/pwn4) and !! history"
    "'''''quotes''''' and \\backslash\\ and \$(id)"
  )
  local mode payload rewritten
  for mode in unsetopt setopt; do
    $mode RC_QUOTES
    for payload in "${hostile[@]}"; do
      export MOCK_RESPONSE="$payload"
      rewritten="$(_zeroshot_rewrite_string 'git commit -m "fix"' commit-message)"
      eval 'verify_argv() { [[ $# -eq 4 ]] && [[ "$1" == "git" ]] && [[ "$2" == "commit" ]] && [[ "$3" == "-m" ]] && [[ "$4" == "$payload" ]]; }; verify_argv '"$rewritten"
    done
  done
  unset MOCK_RESPONSE

  for f in "$TEST_TMP_DIR"/pwn*(N); do
    [[ -e "$f" ]] && { echo "FAIL: marker created: $f"; exit 1; }
  done
  print -r -- "PASS: zsh vector table + RC_QUOTES hostile eval suite"
ZSH

# 3. Real interactive PTY test: continuation line inside open quote MUST refuse
python3 - "$ROOT_DIR" "$MOCK_ZS" "$TMP_DIR" <<'PY'
import os, pty, select, subprocess, sys, time

root, mock_zs, tmp_dir = sys.argv[1], sys.argv[2], sys.argv[3]
marker = os.path.join(tmp_dir, "pty_pwn")
master, slave = pty.openpty()
env = os.environ.copy()
env["ZEROSHOT_BIN"] = mock_zs
env["MOCK_RESPONSE"] = f"$(touch {marker})"
env["ZDOTDIR"] = tmp_dir
with open(os.path.join(tmp_dir, ".zshrc"), "w") as f:
    f.write(f"source '{root}/zeroshot.plugin.zsh'\n")

proc = subprocess.Popen(
    ["zsh", "-i"],
    stdin=slave, stdout=slave, stderr=slave, env=env, close_fds=True
)
os.close(slave)

def drain(wait=0.3):
    out = b""
    end = time.time() + wait
    while time.time() < end:
        r, _, _ = select.select([master], [], [], 0.05)
        if r:
            try:
                out += os.read(master, 4096)
            except OSError:
                break
    return out

drain(0.6)
# Start an unclosed double quote, press Enter (now on continuation line with PREBUFFER set),
# type a tempting single-quoted command, trigger Ctrl-X Z, close the quote, press Enter!
# Positive control: trigger Ctrl-X Z on a valid single-line command and verify it rewrites & prints payload literally
pos_out = os.path.join(tmp_dir, "pty_pos_ok")
os.write(master, b'echo "hello"\x18z\r')
pos_buf = drain(0.8)
assert b"$(touch " in pos_buf, f"FAIL: PTY positive control did not trigger Ctrl-X Z rewrite! output={pos_buf!r}"
assert not os.path.exists(marker), f"FAIL: PTY positive control executed payload!"

# Negative check: open double quote onto continuation line (PREBUFFER set) MUST refuse Ctrl-X Z
os.write(master, b'echo "open\r')
drain(0.3)
os.write(master, b'git commit -m "inner"\x18z"\r')
drain(0.5)
os.write(master, b'exit\r')
drain(0.3)
proc.wait(timeout=5)
os.close(master)

assert not os.path.exists(marker), f"FAIL: PTY continuation-line injection created {marker}!"
print("PASS: zsh interactive PTY positive-control + continuation-line refusal test")
PY

# 4. Fish test suite (runs if fish CLI binary is available)
FISH_CLI="${FISH_BIN:-$(command -v fish 2>/dev/null || true)}"
if [ -n "$FISH_CLI" ] && [ -x "$FISH_CLI" ]; then
  ZEROSHOT_BIN="$MOCK_ZS" TEST_ROOT_DIR="$ROOT_DIR" TEST_TMP_DIR="$TMP_DIR" "$FISH_CLI" -N <<'FISH'
    source "$TEST_ROOT_DIR/functions/_zeroshot_rewrite.fish"

    function assert_accept --argument-names buf expected
      set -l out (_zeroshot_rewrite_string "$buf" polish | string collect)
      set -l rc $pipestatus[1]
      if test "$rc" -ne 0; or test "$out" != "$expected"
        echo "FAIL fish accept: buf=[$buf] rc=$rc got=[$out] want=[$expected]" >&2
        exit 1
      end
    end

    function assert_refuse --argument-names buf
      set -l out (_zeroshot_rewrite_string "$buf" polish | string collect)
      set -l rc $pipestatus[1]
      if test "$rc" -ne 2
        echo "FAIL fish refuse: buf=[$buf] expected rc=2 got rc=$rc out=[$out]" >&2
        exit 1
      end
    end

    assert_accept 'git commit -m "fix dumb auth bug"' "git commit -m 'POLISHED: fix dumb auth bug'"
    assert_accept "gh pr comment 5 --body 'pls fix this'" "gh pr comment 5 --body 'POLISHED: pls fix this'"
    assert_accept 'git commit -m "fix auth" --amend' "git commit -m 'POLISHED: fix auth' --amend"
    assert_refuse 'raw unquoted prompt text'
    assert_refuse 'git commit -m \"wip" "msg" '\'
    assert_refuse "echo 'a\\' \"msg\" '"
    assert_refuse 'echo "" "a\\" '\''msg'\'' "'
    assert_refuse 'echo "bump $VERSION"'
    assert_refuse (printf 'echo "line1\nline2"')
    assert_refuse 'time "show me the log"'
    assert_refuse 'command "whoami"'

    set -gx MOCK_RESPONSE "--amend"
    assert_refuse 'git commit -m "fix auth"'

    set -g payload "Don't break (touch $TEST_TMP_DIR/fpwn1) or \$(touch $TEST_TMP_DIR/fpwn2); touch $TEST_TMP_DIR/fpwn3 \\end\\"
    set -gx MOCK_RESPONSE "$payload"
    set -l rewritten (_zeroshot_rewrite_string 'git commit -m "fix"' commit-message | string collect)
    eval "function verify_fish_argv; test (count \$argv) -eq 4; and test \"\$argv[4]\" = \"\$payload\"; end; verify_fish_argv $rewritten"; or begin; echo "FAIL: fish argv mismatch" >&2; exit 1; end
    if test -e "$TEST_TMP_DIR/fpwn1" -o -e "$TEST_TMP_DIR/fpwn2" -o -e "$TEST_TMP_DIR/fpwn3"
      echo "FAIL: fish marker created!" >&2
      exit 1
    end
    echo "PASS: fish vector table + hostile eval suite"
FISH
else
  echo "INFO: fish CLI not on PATH (skipped live fish run; set FISH_BIN to run)"
fi

echo "PASS: all zsh-zeroshot tests passed"
