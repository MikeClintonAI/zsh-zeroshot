function _zeroshot_resolve_cmd
    if set -q ZEROSHOT_BIN; and test -x "$ZEROSHOT_BIN"
        echo "$ZEROSHOT_BIN"
        return 0
    end
    if command -sq zs
        command -v zs
        return 0
    end
    for candidate in "$HOME/.zeroshot/bin/zs" "$HOME/.local/bin/zs"
        if test -x "$candidate"
            echo "$candidate"
            return 0
        end
    end
    if not command -sq node
        return 1
    end

    set -l cache_dir (set -q XDG_DATA_HOME; and echo "$XDG_DATA_HOME/zsh-zeroshot"; or echo "$HOME/.local/share/zsh-zeroshot")
    set -l script "$cache_dir/zs.mjs"
    if not test -f "$script"
        mkdir -p "$cache_dir"
        curl -fsSL "https://zeroshot.now/download/zs.mjs" -o "$script.tmp" 2>/dev/null; or return 1
        mv "$script.tmp" "$script"
    end
    echo "node"
    echo "$script"
    return 0
end

function _zeroshot_rewrite --description "Rewrite quoted string or command buffer inline with Zero Shot"
    set -l buf (commandline -b)
    if test -z (string trim -- "$buf")
        return 0
    end

    set -l lens "polish"
    if set -q ZEROSHOT_LENS; and test -n "$ZEROSHOT_LENS"
        set lens "$ZEROSHOT_LENS"
    else if string match -q "git commit*" -- "$buf"
        set lens "commit-message"
    end

    set -l cmd (_zeroshot_resolve_cmd); or return 1
    set -l args -l "$lens" --app terminal
    if set -q ZEROSHOT_LOCAL; and test "$ZEROSHOT_LOCAL" = "1"
        set -a args --local
        if set -q ZEROSHOT_MODEL; and test -n "$ZEROSHOT_MODEL"
            set -a args --model "$ZEROSHOT_MODEL"
        end
    end

    # Helper: verify prefix has even counts of quotes AND does NOT end in an odd backslash run.
    # NOTE: `string match -ar` (regex mode) is required because glob mode matches whole strings only.
    set -l m (string match -r '^([^"]*)"([^"]+)"(.*)$' -- "$buf")
    if test (count $m) -eq 4
        set -l pre "$m[2]"
        set -l sq_count (string match -ar "'" -- "$pre" | count)
        set -l has_odd_bs 0
        if string match -qr '(^|[^\\])(\\\\)*\\$' -- "$pre"
            set has_odd_bs 1
        end
        if test (math "$sq_count % 2") -eq 0; and test "$has_odd_bs" -eq 0
            set -l rewritten (printf '%s' "$m[3]" | $cmd $args 2>/dev/null | string collect | string trim)
            if test -n "$rewritten"
                set -l oneline (string replace -a \n ' ' -- "$rewritten")
                set -l escaped (string escape -- "$oneline")
                commandline -r -- "$pre$escaped$m[4]"
                commandline -f end-of-line repaint
            end
            return 0
        end
    end

    set -l ms (string match -r "^([^']*)'([^']+)'(.*)\$" -- "$buf")
    if test (count $ms) -eq 4
        set -l pre "$ms[2]"
        set -l dq_count (string match -ar '"' -- "$pre" | count)
        set -l has_odd_bs 0
        if string match -qr '(^|[^\\])(\\\\)*\\$' -- "$pre"
            set has_odd_bs 1
        end
        if test (math "$dq_count % 2") -eq 0; and test "$has_odd_bs" -eq 0
            set -l rewritten (printf '%s' "$ms[3]" | $cmd $args 2>/dev/null | string collect | string trim)
            if test -n "$rewritten"
                set -l oneline (string replace -a \n ' ' -- "$rewritten")
                set -l escaped (string escape -- "$oneline")
                commandline -r -- "$pre$escaped$ms[4]"
                commandline -f end-of-line repaint
            end
            return 0
        end
    end

    # Unquoted fallback: strict allowlist only; anything else is safely single-quoted via `string escape`.
    set -l rewritten (printf '%s' "$buf" | $cmd $args 2>/dev/null | string collect | string trim)
    if test -n "$rewritten"
        if not string match -qr '^[A-Za-z0-9 .,!?:;_/@+-]+$' -- "$rewritten"
            set -l oneline (string replace -a \n ' ' -- "$rewritten")
            set rewritten (string escape -- "$oneline")
        end
        commandline -r -- "$rewritten"
        commandline -f end-of-line repaint
    end
end
