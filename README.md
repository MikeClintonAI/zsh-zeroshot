# zsh-zeroshot

**Zsh** (Oh-My-Zsh / Zinit / Zap / Antigen) and **Fish** (`fisher`) plugin for **[Zero Shot](https://zeroshot.now)** — press **`Ctrl-X Z`** anywhere at your prompt to rewrite quoted strings (like `git commit -m "rough msg"` or `gh pr create --body "..."`) or entire prompt buffers inline without leaving your terminal.

```text
$ git commit -m "ugh fixed that dumb retry loop bug"   <press Ctrl-X Z>
$ git commit -m "fix(http): resolve infinite retry loop on timeout"
```

## Install (Zsh)

### Oh-My-Zsh

```bash
git clone https://github.com/MikeClintonAI/zsh-zeroshot.git \
  "${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}/plugins/zsh-zeroshot"
```

Add `zsh-zeroshot` to your `plugins=(...)` list in `~/.zshrc`.

### Zinit

```zsh
zinit light MikeClintonAI/zsh-zeroshot
```

### Zap

```zsh
plug "MikeClintonAI/zsh-zeroshot"
```

### Manual

```zsh
git clone https://github.com/MikeClintonAI/zsh-zeroshot.git ~/.zsh/zsh-zeroshot
echo 'source ~/.zsh/zsh-zeroshot/zeroshot.plugin.zsh' >> ~/.zshrc
```

## Install (Fish)

```fish
fisher install MikeClintonAI/zsh-zeroshot
```

## Keybindings

| Shortcut | Action |
|---|---|
| **`Ctrl-X Z`** (`^Xz`) | Rewrite quoted string inside current command (or entire prompt buffer) in-place |
| **`Ctrl-X L`** (`^Xl`) | Pick active lens from all 996 Zero Shot lenses via `fzf` (Zsh) |

> **Smart Git Commit Detection:** When your buffer starts with `git commit` and `ZEROSHOT_LENS` is at the default `polish`, `Ctrl-X Z` automatically applies the `commit-message` lens!

## Configuration

```zsh
export ZEROSHOT_LENS="polish"         # Default lens (any of 996 lenses)
export ZEROSHOT_LOCAL="1"             # Use $0 local Ollama (http://127.0.0.1:11434/v1)
export ZEROSHOT_MODEL="qwen2.5:7b"    # Optional Ollama model
export ZEROSHOT_KEYBIND="^Xz"         # Custom rewrite keybinding
```

## CLI Bootstrap

Automatically uses `zs` on `PATH` if installed (`brew install MikeClintonAI/tap/zs` or `curl -fsSL https://zeroshot.now/install.sh | ZEROSHOT_CLI_ONLY=1 sh`), or bootstraps `https://zeroshot.now/download/zs.mjs` on first use (Node.js 18+). Run `zs login` for 50 free transforms.

## License

MIT — see [LICENSE](./LICENSE).
