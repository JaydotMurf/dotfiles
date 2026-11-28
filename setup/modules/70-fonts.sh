#!/usr/bin/env bash
# fonts — install FiraCode Nerd Font (Powerlevel10k glyphs) and select it in
# the terminal.
#
# The terminal font is only set when the terminal is using the system font
# or a font without Nerd Font glyphs, so a font you picked by hand is kept.
# Override with:  TERMINAL_FONT='FiraCode Nerd Font 14' ./install.sh fonts
# @os any
# @group core
# @desc FiraCode Nerd Font + set it in Ptyxis / GNOME Terminal
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

FONT_FAMILY="FiraCode Nerd Font"
TERMINAL_FONT="${TERMINAL_FONT:-FiraCode Nerd Font Semi-Bold 16}"
FONT_URL="https://github.com/ryanoasis/nerd-fonts/releases/latest/download/FiraCode.tar.xz"
LINUX_FONT_DIR="$HOME/.local/share/fonts/FiraCodeNerdFont"

font_installed() {
    if is_macos; then
        ls "$HOME/Library/Fonts"/FiraCodeNerdFont* >/dev/null 2>&1
    else
        fc-list : family 2>/dev/null | grep "$FONT_FAMILY" >/dev/null
    fi
}

install_font() {
    if is_macos; then
        brew install --cask font-fira-code-nerd-font
    else
        download "$FONT_URL" "$WORK_DIR/font.tar.xz"
        mkdir -p "$LINUX_FONT_DIR"
        tar -xJf "$WORK_DIR/font.tar.xz" -C "$LINUX_FONT_DIR" --wildcards '*.ttf'
        fc-cache -f "$LINUX_FONT_DIR"
    fi
}

# Returns 0 if the font should be (re)set: system font or no Nerd glyphs.
_needs_font() {   # $1 = current use-system-font, $2 = current font
    [[ $1 == true || $2 != *Nerd* ]]
}

set_ptyxis_font() {
    gsettings set org.gnome.Ptyxis use-system-font false
    gsettings set org.gnome.Ptyxis font-name "$TERMINAL_FONT"
}

gnome_terminal_profile_path() {
    local p; p=$(gsettings get org.gnome.Terminal.ProfilesList default | tr -d "'")
    echo "org.gnome.Terminal.Legacy.Profile:/org/gnome/terminal/legacy/profiles:/:$p/"
}
set_gnome_terminal_font() {
    local path; path=$(gnome_terminal_profile_path)
    gsettings set "$path" use-system-font false
    gsettings set "$path" font "$TERMINAL_FONT"
}

has_schema() { gsettings list-schemas 2>/dev/null | grep -x "$1" >/dev/null; }

configure_terminals() {
    if is_macos; then
        skip "macOS: pick \"$FONT_FAMILY\" in iTerm2 > Settings > Profiles > Text"
        return 0
    fi
    if ! has_cmd gsettings || [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
        skip "No desktop session (SSH?); re-run from a terminal on the desktop to set the font"
        return 0
    fi
    local cur sys any=0
    if has_schema org.gnome.Ptyxis; then
        any=1
        sys=$(gsettings get org.gnome.Ptyxis use-system-font)
        cur=$(gsettings get org.gnome.Ptyxis font-name | tr -d "'")
        if _needs_font "$sys" "$cur"; then
            run_step "Setting Ptyxis font to $TERMINAL_FONT" set_ptyxis_font
        else
            skip "Ptyxis already uses $cur"
        fi
    fi
    if has_schema org.gnome.Terminal.ProfilesList; then
        any=1
        local path; path=$(gnome_terminal_profile_path)
        sys=$(gsettings get "$path" use-system-font)
        cur=$(gsettings get "$path" font | tr -d "'")
        if _needs_font "$sys" "$cur"; then
            run_step "Setting GNOME Terminal font to $TERMINAL_FONT" set_gnome_terminal_font
        else
            skip "GNOME Terminal already uses $cur"
        fi
    fi
    (( any )) || skip "No Ptyxis/GNOME Terminal found; set \"$FONT_FAMILY\" in your terminal by hand"
}

main() {
    require_not_root; init_log
    if font_installed; then
        skip "$FONT_FAMILY already installed"
    else
        make_workdir   # here, not inside the step: subshells skip the EXIT cleanup trap
        run_step "Installing $FONT_FAMILY" install_font
    fi
    configure_terminals
}
[[ "${1:-}" =~ ^(-h|--help)$ ]] && { print_usage "$0"; exit 0; }
main "$@"
