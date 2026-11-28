#!/usr/bin/env bash
# claude — install Claude Code if no `claude` is on PATH.
#
# Runs after the dotfiles module on purpose: the native installer drops its
# launcher in ~/.local/bin, which must be a real directory by then, not a
# link into this repo. macOS uses the Homebrew cask (matches brew/Brewfile);
# Linux uses the official native installer.
# @os any
# @group core
# @desc Claude Code (brew cask on macOS, native installer on Linux)
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

install_claude() {
    if is_macos; then
        brew install --cask claude-code@latest
    else
        curl -fsSL https://claude.ai/install.sh | bash
    fi
}

main() {
    require_not_root; init_log
    export PATH="$HOME/.local/bin:$PATH"
    if has_cmd claude; then
        skip "Claude Code already installed ($(command -v claude))"
        return 0
    fi
    local before; before=$(cksum <"$DOTFILES/zsh/.zshrc")
    run_step "Installing Claude Code" install_claude
    # ~/.zshrc is a symlink into this public repo; an installer's "shell
    # integration" must not end up committed.
    if [[ "$(cksum <"$DOTFILES/zsh/.zshrc")" != "$before" ]]; then
        warn "The Claude Code installer modified the tracked zsh/.zshrc."
        warn "Move what it added into ~/.zsh_modules/claude.zsh, then: git -C $DOTFILES checkout zsh/.zshrc"
    fi
}
[[ "${1:-}" =~ ^(-h|--help)$ ]] && { print_usage "$0"; exit 0; }
main "$@"
