#!/usr/bin/env bash
# vscode — install Visual Studio Code.
#
# .zshrc sets EDITOR='code --wait', so without this `git commit` has no
# editor on a fresh machine. Linux uses Microsoft's signed apt repo (updates
# arrive with apt upgrade); macOS uses the Homebrew cask from brew/Brewfile.
# Settings and extensions: turn on Settings Sync inside VS Code.
# @os any
# @group core
# @desc VS Code (Microsoft apt repo on Linux, brew cask on macOS)
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/apt-repos.sh"

installed() {
    has_cmd code || [[ -d "/Applications/Visual Studio Code.app" ]]
}

install_linux() {
    apt_repo vscode
    apt_update
    apt_install code
}

main() {
    require_not_root; init_log
    if installed; then
        skip "VS Code already installed"
        return 0
    fi
    if is_macos; then
        run_step "Installing VS Code (brew cask)" brew install --cask visual-studio-code
    else
        require_apt
        sudo_keepalive
        run_step "Installing VS Code (Microsoft apt repo)" install_linux
    fi
}
[[ "${1:-}" =~ ^(-h|--help)$ ]] && { print_usage "$0"; exit 0; }
main "$@"
