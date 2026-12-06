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

# Helper: returns 0 if string has balanced quotes AND does NOT end with an odd number
# of unescaped backslashes (which would escape the opening quote of the matched string).
_zeroshot_prefix_safe() {
  local s="$1"
  local i=1 len=${#s} ch in_sq=0 in_dq=0 bs_run=0
  while (( i <= len )); do
    ch="${s[$i]}"
    if (( in_sq )); then
      bs_run=0
      [[ "$ch" == "'" ]] && in_sq=0
    elif (( in_dq )); then
      if [[ "$ch" == '\' ]]; then
        (( bs_run++ ))
        (( i++ ))
        continue
      fi
      bs_run=0
      [[ "$ch" == '"' ]] && in_dq=0
    else
      if [[ "$ch" == '\' ]]; then
        (( bs_run++ ))
        (( i++ ))
        continue
      fi
      if (( bs_run % 2 == 0 )); then
        if [[ "$ch" == "'" ]]; then
          in_sq=1
        elif [[ "$ch" == '"' ]]; then
          in_dq=1
        fi
      fi
      bs_run=0
    fi
    (( i++ ))
  done
  (( in_sq == 0 && in_dq == 0 && bs_run % 2 == 0 ))
}

# Rewrites either the last top-level quoted string inside a command (e.g. git commit -m "...")
# or the entire buffer if no top-level quoted string is present.
# Always emits a single-quoted literal via ${(qq)...} so AI output containing apostrophes,
# backticks, $(...), =(...), or $VAR can NEVER trigger command substitution or expansion.
_zeroshot_rewrite_string() {
  local buf="$1"
  local lens="${2:-$ZEROSHOT_LENS}"
  local pre inner post rewritten quoted

  # Match top-level double-quoted segment: ... "text" ...
  if [[ "$buf" =~ '^([^"]*)"([^"]+)"(.*)$' ]] && _zeroshot_prefix_safe "${match[1]}"; then
    pre="${match[1]}"
    inner="${match[2]}"
    post="${match[3]}"
    rewritten="$(_zeroshot_transform_text "$inner" "$lens")" || return 1
    [[ -z "$rewritten" ]] && return 1
    if [[ "$inner" != *$'\n'* ]]; then
      rewritten="${rewritten//$'\n'/ }"
    fi
    quoted="${(qq)rewritten}"
    printf '%s%s%s' "$pre" "$quoted" "$post"
    return 0
  fi

  # Match top-level single-quoted segment: ... 'text' ...
  if [[ "$buf" =~ "^([^']*)'([^']+)'(.*)$" ]] && _zeroshot_prefix_safe "${match[1]}"; then
    pre="${match[1]}"
    inner="${match[2]}"
    post="${match[3]}"
    rewritten="$(_zeroshot_transform_text "$inner" "$lens")" || return 1
    [[ -z "$rewritten" ]] && return 1
    if [[ "$inner" != *$'\n'* ]]; then
      rewritten="${rewritten//$'\n'/ }"
    fi
    quoted="${(qq)rewritten}"
    printf '%s%s%s' "$pre" "$quoted" "$post"
    return 0
  fi

  # Unquoted fallback: strict safe-character allowlist only; ANYTHING else (including =(...),
  # $(...), backticks, quotes, newlines, redirections, etc.) is safely single-quoted via ${(qq)...}.
  rewritten="$(_zeroshot_transform_text "$buf" "$lens")" || return 1
  [[ -z "$rewritten" ]] && return 1
  if [[ "$rewritten" =~ '^[A-Za-z0-9 .,!?:;_/@+-]+$' ]]; then
    printf '%s' "$rewritten"
  else
    rewritten="${rewritten//$'\n'/ }"
    printf '%s' "${(qq)rewritten}"
  fi
}

zeroshot-rewrite-buffer() {
  [[ -z "${BUFFER// /}" ]] && return 0

  local lens="$ZEROSHOT_LENS"
  # Auto-select commit-message lens when editing a `git commit` command
  if [[ "$BUFFER" == git\ commit* && "$ZEROSHOT_LENS" == "polish" ]]; then
    lens="commit-message"
  fi

  zle -M "Zero Shot: rewriting with '${lens}'..."
  zle -R

  local updated
  if updated="$(_zeroshot_rewrite_string "$BUFFER" "$lens")" && [[ -n "$updated" ]]; then
    BUFFER="$updated"
    CURSOR=${#BUFFER}
    zle -M "Zero Shot: polished (${lens})"
  else
    zle -M "Zero Shot: rewrite skipped (check 'zs doctor' or set ZEROSHOT_LOCAL=1)"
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
