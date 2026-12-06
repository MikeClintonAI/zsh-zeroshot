# zsh-zeroshot — Inline AI text rewriting for Zsh prompt buffers (Ctrl-X Z)
# Compatible with Oh-My-Zsh, Zinit, Zap, Antigen, Sheldon, and manual sourcing.
# https://zeroshot.now

: "${ZEROSHOT_LENS:=polish}"
: "${ZEROSHOT_LOCAL:=0}"
: "${ZEROSHOT_MODEL:=}"
: "${ZEROSHOT_VOICE:=}"
: "${ZEROSHOT_KEYBIND:=^Xz}"
: "${ZEROSHOT_PICKER_KEYBIND:=^Xl}"
: "${ZEROSHOT_DOWNLOAD_URL:=https://zeroshot.now/download/zs.mjs}"

_zeroshot_resolve_cmd() {
  if [[ -n "${ZEROSHOT_BIN:-}" && -x "$ZEROSHOT_BIN" ]]; then
    reply=("$ZEROSHOT_BIN")
    return 0
  fi
  if (( $+commands[zs] )); then
    reply=("${commands[zs]}")
    return 0
  fi
  local candidate
  for candidate in "$HOME/.zeroshot/bin/zs" "$HOME/.local/bin/zs"; do
    if [[ -x "$candidate" ]]; then
      reply=("$candidate")
      return 0
    fi
  done

  if ! (( $+commands[node] )); then
    return 1
  fi

  local cache_dir="${XDG_DATA_HOME:-$HOME/.local/share}/zsh-zeroshot"
  local script="$cache_dir/zs.mjs"
  if [[ ! -f "$script" ]]; then
    mkdir -p "$cache_dir"
    curl -fsSL "$ZEROSHOT_DOWNLOAD_URL" -o "${script}.tmp" 2>/dev/null || {
      rm -f "${script}.tmp"
      return 1
    }
    mv "${script}.tmp" "$script"
  fi
  reply=("${commands[node]}" "$script")
  return 0
}

_zeroshot_transform_text() {
  local input="$1"
  local lens="${2:-$ZEROSHOT_LENS}"
  local -a reply cmd_args

  _zeroshot_resolve_cmd || return 1
  cmd_args=(-l "$lens" --app terminal)
  if [[ "$ZEROSHOT_LOCAL" == "1" || "$ZEROSHOT_LOCAL" == "true" ]]; then
    cmd_args+=(--local)
    [[ -n "$ZEROSHOT_MODEL" ]] && cmd_args+=(--model "$ZEROSHOT_MODEL")
  fi
  [[ -n "$ZEROSHOT_VOICE" ]] && cmd_args+=(--voice "$ZEROSHOT_VOICE")

  printf '%s' "$input" | "${reply[@]}" "${cmd_args[@]}" 2>/dev/null
}

