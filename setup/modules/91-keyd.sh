#!/usr/bin/env bash
# keyd — macOS-style keyboard shortcuts on Linux (Alt = Cmd, Super = Option).
#
# Usage: 91-keyd.sh [--uninstall]
#
# Installs keyd, links setup/linux/keyd/default.conf to /etc/keyd/, and
# sets up keyd-application-mapper so Cmd+C/V copy and paste in terminals.
# The full key map is in setup/linux/keyd/default.conf.
# Escape hatch: Backspace+Escape+Enter together stops keyd remapping.
# @os linux
# @group extra
# @desc Mac-like shortcuts via keyd (Alt->Cmd, Super->Option)
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

SRC_DIR="$DOTFILES/setup/linux/keyd"
SYS_CONF=/etc/keyd/default.conf
APP_CONF="$HOME/.config/keyd/app.conf"
GNOME_STATE="$STATE_DIR/keyd-gnome-previous.txt"

has_desktop() { has_cmd gsettings && [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; }

install_keyd() { apt_install keyd; }

install_config() {
    sudo install -d -m 755 /etc/keyd
    if [[ -e $SYS_CONF ]] && ! cmp -s "$SYS_CONF" "$SRC_DIR/default.conf"; then
        sudo cp "$SYS_CONF" "$SYS_CONF.pre-dotfiles.$(date +%Y%m%d-%H%M%S)"
        echo "backed up existing $SYS_CONF"
    fi
    # A copy, not a symlink: keyd runs as root and reads it at boot, before
    # ~ is necessarily mounted. Re-run this module after editing the repo file.
    sudo install -m 644 "$SRC_DIR/default.conf" "$SYS_CONF"
    sudo systemctl enable --now keyd
    sudo keyd reload
}

# The Super key no longer reaches GNOME as Super (it's Option now), so:
#  - overlay-key off: keyd's own Super taps must not open Activities
#  - toggle-overview on Super+/: what Cmd+Space sends (Ubuntu leaves it unset;
#    Super+S is taken by Quick Settings)
configure_gnome() {
    if [[ ! -f $GNOME_STATE ]]; then
        mkdir -p "$(dirname "$GNOME_STATE")"
        {
            echo "overlay-key=$(gsettings get org.gnome.mutter overlay-key)"
            echo "toggle-overview=$(gsettings get org.gnome.shell.keybindings toggle-overview)"
        } >"$GNOME_STATE"
    fi
    gsettings set org.gnome.mutter overlay-key ''
    gsettings set org.gnome.shell.keybindings toggle-overview "['<Super>slash']"
}

setup_app_mapper() {
    mkdir -p "$(dirname "$APP_CONF")"
    ln -sfn "$SRC_DIR/app.conf" "$APP_CONF"
    if ! id -nG | tr ' ' '\n' | grep -x keyd >/dev/null; then
        sudo usermod -aG keyd "$(id -un)"
        echo "added $(id -un) to the keyd group"
    fi
}

uninstall() {
    info "Removing Mac-like keyboard config"
    sudo_keepalive
    run_step "Removing $SYS_CONF" sudo rm -f "$SYS_CONF"
    run_step "Stopping keyd" sudo systemctl disable --now keyd
    if [[ -f $GNOME_STATE ]] && has_desktop; then
        local ov tg
        ov=$(sed -n 's/^overlay-key=//p' "$GNOME_STATE")
        tg=$(sed -n 's/^toggle-overview=//p' "$GNOME_STATE" | sed 's/^@as //')
        gsettings set org.gnome.mutter overlay-key "${ov//\'/}"
        gsettings set org.gnome.shell.keybindings toggle-overview "$tg"
        rm -f "$GNOME_STATE"
        ok "Restored GNOME Super key settings"
    fi
    [[ -L $APP_CONF ]] && rm -f "$APP_CONF"
    pkill -f keyd-application-mapper 2>/dev/null || true
    ok "Done. (keyd package left installed: sudo apt remove keyd)"
}

main() {
    case "${1:-}" in
        -h|--help) print_usage "$0"; exit 0 ;;
        --uninstall) require_not_root; require_apt; init_log; uninstall; exit 0 ;;
        "") ;;
        *) die "Unknown option: $1" ;;
    esac
    require_not_root; require_apt; init_log
    warn "This remaps Alt/Super system-wide (Alt = Cmd, Super = Option)."
    warn "Undo any time with: $0 --uninstall"
    confirm "Continue?" || { skip "keyd skipped"; return 0; }

    sudo_keepalive
    if pkg_installed keyd; then skip "keyd already installed"; else run_step "Installing keyd" install_keyd; fi
    run_step "Installing /etc/keyd/default.conf" install_config
    if has_desktop; then
        run_step "Adjusting GNOME Super-key bindings" configure_gnome
    else
        skip "No desktop session; re-run from the desktop to adjust GNOME bindings"
    fi
    run_step "Linking per-app config (terminals)" setup_app_mapper

    ok "Keyboard remapped. Try Alt+C / Alt+V now."
    if has_cmd keyd-application-mapper; then
        echo "    To finish terminal copy/paste: log out and back in (keyd group), then run"
        echo "    'keyd-application-mapper' once. It installs a GNOME extension; log out/in again."
    else
        warn "keyd-application-mapper isn't in this keyd package; terminal Cmd+C/V will act as Ctrl+C/V."
    fi
}
main "$@"
