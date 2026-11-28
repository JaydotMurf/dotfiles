#!/usr/bin/env bash
# Bootstrap a machine from this repo. Safe to re-run.
#
# Usage:
#   ./install.sh                  core modules for this OS
#   ./install.sh core cac keyd    core + extras
#   ./install.sh all              core + every extra for this OS
#   ./install.sh fonts vscode     only the named modules
#   ./install.sh cac --check      flags after a module name go to that module
#   ./install.sh --list           show modules
#
# Options: -y/--yes (answer yes to prompts), -l/--list, -h/--help
#
# Works on macOS and on a bare Ubuntu install. The only prerequisites are
# sudo, network access, and this repo cloned to ~/dev/dotfiles. Each module
# is a standalone script in setup/modules/ and can also be run directly.
set -euo pipefail

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export DOTFILES
source "$DOTFILES/setup/lib/common.sh"
MODULE_DIR="$DOTFILES/setup/modules"

# meta <file> <key>  — read a `# @key value` header line
meta() { sed -n "s/^# @$2 //p" "$1" | head -n1; }
mod_name() { basename "$1" .sh | sed 's/^[0-9]*-//'; }
os_ok() {
    case $(meta "$1" os) in
        any) return 0 ;;
        linux) is_linux ;;
        macos) is_macos ;;
        *) return 1 ;;
    esac
}
mod_file() { ls "$MODULE_DIR"/[0-9]*-"$1".sh 2>/dev/null | head -n1; }

list_modules() {
    local f g
    printf '%-10s %-6s %-6s %s\n' MODULE GROUP OS DESCRIPTION
    for f in "$MODULE_DIR"/[0-9]*.sh; do
        g=$(meta "$f" group)
        if os_ok "$f"; then
            printf '%-10s %-6s %-6s %s\n' "$(mod_name "$f")" "$g" "$(meta "$f" os)" "$(meta "$f" desc)"
        else
            printf '%s%-10s %-6s %-6s %s (not for %s)%s\n' "$C_DIM" "$(mod_name "$f")" "$g" "$(meta "$f" os)" "$(meta "$f" desc)" "$OS" "$C_RESET"
        fi
    done
}

# Expand "core"/"all" and validate names. Prints one module file per line.
resolve() {
    local want=$1 f
    case $want in
        core|all)
            for f in "$MODULE_DIR"/[0-9]*.sh; do
                os_ok "$f" || continue
                if [[ $want == all || $(meta "$f" group) == core ]]; then echo "$f"; fi
            done ;;
        *)
            f=$(mod_file "$want")
            [[ -n $f ]] || die "Unknown module '$want' (see ./install.sh --list)"
            os_ok "$f" || die "Module '$want' is $(meta "$f" os)-only"
            echo "$f" ;;
    esac
}

main() {
    local -a selected=() args_for=()
    local tok f i out
    # Parse: module names, with any following -flags attached to the module.
    while (($#)); do
        tok=$1; shift
        case $tok in
            -h|--help) print_usage "$0"; exit 0 ;;
            -l|--list) list_modules; exit 0 ;;
            -y|--yes)  export ASSUME_YES=1 ;;
            -*)
                (( ${#selected[@]} )) || die "Option '$tok' must follow a module name (or is unknown)."
                i=$(( ${#selected[@]} - 1 ))
                args_for[$i]="${args_for[$i]:-} $tok" ;;
            *)
                # Command substitution, not `< <(resolve ...)`: a `die` inside a
                # process substitution only exits that subshell, so a typo'd
                # module name would silently fall through to the full core run.
                out=$(resolve "$tok") || exit 1
                while IFS= read -r f; do
                    selected+=("$f"); args_for+=("")
                done <<<"$out" ;;
        esac
    done
    if (( ${#selected[@]} == 0 )); then
        out=$(resolve core) || exit 1
        while IFS= read -r f; do selected+=("$f"); args_for+=(""); done <<<"$out"
    fi

    require_not_root
    [[ -d "$DOTFILES/zsh" ]] || die "dotfiles repo not found at $DOTFILES."

    # Drop duplicates (e.g. "core vscode"), keep first occurrence's order.
    local -a files=() fargs=()
    local seen=" "
    for i in "${!selected[@]}"; do
        f=${selected[$i]}
        [[ $seen == *" $f "* ]] && continue
        seen+="$f "; files+=("$f"); fargs+=("${args_for[$i]}")
    done

    init_log install
    info "Bootstrapping $(uname -sm) from $DOTFILES"
    local names=() n=0 total=${#files[@]}
    for f in "${files[@]}"; do names+=("$(mod_name "$f")"); done
    echo "    modules: ${names[*]}"
    # Ask for sudo up front so prompts don't appear mid-run. Linux always
    # needs it (apt); on macOS only Homebrew's first install does.
    # Skipped when every module is only checking/previewing (cac --check, apps --dry-run).
    local read_only=1
    for i in "${!fargs[@]}"; do
        [[ ${fargs[$i]} =~ (--check|--dry-run|--help|-h) ]] || read_only=0
    done
    if is_linux && (( ! read_only )); then sudo_keepalive; fi

    for i in "${!files[@]}"; do
        f=${files[$i]}; n=$((n + 1))
        echo
        info "[$n/$total] $(mod_name "$f") — $(meta "$f" desc)"
        # shellcheck disable=SC2086  # module args split on purpose
        bash "$f" ${fargs[$i]} || die "Module '$(mod_name "$f")' failed. Log: $LOG_FILE"
    done

    echo
    ok "Done: ${names[*]}"
    (( read_only )) && return 0
    cat <<EOF

Next steps (manual, per machine):
  • Open a new terminal (Linux: log out and back in for the zsh login shell / new groups).
  • gh auth login                   — HTTPS GitHub auth for git
  • claude                          — sign in to Claude Code on first run
  • ~/.zsh_modules/*.zsh            — machine-local env vars, secrets, aliases
  • ~/.gitconfig-work, ~/.gitconfig-local — machine-local git identity/transport (see CLAUDE.md)
  • Extras not run? See: ./install.sh --list
EOF
}

main "$@"
