#!/usr/bin/env bash
# packages — Ubuntu system packages from apt.
#
# Homebrew's build prerequisites, plus the things that should come from the
# distro rather than brew: login shell, editor, clipboard, gpg, stow.
# @os linux
# @group core
# @desc apt: build tools, zsh, stow, tmux, vim, clipboard, gpg/pass
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

APT_PACKAGES=(
    build-essential procps curl file git unzip   # Homebrew prerequisites
    zsh stow tmux
    vim                                    # full vim; stock vim-tiny lacks syntax/colorschemes
    gettext-base                           # envsubst, for the templates module
    wl-clipboard xclip                     # Wayland + X11 clipboard (tmux-yank, pass -c)
    gnupg pass
    fontconfig                             # fc-cache, for the fonts module
)

main() {
    require_not_root; require_apt; init_log
    sudo_keepalive
    run_step "apt update" apt_update
    run_step "Installing ${#APT_PACKAGES[@]} packages" apt_install "${APT_PACKAGES[@]}"
}
[[ "${1:-}" =~ ^(-h|--help)$ ]] && { print_usage "$0"; exit 0; }
main "$@"
