# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

A macOS dotfiles repo. Running `setup.sh` does a full machine bootstrap: installs Homebrew packages/casks, symlinks configs, and applies `defaults write` settings. It is designed to be run once on a fresh machine.

Every section of `setup.sh` (homebrew, ruby, ssh, symlinks, apps, gh, shell, sink, macos) runs unconditionally; there are no per-step prompts. In the macos section, `dock_app Name` and `login_item Name` (and making Firefox the default browser) go through `has_app`, so an app is only added when it's in `/Applications`. `dock_path`/`login_path` take a raw path and are only for system apps like Mail. Add a new app with `dock_app`/`login_item`. In the sink section, the client and reconcile launchd agents are loaded, but the `com.sink.server` agent is installed stopped and disabled (`launchctl disable`) so it never starts on its own; the comment there shows how to run it.

`setup.sh` asks for the sudo password once at the top and writes it to a file in a private `mktemp -d` dir. The file is deleted right after the fish section, the last step that needs root, so any new root step must go before that. An EXIT trap removes the dir and runs `sudo -k`. `SUDO_ASKPASS` points at a helper that prints it, so every sudo gets it without asking. This is needed because Homebrew resets sudo's cached ticket the first time each `brew` command needs root, and `brew` strips env vars other than `HOMEBREW_*` and `SUDO_ASKPASS`. Homebrew's installer and `.pkg` casks pick up `SUDO_ASKPASS` on their own. A `sudo` function at the top makes the script's own calls (`mas install`, `/etc/shells`, `chsh`) use `-A` too, so root steps just call `sudo`. Homebrew is `/opt/homebrew` and apps are `/Applications`.

## How configs are applied

Every config is tracked in this repo and symlinked into place by `setup.sh`. Adding a new config means:
1. Create the file/directory here (e.g. `dots/foo/config`)
2. Add `rm -rf $HOME/.config/foo && ln -s $HOME/dots/foo $HOME/.config/foo` to the `symlinks` section of `setup.sh`

Current symlinks:
- `nvim/` → `~/.config/nvim`
- `fish/` → `~/.config/fish`
- `ghostty/` → `~/.config/ghostty`
- `claude/skills/` → `~/.claude/skills` (personal Claude Code skills, one `<name>/SKILL.md` per skill; the `plannotator*` dirs Plannotator's installer writes here are gitignored, not tracked)
- `claude/agents/` → `~/.claude/agents` (personal subagents the dev planning and review skills call)
- `claude/rules/` → `~/.claude/rules` (global guideline docs Claude Code loads for every project, plus the ones the dev skill references)
- `claude/settings.json` → `~/.claude/settings.json` (the rest of `~/.claude` is untracked runtime state)
- `gitconfig` → `~/.gitconfig`
- `gitmessage` → `~/.gitmessage`
- `herdr/config.toml` → `~/.config/herdr/config.toml` (only the file; the rest of `~/.config/herdr` is sockets, logs, and session state)
- `run/config` → `~/.config/run/config`, `run/urls` → `~/.config/run/urls` (Run.app's config and saved urls; `run/Run.dmg` is installed to `/Applications` by `setup.sh` since it's not on Homebrew; `history` is per-machine runtime state and isn't tracked)

## Neovim architecture

Entry point is `nvim/init.lua`, which sets `<Leader>` to `\` and loads modules in order: `options` → `autocmds` → `plugins` → `keymaps`.

All plugins live in `nvim/lua/plugins.lua` as a single lazy.nvim spec. Plugin-specific keymaps are defined alongside their plugin in `plugins.lua`; only non-plugin keymaps go in `keymaps.lua`.

Key plugins and their bindings:
- **Telescope**: `<C-P>` files, `<Leader>f{g,b,h,d,r}` for grep/buffers/help/diagnostics/recent
- **Comment.nvim**: `<Leader>cc` toggle comment, `<Leader>uc` toggle uncomment
- **vim-test**: `<Leader>t` nearest, `<Leader>T` file, `<Leader>l` last — runs in toggleterm
- **LSP**: `gd` definition, `gr` references, `K` hover, `<Leader>ca` code action, `<Leader>rn` rename
- **Gitsigns**: `]g`/`[g` hunks, `<Leader>gp` preview, `<Leader>gb` blame
- **Trouble**: `<Leader>xx` diagnostics panel, `<Leader>xb` buffer diagnostics
- **Aerial**: `<Leader>a` code outline
- **Toggleterm**: `<C-T>` bottom terminal, `<Leader>c` close all; `<C-h/j/k/l>` navigates between editor and terminal splits
- **Claudecode**: `<C-Y>` Claude Code side pane via claudecode.nvim IDE integration — Claude sees open files, selections, and diagnostics (35% width, right side, runs `claude --permission-mode acceptEdits`, auto-opens at startup except for git commit/rebase edits); `<Leader>as` sends the visual selection to Claude

LSP servers are managed by Mason and auto-installed: `ruby-lsp`, `typescript-language-server`, `lua-language-server`, `elixir-ls`.

`lazy-lock.json` pins plugin versions — commit it when updating plugins (`:Lazy update` inside nvim).

## Shell (fish)

`fish/config.fish` is the main config. Key aliases: `m` = nvim, `c` = claude, `be` = bundle exec, `gs/ga/gc/gp` = git shortcuts. `h` (`fish/functions/h.fish`) starts herdr with a space for every directory in `~/work`, skipping ones that already have a space.

## Ghostty terminal

Config at `ghostty/config`. Theme: `TokyoNight Night`. Background opacity 0.85, non-blinking block cursor.

## herdr

Agent multiplexer, installed via Homebrew. Config at `herdr/config.toml`: Dracula theme, onboarding off, prefix `ctrl+\` (nvim's `\` leader plus ctrl, since a plain `\` prefix would swallow every `\` typed in panes, including nvim leader mappings). `cmd+shift+left/right` switch herdr tabs (taken over from Ghostty, whose own tabs still switch with `cmd+shift+[`/`]`). `cmd+shift+up/down` step through spaces (Ghostty unbinds its own prompt-jump on those keys so they reach herdr) and `shift+option+up/down` through agents. `cmd+k` clears the focused pane (Ghostty's own `cmd+k` clear is unbound). `cmd+t` opens a new herdr tab right away, without asking for a name (Ghostty's own `cmd+t` new tab is unbound). `cmd+w` closes the active herdr tab (Ghostty's own `cmd+w` close is unbound).

## Run

Run.app (https://github.com/thogg4/run) is the launcher/app-switcher, replacing Raycast. It's not on Homebrew, so `setup.sh` installs it from the bundled `run/Run.dmg`. `run/config` and `run/urls` are tracked and symlinked into `~/.config/run/`; `history` is per-machine runtime state and isn't tracked. It owns the Cmd+Space hotkey (`launcher-hotkey` in `run/config`), which is why `setup.sh` disables macOS's Spotlight Cmd+Space/Cmd+Shift+Space shortcuts.
