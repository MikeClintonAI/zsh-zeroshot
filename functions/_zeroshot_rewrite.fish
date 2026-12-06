# Fish keybinding widget for Zero Shot (`Ctrl-X Z`)
# Safe regular-sublanguage rewriter:
#   1. Replacement is always exactly one inert single-quoted literal word.
#   2. No other byte changes, and no other byte changes lexical role.
#   3. The literal is always an argument, never the command word (no unquoted fallback).

function _zeroshot_resolve_cmd
    if set -q ZEROSHOT_BIN; and test -x "$ZEROSHOT_BIN"
        echo "$ZEROSHOT_BIN"
        return 0
    end
    if type -q zs
        command -v zs
        return 0
    end
    for candidate in "$HOME/.zeroshot/bin/zs" "$HOME/.local/bin/zs"
        if test -x "$candidate"
            echo "$candidate"
            return 0
        end
    end
    if not type -q node
        return 1
    end
    set -l cache_dir (set -q XDG_DATA_HOME; and echo "$XDG_DATA_HOME"; or echo "$HOME/.local/share")/zsh-zeroshot
    set -l script "$cache_dir/zs.mjs"
    if not test -f "$script"
        mkdir -p "$cache_dir"
        curl -fsSL https://zeroshot.now/download/zs.mjs -o "$script.tmp" 2>/dev/null; or begin
            rm -f "$script.tmp"
            return 1
        end
        mv "$script.tmp" "$script"
    end
    echo "node"
    echo "$script"
end

# Pure testable rewriter: prints rewritten command line to stdout.
# Exit codes: 0 = rewritten, 1 = backend failed, 2 = buffer refused.
function _zeroshot_rewrite_string --argument-names buf lens
    if test -z "$buf"
        return 2
    end
    # Refuse any control character (including newlines / tabs)
    if string match -qr '[[:cntrl:]]' -- "$buf"
        return 2
    end

    if test -z "$lens"
        set lens "polish"
        if set -q ZEROSHOT_LENS; and test -n "$ZEROSHOT_LENS"
            set lens "$ZEROSHOT_LENS"
        else if string match -q "git commit*" -- "$buf"
            set lens "commit-message"
        end
    end

    # Strict regular sublanguage (hex-escaped so no quoting layer eats special chars):
    #   W0   := [A-Za-z0-9_./][A-Za-z0-9_./:@+,-]*
    #   W    := [A-Za-z0-9_./:@+,-][A-Za-z0-9_./:=@+,-]*
    #   LINE := SP* W0 (SP+ W)* SP+ (W "=")? STR (SP+ W)* SP*
    set -l W0 '[A-Za-z0-9_./][A-Za-z0-9_./:@+,-]*'
    set -l W '[A-Za-z0-9_./:@+,-][A-Za-z0-9_./:=@+,-]*'
    set -l PRE '( *'$W0'(?: +'$W')* +(?:'$W'=)?)'
    set -l POST '((?: +'$W')* *)'

    set -l m (string match -r -- '^'$PRE'\x22([^\x22\x5c\x24[:cntrl:]]+)\x22'$POST'$' "$buf")
    if test (count $m) -ne 4
        set m (string match -r -- '^'$PRE'\x27([^\x27\x5c[:cntrl:]]+)\x27'$POST'$' "$buf")
    end
    if test (count $m) -ne 4
        return 2
    end

    set -l pre "$m[2]"
    set -l first (string trim -- "$pre" | string split -m1 ' ')[1]
    switch "$first"
        case command builtin exec not and or time begin
            return 2
    end
    set -l inner "$m[3]"
    set -l post "$m[4]"

    # Require non-blank inner text
    if not string match -qr '[^[:space:]]' -- "$inner"
        return 2
    end

    set -l cmd (_zeroshot_resolve_cmd); or return 1
    set -l args -l "$lens" --app terminal
    if set -q ZEROSHOT_LOCAL; and test "$ZEROSHOT_LOCAL" = "1"
        set -a args --local
        if set -q ZEROSHOT_MODEL; and test -n "$ZEROSHOT_MODEL"
            set -a args --model "$ZEROSHOT_MODEL"
        end
    end

    set -l raw (printf '%s' "$inner" | $cmd $args 2>/dev/null | string collect)
    set -l ps $pipestatus
    if test (count $ps) -lt 2; or test "$ps[2]" -ne 0
        return 1
    end

    # Replace control chars with spaces and trim leading/trailing spaces
    set -l out (string replace -ar '[[:cntrl:]]' ' ' -- "$raw" | string trim)
    if test -z "$out"
        return 1
    end

    # Prevent option smuggling (model turning prose into a flag)
    if string match -q -- '-*' "$out"; and not string match -q -- '-*' "$inner"
        return 2
    end

    # Explicit single-quote escaping (\ -> \\, ' -> \'), independent of fish `string escape` form
    set -l esc (string replace -a -- '\\' '\\\\' "$out" | string replace -a -- "'" "\\'")
    printf "%s'%s'%s" "$pre" "$esc" "$post"
    return 0
end

function _zeroshot_rewrite
    # Preserve multi-line buffers as a single string so newlines trigger refusal instead of space-joining
    set -l buf (commandline -b | string collect)
    if test -z (string trim -- "$buf")
        return 0
    end

    set -l updated (_zeroshot_rewrite_string "$buf" "" | string collect)
    set -l rc $pipestatus[1]
    if test "$rc" -eq 0; and test -n "$updated"
        commandline -r -- "$updated"
        commandline -f end-of-line repaint
    end
    return 0
end
