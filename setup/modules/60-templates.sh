#!/usr/bin/env bash
# templates — render files that need an absolute path ($HOME differs between
# macOS /Users/... and Linux /home/...), so they cannot be stowed.
# @os any
# @group core
# @desc render templates/ (e.g. ~/.gemini/config/skills.json)
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

render_skills() {
    mkdir -p "$HOME/.gemini/config"
    envsubst '${HOME}' <"$DOTFILES/templates/skills.json.tmpl" >"$HOME/.gemini/config/skills.json"
}

main() {
    init_log
    has_cmd envsubst || die "envsubst not installed (Linux: gettext-base; macOS: brew gettext)."
    run_step "Writing ~/.gemini/config/skills.json" render_skills
}
[[ "${1:-}" =~ ^(-h|--help)$ ]] && { print_usage "$0"; exit 0; }
main "$@"
