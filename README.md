# Jerraill's Dotfiles

Personal development environment for macOS and Ubuntu, managed with
[GNU Stow](https://www.gnu.org/software/stow/). One repo, cloned to
`~/dev/dotfiles` on every machine.

## Tech stack

- **Shell:** Zsh with [Zinit](https://github.com/zdharma-continuum/zinit) and [Powerlevel10k](https://github.com/romkatv/powerlevel10k).
- **Terminal:** tmux (prefix `C-a`, TPM plugins, Tokyo Night status bar).
- **CLI:** `fzf`, `zoxide`, `ripgrep`, `bat`, `glow`, `gh`, `uv` — installed via Homebrew on macOS and Linuxbrew on Ubuntu, so versions match everywhere.
- **Editor:** Vim (minimal `.vimrc`), VS Code as `$EDITOR`.

## Bootstrap a new machine

The script needs only `sudo`, network access, and this repo. It is safe to re-run.

```bash
# Ubuntu only: git is not installed on a fresh system
sudo apt update && sudo apt install -y git

git clone https://github.com/JaydotMurf/dotfiles.git ~/dev/dotfiles
~/dev/dotfiles/install.sh                  # core setup
~/dev/dotfiles/install.sh core apps keyd cac   # a full Ubuntu work machine
```

`install.sh` runs modules from `setup/modules/`. Each one skips work that is
already done, and each one is a standalone script you can run directly.

```bash
./install.sh --list           # modules for this OS, with descriptions
./install.sh fonts vscode     # just these
./install.sh all              # core + every extra for this OS
./install.sh cac --check      # flags after a module name go to that module
./install.sh apps --dry-run   # preview the app install
```

| Module | Group | OS | What it does |
|--------|-------|----|--------------|
| `packages` | core | Ubuntu | apt: Homebrew build prerequisites, `zsh`, `stow`, `tmux`, full `vim`, `gettext-base`, `wl-clipboard`/`xclip`, `gnupg`, `pass` |
| `brew` | core | both | Homebrew (Linuxbrew on Ubuntu) + `uv fzf zoxide bat ripgrep glow gh` |
| `shell` | core | both | Ubuntu: zsh as login shell. macOS: fix zsh completion dir permissions |
| `dotfiles` | core | both | Back up anything in the way to `<file>.pre-dotfiles.<timestamp>`, then `stow --no-folding` |
| `claude` | core | both | Claude Code if no `claude` is present (cask on macOS, native installer on Ubuntu) |
| `templates` | core | both | Render `templates/` (e.g. `~/.gemini/config/skills.json`) |
| `fonts` | core | both | FiraCode Nerd Font; set it in Ptyxis / GNOME Terminal unless you already chose a Nerd Font |
| `vscode` | core | both | VS Code (Microsoft apt repo on Ubuntu, cask on macOS) |
| `apps` | extra | Ubuntu | Desktop apps from `setup/linux/apps.txt`, the Ubuntu counterpart to the Brewfile |
| `keyd` | extra | Ubuntu | Mac-style shortcuts: Alt acts as Cmd, Super as Option (`--uninstall` to undo) |
| `cac` | extra | Ubuntu | DoD CAC: Chrome, DoD PKI certs (signature-verified), OpenSC, pcscd; `--check` diagnoses |

Logs go to `~/.local/state/linux-setup/logs/`. A failed step prints its last
20 log lines.

Then, by hand, per machine:

- Open a new terminal (on Ubuntu, log out and back in so the login shell change applies).
- `gh auth login` — git uses `gh` as its HTTPS credential helper.
- `claude` — sign in to Claude Code on first run.
- Create the machine-local files below as needed.

zinit plugins and tmux plugins (TPM) install themselves on first launch.

### Mac-style keyboard on Ubuntu (`keyd`)

The key next to the spacebar works like Cmd: Cmd+C/V/T/W/Q, Cmd+Space for
search, Cmd+Tab to switch apps, Cmd+arrows for line start/end. Super works
like Option (Option+arrows move by word). Physical Ctrl is unchanged, so
Ctrl+C still interrupts in a terminal. In terminals, Cmd+C/V copy and paste
through `keyd-application-mapper`; the module prints the one-time steps. The
full map is in `setup/linux/keyd/default.conf`. If the keyboard ever
misbehaves, press Backspace+Escape+Enter together to stop keyd remapping.

### After pulling changes

```bash
cd ~/dev/dotfiles && ./install.sh dotfiles templates
```

## What gets linked

| Package | Source | Target |
|---------|--------|--------|
| `zsh` | `zsh/.zshrc` | `~/.zshrc` |
| `zsh` | `zsh/.p10k.zsh` | `~/.p10k.zsh` |
| `zsh` | `zsh/.local/bin/{tmux-sessionizer,agent-pane,agent-pane-state}` | `~/.local/bin/…` |
| `vim` | `vim/.vimrc` | `~/.vimrc` |
| `git` | `git/.gitconfig` | `~/.gitconfig` |
| `git` | `git/.gitconfig-openclaw` | `~/.gitconfig-openclaw` |
| `tmux` | `tmux/.tmux.conf` | `~/.tmux.conf` |

Not stowed:

| Path | Purpose |
|------|---------|
| `templates/skills.json.tmpl` | Rendered with `envsubst` to `~/.gemini/config/skills.json` — it needs an absolute path, and `$HOME` differs between macOS and Linux. |
| `brew/Brewfile` | macOS package manifest: `brew bundle --file=brew/Brewfile`. |
| `setup/` | Bootstrap modules (`modules/`), shared shell library (`lib/`), Ubuntu app manifest and keyd config (`linux/`). |
| `docs/cheatsheet.md` | Key-binding and alias reference; view with the `cheat` shell function. |

### Why `--no-folding`

Without it, Stow links a whole directory when the target does not exist yet —
`~/.local/bin` becomes a symlink into this repo, and every tool that installs a
binary there (`uv tool`, `pipx`, vendor CLIs) writes into a public repository.
`--no-folding` links file by file and keeps those directories real.
`install.sh` also repairs machines that were stowed the old way.

## Machine-local files (never tracked)

This repo is public. Anything specific to one machine, one employer, or one
account lives outside it:

| File | Use |
|------|-----|
| `~/.zsh_modules/*.zsh` | Env vars, API tokens, machine- or work-specific aliases and PATH entries. Sourced automatically by `.zshrc`. |
| `~/.gitconfig-work` | Work git identity, loaded only under `~/dev/work/`. |
| `~/.gitconfig-local` | Per-machine git transport overrides. |

Tool installers like to append PATH lines and tokens to `~/.zshrc`, which is a
symlink into this repo. When one does, move what it added into
`~/.zsh_modules/<tool>.zsh` before committing.

## Platform notes

| | macOS | Ubuntu |
|---|---|---|
| Homebrew prefix | `/opt/homebrew` | `/home/linuxbrew/.linuxbrew` |
| System packages | Homebrew | apt (see `setup/modules/10-packages.sh`) |
| App manifest | `brew/Brewfile` | `setup/linux/apps.txt` |
| Clipboard | built in | `wl-clipboard` (Wayland), `xclip` (X11) |
| Login shell | zsh by default | set by `install.sh` |

## Testing

`./test/vm/run.sh` installs into a clean Ubuntu VM (libvirt/KVM), checks every module with `test/verify.sh`, then runs the install again to prove a re-run changes nothing. Set the VM up once with `./test/vm/create.sh`. See `CLAUDE.md` for details.

## Roadmap

Scope, phases, and decisions: [docs/prd/implementation-plan.md](docs/prd/implementation-plan.md).

## License

[MIT](LICENSE)
