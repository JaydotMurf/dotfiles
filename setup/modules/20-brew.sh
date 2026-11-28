#!/usr/bin/env bash
# brew — Homebrew (Linuxbrew on Ubuntu) and the core CLI tools.
#
# Same CLI tool versions on every machine. The full macOS app set lives in
# brew/Brewfile; this is the minimum that .zshrc, .tmux.conf, and the
# scripts in this repo call.
# @os any
# @group core
# @desc Homebrew + uv fzf zoxide bat ripgrep glow gh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

BREW_PACKAGES=(uv fzf zoxide bat ripgrep glow gh)
is_macos && BREW_PACKAGES+=(stow gettext tmux)

find_brew() {
    local b
    for b in /opt/homebrew/bin/brew /home/linuxbrew/.linuxbrew/bin/brew /usr/local/bin/brew; do
        [[ -x $b ]] && { echo "$b"; return 0; }
    done
    return 1
}

install_homebrew() {
    # NONINTERACTIVE skips the "Press RETURN" prompt; it relies on the sudo
    # timestamp that sudo_keepalive keeps fresh.
    NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
}

install_packages() {
    eval "$("$(find_brew)" shellenv)"
    local missing=() p
    for p in "${BREW_PACKAGES[@]}"; do
        brew list --formula "$p" >/dev/null 2>&1 || missing+=("$p")
    done
    if (( ${#missing[@]} == 0 )); then echo "all present"; return 0; fi
    brew install "${missing[@]}"
}

main() {
    require_not_root; init_log
    if find_brew >/dev/null; then
        skip "Homebrew already installed ($(find_brew))"
    else
        sudo_keepalive
        run_step "Installing Homebrew" install_homebrew
    fi
    run_step "Installing CLI tools (${BREW_PACKAGES[*]})" install_packages
}
[[ "${1:-}" =~ ^(-h|--help)$ ]] && { print_usage "$0"; exit 0; }
main "$@"
