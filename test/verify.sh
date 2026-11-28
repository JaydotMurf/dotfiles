#!/usr/bin/env bash
# Check that install.sh modules did their job. Read-only.
#
# Usage: test/verify.sh [module|core|all...]   default: core
#   core = the core modules for this OS; all = every module for this OS
#
# Prints PASS/FAIL per check and exits non-zero if anything failed.
# Works over a plain non-interactive SSH session, so it never relies on
# ~/.zshrc having set PATH.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../setup/lib/common.sh"

MODULE_DIR=$DOTFILES/setup/modules
FAILED=0

pass() { printf '  %sPASS%s  %s\n' "$C_GREEN" "$C_RESET" "$*"; }
fail() { printf '  %sFAIL%s  %s\n' "$C_RED" "$C_RESET" "$*"; FAILED=$((FAILED + 1)); }
check() {   # check <description> <command...>
    local desc=$1; shift
    if "$@" >/dev/null 2>&1; then pass "$desc"; else fail "$desc"; fi
}

meta() { sed -n "s/^# @$2 //p" "$1" | head -n1; }
module_file() { local f; for f in "$MODULE_DIR"/[0-9]*-"$1".sh; do [[ -f $f ]] && echo "$f"; done; }

# Read an array literal (NAME=( ... )) out of a module, so the list lives in
# one place.
module_array() {
    local file
    file=$(module_file "$1")
    # Strip comments first (they may contain parentheses), then print from
    # NAME=( up to the line that closes it, which can be the same line.
    awk -v n="$2" '
        { sub(/(^|[ \t])#.*/, "") }
        !f && index($0, n "=(") == 1 { f = 1; sub(/^[^(]*\(/, "") }
        f { if (sub(/\).*/, "")) { print; exit } print }
    ' "$file" | tr '\n' ' '
}

find_brew() {
    local b
    for b in /opt/homebrew/bin/brew /home/linuxbrew/.linuxbrew/bin/brew /usr/local/bin/brew; do
        if [[ -x $b ]]; then echo "$b"; return 0; fi
    done
    return 1
}

# ---------- one function per module ----------------------------------------

verify_packages() {
    local p
    for p in $(module_array packages APT_PACKAGES); do
        check "apt: $p" pkg_installed "$p"
    done
}

verify_brew() {
    local brew p installed
    if ! brew=$(find_brew); then fail "brew is installed"; return; fi
    pass "brew is installed ($brew)"
    installed=$("$brew" list --formula -1 2>/dev/null)
    for p in $(module_array brew BREW_PACKAGES); do
        check "brew: $p" grep -x "$p" <<<"$installed"
    done
}

verify_shell() {
    local sh
    if is_macos; then
        sh=$(dscl . -read "/Users/$(id -un)" UserShell | awk '{ print $2 }')
    else
        sh=$(getent passwd "$(id -un)" | cut -d: -f7)
    fi
    check "login shell is zsh ($sh)" [ "${sh##*/}" = zsh ]
}

verify_dotfiles() {
    local pkg rel target src bad
    for pkg in $(module_array dotfiles PACKAGES); do
        if [[ ! -d $DOTFILES/$pkg ]]; then fail "$pkg: package directory exists"; continue; fi
        bad=0
        while IFS= read -r rel; do
            target=$HOME/$rel src=$DOTFILES/$pkg/$rel
            if [[ ! -L $target || $(readlink -f "$target") != "$(readlink -f "$src")" ]]; then
                fail "$pkg: ~/$rel links into the repo"; bad=1
            fi
        done < <(cd "$DOTFILES/$pkg" && repo_files)
        (( bad )) || pass "$pkg: every file is linked"
    done
    # --no-folding: these must be real directories, never links into the repo.
    check "\~/.local/bin is a real directory" test -d "$HOME/.local/bin" -a ! -L "$HOME/.local/bin"
}

# Files stow manages: tracked files when this is a git checkout, else all files.
repo_files() {
    if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        git ls-files
    else
        find . -type f ! -name .DS_Store | sed 's|^\./||'
    fi
}

verify_claude() {
    local c
    for c in "$HOME/.local/bin/claude" /opt/homebrew/bin/claude; do
        if [[ -x $c ]]; then check "claude runs ($c)" "$c" --version; return; fi
    done
    fail "claude is installed"
}

verify_templates() {
    local f=$HOME/.gemini/config/skills.json
    check "skills.json exists" test -s "$f"
    check "skills.json has no unrendered \${...}" bash -c "! grep -F '\${' \"\$1\"" _ "$f"
    check "skills.json uses this \$HOME" grep -F "$HOME/" "$f"
}

verify_fonts() {
    if is_macos; then
        check "FiraCode Nerd Font in ~/Library/Fonts" bash -c 'ls "$HOME/Library/Fonts"/FiraCodeNerdFont* >/dev/null 2>&1'
    else
        check "FiraCode Nerd Font known to fontconfig" bash -c 'fc-list : family | grep "FiraCode Nerd Font" >/dev/null'
    fi
}

verify_vscode() {
    if is_macos; then
        check "VS Code installed" test -d "/Applications/Visual Studio Code.app"
    else
        check "VS Code installed" pkg_installed code
    fi
}

verify_apps() {
    check "nothing pending in apps.txt" bash -c \
        "bash '$MODULE_DIR/90-apps.sh' --dry-run | grep 'already installed' >/dev/null"
}

verify_keyd() {
    check "keyd service active" systemctl is-active --quiet keyd
    check "/etc/keyd/default.conf matches the repo" cmp -s /etc/keyd/default.conf "$DOTFILES/setup/linux/keyd/default.conf"
    check "\~/.config/keyd/app.conf links into the repo" \
        test "$(readlink -f "$HOME/.config/keyd/app.conf")" = "$(readlink -f "$DOTFILES/setup/linux/keyd/app.conf")"
}

verify_cac() {
    check "cac --check passes" bash "$MODULE_DIR/92-cac.sh" --check
}

# ---------- main -----------------------------------------------------------

os_ok() {
    case $(meta "$1" os) in
        any) return 0 ;; linux) is_linux ;; macos) is_macos ;; *) return 1 ;;
    esac
}

default_modules() {
    local f
    for f in "$MODULE_DIR"/[0-9]*.sh; do
        os_ok "$f" || continue
        if [[ ${1:-} == all || $(meta "$f" group) == core ]]; then
            basename "$f" .sh | sed 's/^[0-9]*-//'
        fi
    done
}

main() {
    case "${1:-}" in -h|--help) print_usage "$0"; exit 0 ;; esac
    local mods="" m
    (( $# )) || set -- core
    # Same names as install.sh: modules, or the core/all aliases.
    for m in "$@"; do
        case $m in
            core|all) mods="$mods $(default_modules "$m" | tr '\n' ' ')" ;;
            *) mods="$mods $m" ;;
        esac
    done
    for m in $mods; do
        if ! declare -F "verify_$m" >/dev/null; then
            fail "$m: no checks defined in $(basename "$0")"; continue
        fi
        info "$m"
        "verify_$m"
    done
    echo
    if (( FAILED )); then
        printf '%s%d check(s) failed%s\n' "$C_RED" "$FAILED" "$C_RESET"; exit 1
    fi
    ok "All checks passed"
}
main "$@"
