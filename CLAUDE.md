# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What This Repo Is

Personal dotfiles managed with [GNU Stow](https://www.gnu.org/software/stow/). Stow creates symlinks from each subdirectory into `~`, so `stow zsh` symlinks `zsh/.zshrc` → `~/.zshrc`, etc. The repo lives at `~/dev/dotfiles`.

## Key Commands

```bash
# Bootstrap: core modules for this OS. Safe to re-run.
./install.sh
./install.sh --list                  # modules, groups (core/extra), OS
./install.sh core apps keyd cac      # + Ubuntu extras
./install.sh cac --check             # flags after a module name go to that module
bash setup/modules/70-fonts.sh       # any module also runs standalone

# Restow after pulling changes (run from ~/dev/dotfiles). Always --no-folding.
stow --no-folding -R -t ~ zsh vim git tmux
stow -D -t ~ zsh   # unstow (remove symlinks)

# Reload Zsh config after changes
source ~/.zshrc   # or: sz (alias)

# Dump currently installed Homebrew packages
brew bundle dump --force --file=brew/Brewfile

# Restore Homebrew packages from Brewfile
brew bundle --file=brew/Brewfile
```

## Repository Structure

| Directory | Stowed to | Contents |
|-----------|-----------|----------|
| `zsh/`    | `~`       | `.zshrc`, `.p10k.zsh`, `.local/bin/{tmux-sessionizer,agent-pane,agent-pane-state}` |
| `git/`    | `~`       | `.gitconfig`, `.gitconfig-openclaw` |
| `vim/`    | `~`       | `.vimrc` |
| `tmux/`   | `~`       | `.tmux.conf` |
| `install.sh` | not stowed | Bootstrap entry point; runs `setup/modules/*.sh` |
| `setup/`  | not stowed | `modules/NN-<name>.sh` (one per setup task), `lib/common.sh` (output, `run_step`, sudo keep-alive, apt helpers), `lib/apt-repos.sh` (vendor apt repo recipes), `linux/apps.txt` (Ubuntu app manifest), `linux/keyd/` (Mac-style keymap) |
| `templates/` | not stowed | `skills.json.tmpl` — rendered by the `templates` module via `envsubst` to `~/.gemini/config/skills.json` (Antigravity skills registry; needs an absolute path, so it cannot be stowed) |
| `brew/`   | not stowed | `Brewfile` — macOS package manifest |
| `docs/`   | not stowed | `cheatsheet.md` and troubleshooting notes |
| `test/`   | not stowed | `verify.sh` (read-only post-install checks, one `verify_<module>` each), `vm/` (libvirt test VM: `create.sh`, `run.sh`) |

## Architecture Notes

**Zsh plugin manager**: Zinit (not Oh-My-Zsh). Plugins are loaded in `.zshrc` in a specific order: Powerlevel10k instant prompt must come first, then `compinit`, then plugins, then `cdreplay -q` to replay completions.

**Machine-local overrides**: `.zshrc` has a modular loader that sources `~/.zsh_modules/*.zsh`. Any machine-specific config (env vars, secrets, work-specific aliases) goes there rather than in the tracked `.zshrc`.

**This repo is public, and `~/.zshrc` is a symlink into it.** Tool installers (SDKMAN, vendor CLIs) append PATH lines — and sometimes tokens — straight to the tracked file. Before any commit, check `git diff zsh/.zshrc` for installer-added lines and move them to `~/.zsh_modules/<tool>.zsh`. Never commit a hardcoded `/Users/...` or `/home/...` path, a token, or an employer-specific alias.

**Stow is always run with `--no-folding`.** Folding made `~/.local/bin` a symlink to `zsh/.local/bin`, so `uv tool`, `pipx`, and vendor installers wrote binaries into the repo. `install.sh` un-folds machines stowed the old way (moving untracked files out to the real `~/.local/bin`), and `.gitignore` allowlists only the scripts this repo owns under `zsh/.local/bin/` — a new script there needs a matching `!` line.

**Git identity switching**: Default identity is personal (`Jerraill D. Murphy <80340739+JaydotMurf@users.noreply.github.com>`). The work identity lives in `~/.gitconfig-work` — machine-local and untracked, like `~/.zsh_modules` — and is loaded automatically via `includeIf "gitdir:~/dev/work/"`. The OpenClaw identity (`jerraill.openclaw@gmail.com`) loads via `includeIf "gitdir:~/dev/personal/openclaw/"`. No manual switching needed. Personal-by-default is deliberate: side-project repos must never be authored under the work identity (clean-room separation). On a new machine, recreate `~/.gitconfig-work` by hand with the work `[user]` block; it is intentionally not in this repo.

**Machine-local git overrides**: `.gitconfig` also includes `~/.gitconfig-local` (untracked; git skips it silently where absent). Use it for per-machine transport quirks. Current use: on machines where agent shells can't sign with the passphrase-protected SSH key, add

```ini
[url "https://github.com/JaydotMurf/"]
	insteadOf = git@github.com:JaydotMurf/
```

so personal-account remotes authenticate via the gh credential helper (requires `gh auth login`). Scoped to `JaydotMurf/` on purpose — work and OpenClaw-account remotes must keep their own transport/identity.

**Git credential helper**: `.gitconfig` calls `gh auth git-credential` through a small shell function that probes `/opt/homebrew/bin`, `/home/linuxbrew/.linuxbrew/bin`, and `/usr/bin` before falling back to `PATH`. Do not run `gh auth setup-git` — it rewrites the tracked file with an absolute path that only works on the machine it ran on.

**Cross-platform**: modules declare `# @os linux|macos|any`, and `install.sh` runs only the ones for the current OS. It bootstraps a bare Ubuntu install. On Linux, apt provides the system layer (Homebrew build prerequisites, `zsh`, `stow`, `tmux`, full `vim`, `gettext-base`, `wl-clipboard`/`xclip`, `gnupg`, `pass`) and the script sets zsh as the login shell; the CLI tools (`uv`, `fzf`, `zoxide`, `bat`, `ripgrep`, `glow`, `gh`) come from Linuxbrew so versions match the Macs. Claude Code is installed after stowing, and only when no `claude` exists: the `claude-code@latest` cask on macOS, the native installer (`curl -fsSL https://claude.ai/install.sh | bash`, lands in `~/.local/bin`) on Linux; the script warns if that installer touched the tracked `.zshrc`. Zsh permission fixes are macOS-only. In `.zshrc`, anything OS- or tool-dependent is guarded (`[[ -x ... ]]` / `command -v`) so a machine missing a tool still gets a clean shell; `ls` color flags branch on `$OSTYPE` because GNU `ls -G` means "hide group", not color.

Before linking, the `dotfiles` module backs up any real file that would block a link to `<file>.pre-dotfiles.<timestamp>` and replaces hand-made absolute symlinks (stow refuses to adopt those and aborts).

## Cheat Sheet

`docs/cheatsheet.md` covers tmux, zsh, git, and vim. Rendered in the terminal via the `cheat` function (defined in `.zshrc`, requires `glow`):

```bash
cheat          # full sheet
cheat tmux     # tmux section only
cheat git      # git section only
```

## Tmux

Prefix is `C-a`. Plugin manager is TPM — auto-bootstraps on first `tmux` launch (clones TPM, installs all plugins). Plugins: `tmux-sensible`, `vim-tmux-navigator`, `tmux-yank`, `tmux-resurrect`, `tmux-continuum`. Sessions auto-save every 10 min and restore on server restart. Status bar uses Tokyo Night palette.

**tmux-sessionizer** (`~/.local/bin/tmux-sessionizer`, stowed from `zsh/.local/bin/`) — fuzzy-finds `~/dev/**` project dirs via fzf and creates/switches tmux sessions. Bound to `C-a C-f` as a floating popup. Each project gets a session named after its directory basename.

Key bindings quick ref: `C-a -` / `C-a |` split panes, `C-a h/j/k/l` navigate panes, `C-h/j/k/l` navigate without prefix (vim-tmux-navigator), `C-a C-l` clear screen, `C-a r` reload config, `C-a Enter` enter copy mode.

```bash
# Install TPM plugins manually (after adding a new plugin to .tmux.conf)
~/.tmux/plugins/tpm/bin/install_plugins

# Reload config from outside tmux
tmux source ~/.tmux.conf
```

## Adding New Config

1. Create a new subdirectory matching the file structure relative to `~` (e.g., `newapp/.config/newapp/config`).
2. Run `stow --no-folding -t ~ newapp` from `~/dev/dotfiles`.
3. Add the new stow target to the `PACKAGES` array in `setup/modules/40-dotfiles.sh` so it's included in future bootstraps.
4. If the file needs an absolute path (`$HOME` differs between macOS and Linux), do not stow it — add a `templates/<file>.tmpl` and an `envsubst` step in `setup/modules/60-templates.sh` instead.

## Adding a Setup Module

Copy an existing module in `setup/modules/` and keep its shape:

- Name it `NN-<name>.sh`; `NN` sets run order, `<name>` is what `./install.sh <name>` matches.
- Header: a comment block (shown by `--help`) plus `# @os linux|macos|any`, `# @group core|extra`, `# @desc <one line>`. Core modules run by default; extras only when named.
- `set -euo pipefail`, source `../lib/common.sh`, call `require_not_root` and `init_log`, wrap each action in `run_step "<label>" <function>`, and skip with `skip "..."` when the work is already done. Re-running must be safe.
- Third-party apt repos go in `setup/lib/apt-repos.sh`, reusing the vendor's file name and keyring path (apt refuses duplicate repos with different `Signed-By`).
- Add a `verify_<name>` function to `test/verify.sh` that checks the module's result without changing anything. `verify.sh` reports a module with no checks as a failure.

Pitfalls (each one has bitten this repo):

- `run_step` runs its command in a `set -e` subshell. A step cannot set globals for later steps, and must not call `make_workdir`/`add_cleanup` (subshells skip the EXIT trap); do those in `main`.
- Never end a pipeline in `grep -q` (`cmd | grep -q x`). Under `pipefail`, grep exits on the first match, the writer gets SIGPIPE, and the test reports *false*. Use `grep x >/dev/null`.
- Don't `die` inside `< <(...)` process substitution; it exits only that subshell. Capture with `out=$(fn) || exit 1`.
- Don't end a function with `[[ cond ]] && cmd`; when the condition is false, the function returns failure. Use `if`.
- `sudo -v` prompts even under passwordless sudo on Ubuntu (the `%sudo` rule needs a password). Use `sudo_keepalive`, which tries `sudo -n true` first.

## Testing

```bash
./test/verify.sh [module|core|all]   # read-only checks on the current machine
./test/vm/run.sh [module...]         # clean VM: revert, install, verify, re-run, compare
./test/vm/run.sh --keep keyd         # leave the VM up to inspect
```

`run.sh` reverts the libvirt VM `dotfiles-test` to its `fresh` snapshot, copies the working tree (uncommitted changes included) to `~/dev/dotfiles` in the VM, runs `./install.sh -y`, runs `verify.sh`, then runs `install.sh` a second time and fails if packages, `$HOME` links, apt sources or the login shell changed. Results land in `~/.local/state/linux-setup/test-vm/runs/<timestamp>/`. Build the VM once with `test/vm/create.sh` (manual Ubuntu install as user `tester`, then `--finalize`). Run the VM test before opening a PR that touches a module.
