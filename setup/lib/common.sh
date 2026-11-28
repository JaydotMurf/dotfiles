# shellcheck shell=bash
# setup/lib/common.sh — shared helpers for install.sh and setup/modules/*.sh.
#
#   source "$DOTFILES/setup/lib/common.sh"
#
# Works on macOS (bash 3.2+) and Linux. Provides: output helpers, a step
# runner that logs to one file per run, sudo keep-alive, prompts, OS checks,
# downloads, and apt helpers.

[[ -n "${_COMMON_SH_LOADED:-}" ]] && return 0
_COMMON_SH_LOADED=1

DOTFILES="${DOTFILES:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
export DOTFILES
OS=$(uname -s)

# ---------- output ----------------------------------------------------------
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'; C_DIM=$'\033[2m'
    C_RED=$'\033[31m'; C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'; C_BLUE=$'\033[34m'
else
    C_RESET=''; C_BOLD=''; C_DIM=''; C_RED=''; C_GREEN=''; C_YELLOW=''; C_BLUE=''
fi

info() { printf '%s==>%s %s\n' "$C_BLUE$C_BOLD" "$C_RESET" "$*"; }
ok()   { printf '%s ✓%s  %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn() { printf '%s !%s  %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2; }
die()  { printf '%s ✗%s  %s\n' "$C_RED" "$C_RESET" "$*" >&2; exit 1; }
skip() { printf '%s -   %s%s\n' "$C_DIM" "$*" "$C_RESET"; }

# Print a script's leading comment block (minus `# @meta` lines) as help.
print_usage() {
    awk 'NR==1{next} /^#/{ if ($0 !~ /^# @/) { sub(/^# ?/, ""); print }; next } {exit}' "$1"
}

# ---------- logging ---------------------------------------------------------
# One log per run under ~/.local/state/linux-setup/logs. Modules started by
# install.sh inherit LOG_FILE, so a whole bootstrap lands in a single log.
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/linux-setup"
LOG_DIR="$STATE_DIR/logs"

init_log() {
    if [[ -n "${LOG_FILE:-}" && -f "$LOG_FILE" ]]; then return 0; fi
    local name=${1:-$(basename "$0" .sh)}
    mkdir -p "$LOG_DIR"
    LOG_FILE="$LOG_DIR/${name}-$(date +%Y%m%d-%H%M%S).log"
    export LOG_FILE
    : >"$LOG_FILE"
    printf '%s# log: %s%s\n' "$C_DIM" "$LOG_FILE" "$C_RESET"
}

# run_step <label> <command...>
# Runs a command (usually a function) in a subshell with `set -e` active and
# all output sent to the log. On failure, shows the tail of the log and exits.
# Because it's a subshell, a step cannot set globals for later steps, and
# must not call make_workdir/add_cleanup (the EXIT trap doesn't run there).
run_step() {
    local label=$1; shift
    printf '    %s ... ' "$label"
    printf '\n===== %s: %s =====\n' "$(basename "$0" .sh)" "$label" >>"$LOG_FILE"
    local rc
    # Not `|| rc=$?`: bash disables errexit inside anything run in a
    # condition context, which would let failing commands slip through.
    set +e
    ( set -e; "$@" ) >>"$LOG_FILE" 2>&1
    rc=$?
    set -e
    if (( rc == 0 )); then
        printf '%sok%s\n' "$C_GREEN" "$C_RESET"
    else
        printf '%sFAILED (exit %d)%s\n' "$C_RED" "$rc" "$C_RESET"
        printf '%s--- last 20 log lines (%s) ---%s\n' "$C_DIM" "$LOG_FILE" "$C_RESET" >&2
        tail -n 20 "$LOG_FILE" >&2
        exit "$rc"
    fi
}

# Like run_step, but the command talks to the terminal directly (installers
# that prompt or draw their own progress). Exit status is still checked.
run_live() {
    local label=$1; shift
    printf '    %s ...\n' "$label"
    printf '\n===== %s: %s (live, not captured) =====\n' "$(basename "$0" .sh)" "$label" >>"$LOG_FILE"
    "$@"
}

# ---------- privileges ------------------------------------------------------
require_not_root() {
    [[ $EUID -ne 0 ]] || die "Run as your normal user, not with sudo (it will prompt when needed)."
}

# Ask for sudo once and keep the timestamp fresh until this script exits.
sudo_keepalive() {
    # Try non-interactively first: with passwordless sudo (CI, the test VM)
    # `sudo -v` still prompts, because Ubuntu's %sudo rule needs a password
    # and -v checks every matching rule.
    sudo -n true 2>/dev/null || sudo -v || die "sudo authentication failed."
    ( while kill -0 "$$" 2>/dev/null; do sudo -n true 2>/dev/null; sleep 50; done ) &
    _SUDO_KEEPALIVE_PID=$!
    add_cleanup 'kill "$_SUDO_KEEPALIVE_PID" 2>/dev/null || true'
}

# ---------- cleanup / temp --------------------------------------------------
_CLEANUP_CMDS=()
add_cleanup() { _CLEANUP_CMDS+=("$1"); }
_run_cleanup() {
    local c
    for c in ${_CLEANUP_CMDS[@]+"${_CLEANUP_CMDS[@]}"}; do eval "$c"; done
}
trap _run_cleanup EXIT

make_workdir() {
    # shellcheck disable=SC2034  # used by the sourcing module
    WORK_DIR=$(mktemp -d)
    add_cleanup 'rm -rf "$WORK_DIR"'
}

# ---------- misc ------------------------------------------------------------
# NOTE: never end a pipeline in `grep -q` here. Under `set -o pipefail`, grep -q
# exits on the first match, the writer dies of SIGPIPE, and the whole test
# reports failure. Use `grep PATTERN >/dev/null` instead.
has_cmd() { command -v "$1" >/dev/null 2>&1; }
is_linux() { [[ $OS == Linux ]]; }
is_macos() { [[ $OS == Darwin ]]; }

# confirm "Question?"  -> 0 for yes. Honors ASSUME_YES=1; "no" when not a tty.
confirm() {
    [[ "${ASSUME_YES:-0}" == 1 ]] && return 0
    [[ -t 0 ]] || return 1
    local reply
    read -r -p "    $1 [y/N] " reply
    [[ $reply =~ ^[Yy]([Ee][Ss])?$ ]]
}

require_linux() { is_linux || die "$(basename "$0") is Linux-only."; }

# Also sets CODENAME (e.g. "resolute") for apt repo recipes.
require_apt() {
    require_linux
    has_cmd apt-get || die "Only apt-based distros (Ubuntu/Debian) are supported."
    # shellcheck disable=SC1091
    . /etc/os-release
    # shellcheck disable=SC2034  # used by apt-repos.sh recipes
    CODENAME="${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}"
}

# download <url> <dest> — HTTPS only, retries, fails on HTTP errors.
download() {
    curl --fail --location --silent --show-error --retry 3 --retry-delay 2 \
         --proto '=https' --tlsv1.2 -o "$2" "$1"
}

# ---------- apt -------------------------------------------------------------
apt_update() { sudo apt-get update -q; }
apt_install() { sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q "$@"; }
pkg_installed() { dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep 'install ok installed' >/dev/null; }
