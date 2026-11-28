#!/usr/bin/env bash
# apps — install the Linux desktop apps listed in setup/linux/apps.txt.
#
# Usage: 90-apps.sh [--dry-run] [--file <manifest>]
#   --dry-run   show what would be installed, change nothing
#
# Everything is skipped if already installed, so it is safe to re-run after
# adding a line to the manifest.
# @os linux
# @group extra
# @desc desktop apps from setup/linux/apps.txt (apt repos, .debs, snaps, flatpaks)
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/apt-repos.sh"

MANIFEST="$DOTFILES/setup/linux/apps.txt"
DRY_RUN=0

REPOS=() APT_PKGS=() DEBS=() SNAPS=() FLATPAKS=()

parse_manifest() {
    local line kind rest tok n=0
    while IFS= read -r line || [[ -n $line ]]; do
        n=$((n + 1))
        line="${line%%#*}"                          # strip comments
        read -r kind rest <<<"$line" || true
        [[ -n ${kind:-} ]] || continue
        case $kind in
            apt)
                for tok in $rest; do
                    if [[ $tok == repo=* ]]; then REPOS+=("${tok#repo=}")
                    elif ! pkg_installed "$tok"; then APT_PKGS+=("$tok"); fi
                done ;;
            deb)
                read -r tok rest <<<"$rest"
                [[ -n $tok && -n $rest ]] || die "apps.txt:$n: deb needs <package> <url>"
                pkg_installed "$tok" || DEBS+=("$tok $rest") ;;
            snap)
                read -r tok rest <<<"$rest"
                snap list "$tok" >/dev/null 2>&1 || SNAPS+=("$tok${rest:+ $rest}") ;;
            flatpak)
                read -r tok _ <<<"$rest"
                { has_cmd flatpak && flatpak info "$tok" >/dev/null 2>&1; } || FLATPAKS+=("$tok") ;;
            *) die "apps.txt:$n: unknown kind '$kind'" ;;
        esac
    done <"$MANIFEST"
}

install_repos_and_apt() {
    local r
    for r in ${REPOS[@]+"${REPOS[@]}"}; do apt_repo "$r"; done
    apt_update
    apt_install "${APT_PKGS[@]}"
}

install_deb() {   # $1 = package, $2 = url
    download "$2" "$WORK_DIR/$1.deb"
    local got; got=$(dpkg-deb -f "$WORK_DIR/$1.deb" Package)
    [[ $got == "$1" ]] || { echo "expected package '$1', download contains '$got'"; return 1; }
    apt_install "$WORK_DIR/$1.deb"
}

install_flatpaks() {
    if ! has_cmd flatpak; then
        apt_install flatpak gnome-software-plugin-flatpak
    fi
    flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
    flatpak install -y --noninteractive flathub "${FLATPAKS[@]}"
}

docker_group() {
    pkg_installed docker-ce || return 0
    id -nG | tr ' ' '\n' | grep -x docker >/dev/null && return 0
    warn "Membership in the docker group is root-equivalent, but lets you run docker without sudo."
    if confirm "Add $(id -un) to the docker group?"; then
        sudo usermod -aG docker "$(id -un)"
        ok "Added to docker group (log out and back in to apply)"
    fi
}

show_plan() {
    local x
    info "Plan (${MANIFEST/#"$HOME"/\~})"
    (( ${#REPOS[@]} )) && echo "    apt repos (added if missing): ${REPOS[*]}"
    (( ${#APT_PKGS[@]} )) && echo "    apt:     ${APT_PKGS[*]}"
    for x in ${DEBS[@]+"${DEBS[@]}"}; do echo "    deb:     ${x%% *}"; done
    for x in ${SNAPS[@]+"${SNAPS[@]}"}; do echo "    snap:    $x"; done
    (( ${#FLATPAKS[@]} )) && echo "    flatpak: ${FLATPAKS[*]}"
    return 0
}

main() {
    while (($#)); do
        case $1 in
            --dry-run) DRY_RUN=1 ;;
            --file) MANIFEST=$2; shift ;;
            -h|--help) print_usage "$0"; exit 0 ;;
            *) die "Unknown option: $1" ;;
        esac
        shift
    done
    require_not_root; require_apt
    [[ -f $MANIFEST ]] || die "Manifest not found: $MANIFEST"
    parse_manifest

    if (( ${#APT_PKGS[@]} + ${#DEBS[@]} + ${#SNAPS[@]} + ${#FLATPAKS[@]} == 0 )); then
        skip "Everything in the manifest is already installed"
        (( DRY_RUN )) || docker_group
        return 0
    fi
    show_plan
    (( DRY_RUN )) && return 0

    init_log; sudo_keepalive; make_workdir
    if (( ${#APT_PKGS[@]} )); then
        run_step "apt: ${APT_PKGS[*]}" install_repos_and_apt
    elif (( ${#REPOS[@]} )); then
        run_step "Checking apt repos" install_repos_and_apt_noop
    fi
    local x s
    for x in ${DEBS[@]+"${DEBS[@]}"}; do
        run_step "deb: ${x%% *}" install_deb "${x%% *}" "${x#* }"
    done
    for s in ${SNAPS[@]+"${SNAPS[@]}"}; do
        # shellcheck disable=SC2086  # "name --classic" splits on purpose
        run_step "snap: $s" sudo snap install $s
    done
    (( ${#FLATPAKS[@]} )) && run_step "flatpak: ${FLATPAKS[*]}" install_flatpaks
    docker_group
}

# Repos whose packages are all installed: nothing to add, nothing to do.
install_repos_and_apt_noop() { local r; for r in "${REPOS[@]}"; do apt_repo "$r"; done; }

main "$@"
