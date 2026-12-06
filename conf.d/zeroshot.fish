# zsh-zeroshot Fish shell integration (fisher install MikeClintonAI/zsh-zeroshot)
# Binds Ctrl-X Z to rewrite quoted strings (quoted command arguments) inline via Zero Shot.

status is-interactive; or exit 0

bind \cxz _zeroshot_rewrite
if bind -M insert >/dev/null 2>&1
    bind -M insert \cxz _zeroshot_rewrite
end
