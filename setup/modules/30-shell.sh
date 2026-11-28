#!/usr/bin/env bash
# shell — make zsh the login shell (Linux) and fix completion permissions (macOS).
# @os any
# @group core
# @desc zsh login shell; completion dir permissions; clear stale zcompdump
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

set_login_shell() {
    local me zsh_path
    me=$(id -un); zsh_path=$(command -v zsh)
    sudo chsh -s "$zsh_path" "$me"
}

# compaudit only objects to group/world-writable dirs; remove just that bit
# (chmod -R 755 would also mark every completion file executable).
fix_zsh_perms() {
    local d
    for d in /usr/local/share/zsh /opt/homebrew/share/zsh; do
        [[ -d $d ]] || continue
        chmod -R go-w "$d" 2>/dev/null || sudo chmod -R go-w "$d"
    done
}

main() {
    require_not_root; init_log
    if is_linux; then
        has_cmd zsh || die "zsh not installed (run the packages module first)."
        if [[ "$(getent passwd "$(id -un)" | cut -d: -f7)" == "$(command -v zsh)" ]]; then
            skip "zsh is already the login shell"
        else
            sudo_keepalive
            run_step "Setting login shell to zsh" set_login_shell
        fi
    else
        run_step "Fixing zsh completion permissions" fix_zsh_perms
    fi
    run_step "Clearing stale completion cache" rm -f "$HOME"/.zcompdump*
}
[[ "${1:-}" =~ ^(-h|--help)$ ]] && { print_usage "$0"; exit 0; }
main "$@"