# Safe in-place rewriter for a strict, regular command-line sublanguage:
#   LINE := SP* W0 (SP+ W)* SP+ (W "=")? STR (SP+ W)* SP*
# Guarantees:
#   1. The replacement is always exactly one inert single-quoted literal word.
#   2. No other byte changes, and no other byte changes lexical role.
#   3. The literal is always an argument, never the command word (no unquoted fallback).
# Exit codes: 0 = rewritten (prints result), 1 = backend failed, 2 = buffer refused.
_zeroshot_rewrite_string() {
  emulate -L zsh
  local buf="$1" lens="${2:-$ZEROSHOT_LENS}"
  local dq='"' sq="'" bs='\' bt='`' dl='$'
  REPLY=

  # Refuse control characters / multi-line buffers
  [[ $buf == *[[:cntrl:]]* ]] && return 2

  local pre=${buf%%[$dq$sq]*}
  [[ $pre == $buf ]] && return 2

  local q=${buf[${#pre}+1]} rest=${buf[${#pre}+2,-1]}
  [[ $rest == *$q* ]] || return 2

  local inner=${rest%%$q*} post=${rest#*$q}

  # Strict safe character allowlist outside the single quoted argument (zero quotes, \, $, `, ;, |, &, <, >, (, ), #, ~, *, !)
  [[ -z ${pre//[A-Za-z0-9 _.\/:=@+,-]/} && -z ${post//[A-Za-z0-9 _.\/:=@+,-]/} ]] || return 2
  # Refuse =word (zsh expands leading = as command path)
  [[ $pre == *' ='* || $pre == '='* || $post == *' ='* ]] && return 2

  local p=${pre#"${pre%%[^ ]*}"}
  local first=${p%% *}
  # Require a command word (no leading -, no =) followed by whitespace, and pre ends in space or =
  [[ $p == *' '* && $first == [A-Za-z0-9_./]* && $first != *=* && $pre == *[\ =] ]] || return 2
  # Refuse shell prefix keywords whose argument can itself be executed as a command word
  case "$first" in
    time|exec|command|builtin|nocorrect|noglob|coproc|repeat) return 2 ;;
  esac
  # post must be empty or start with a space (never glued onto the closing quote)
  [[ -z $post || $post == ' '* ]] || return 2
  # inner must contain at least one non-whitespace char
  [[ -n ${inner//[[:space:]]/} ]] || return 2
  # Double-quoted inner must not contain \, $, `, or !
  if [[ $q == $dq ]]; then
    [[ $inner == *[$bs$dl$bt!]* ]] && return 2
  fi

  local out
  out=$(_zeroshot_transform_text "$inner" "$lens") || return 1
  out=${out//[[:cntrl:]]/ }
  out=${out#"${out%%[^ ]*}"}
  out=${out%"${out##*[^ ]}"}
  [[ -n $out ]] || return 1
  # Prevent option smuggling (model turning prose into a flag like --amend)
  [[ $out == -* && $inner != -* ]] && return 2

  # Explicit single-quote escaping (' -> '\''), independent of RC_QUOTES
  REPLY="$pre'${out//$sq/$sq$bs$sq$sq}'$post"
  printf '%s' "$REPLY"
  return 0
}

zeroshot-rewrite-buffer() {
  emulate -L zsh
  [[ -z "${BUFFER// /}" ]] && return 0

  # Never mutate continuation lines (inside an open quote/construct from a prior line)
  if [[ $CONTEXT != start || -n $PREBUFFER ]]; then
    zle -M "Zero Shot: skipped on continuation line (use 'zs' pipe helpers for multi-line text)"
    zle redisplay
    return 0
  fi

  local lens="$ZEROSHOT_LENS"
  # Auto-select commit-message lens when editing a `git commit` command
  if [[ "$BUFFER" == git\ commit* && "$ZEROSHOT_LENS" == "polish" ]]; then
    lens="commit-message"
  fi

  zle -M "Zero Shot: rewriting with '${lens}'..."
  zle -R

  local updated rc
  updated="$(_zeroshot_rewrite_string "$BUFFER" "$lens")"
  rc=$?
  if (( rc == 0 )) && [[ -n "$updated" ]]; then
    BUFFER="$updated"
    CURSOR=${#BUFFER}
    zle -M "Zero Shot: polished (${lens})"
  elif (( rc == 2 )); then
    zle -M "Zero Shot: skipped (place one quoted argument on a simple command, or pipe to 'zs')"
  else
    zle -M "Zero Shot: rewrite failed (check 'zs doctor' or set ZEROSHOT_LOCAL=1)"
  fi
  zle redisplay
}

zeroshot-pick-lens() {
  local -a reply
  _zeroshot_resolve_cmd || {
    zle -M "Zero Shot: Node.js or zs CLI required"
    return 1
  }
  if ! (( $+commands[fzf] )); then
    zle -M "Zero Shot: install fzf to pick lenses interactively (current: $ZEROSHOT_LENS)"
    return 0
  fi

  local chosen
  chosen="$("${reply[@]}" lenses --json --limit 1000 2>/dev/null | node -e '
    const fs = require("fs");
    const list = JSON.parse(fs.readFileSync(0, "utf8"));
    for (const l of (Array.isArray(list) ? list : (list.lenses || []))) {
      console.log(`${l.id || l.lens_id}\t[${l.category || "General"}] ${l.label || ""} — ${l.description || ""}`);
    }
  ' 2>/dev/null | fzf --height=40% --reverse --delimiter=$'\t' --with-nth=1,2 --prompt="Zero Shot lens> " | cut -f1)"

  if [[ -n "$chosen" ]]; then
    ZEROSHOT_LENS="$chosen"
    zle -M "Zero Shot: active lens set to '${ZEROSHOT_LENS}'"
  fi
  zle reset-prompt
}

if [[ -o zle ]] || [[ -n "${ZLE_VERSION:-}" ]] || (( $+builtins[zle] )); then
  zle -N zeroshot-rewrite-buffer
  zle -N zeroshot-pick-lens
  bindkey "$ZEROSHOT_KEYBIND" zeroshot-rewrite-buffer
  bindkey "$ZEROSHOT_PICKER_KEYBIND" zeroshot-pick-lens
fi

# Convenient short helpers
zs-polish()   { _zeroshot_transform_text "${*:-$(cat)}" polish; echo; }
zs-diplomat() { _zeroshot_transform_text "${*:-$(cat)}" diplomat; echo; }
zs-concise()  { _zeroshot_transform_text "${*:-$(cat)}" concise; echo; }
