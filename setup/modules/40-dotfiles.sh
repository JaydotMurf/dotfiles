#!/usr/bin/env bash
# dotfiles — link the config packages into ~ with GNU Stow.
#
# Real files that would block a link are backed up to
# <file>.pre-dotfiles.<timestamp>, never deleted. Always --no-folding, so
# directories like ~/.local/bin stay real (see README "Why --no-folding").
# @os any
# @group core
# @desc stow zsh vim git tmux into ~ (backs up anything in the way)
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

# Stow packages. Add new top-level config dirs here.
PACKAGES=(zsh vim git tmux)
STAMP=$(date +%Y%m%d-%H%M%S)

# Un-fold directories an earlier bootstrap symlinked wholesale into the repo.
# A folded ~/.local/bin means every installer that drops a binary there
# writes into this (public) repo. Anything git doesn't track is moved out to
# the real directory; tracked files are re-linked by stow.
unfold() {   # $1 = path relative to both $HOME and the zsh package
    local link="$HOME/$1" f rel
    [[ -L "$link" && "$link" -ef "$DOTFILES/zsh/$1" ]] || return 0
    echo "    un-folding ~/$1 (was a symlink into the repo)"
    rm "$link"
    mkdir -p "$link"
    while IFS= read -r f; do
        f="${f%/}"
        rel="${f#"zsh/$1/"}"
        mkdir -p "$(dirname "$link/$rel")"
        mv "$DOTFILES/$f" "$link/$rel"
        echo "      moved out of repo: $rel"
    done < <(git -C "$DOTFILES" ls-files --others --directory -- "zsh/$1")
}

# install.sh used to live in the zsh package, which stowed it to ~/install.sh.
remove_legacy_links() {
    local l="$HOME/install.sh"
    if [[ -L $l && "$(readlink "$l")" == *dotfiles/zsh/install.sh ]]; then
        rm "$l"; echo "    removed legacy link ~/install.sh"
    fi
}

# Clear whatever would block a link. Hand-made absolute symlinks that already
# point at the repo file are dropped so stow can recreate them as links it
# owns; stow refuses to touch absolute symlinks and aborts the whole run.
clear_conflicts() {
    local pkg src target
    for pkg in "${PACKAGES[@]}"; do
        while IFS= read -r -d '' src; do
            target="$HOME/${src#"$DOTFILES/$pkg/"}"
            if [[ -L "$target" && "$target" -ef "$src" && "$(readlink "$target")" == /* ]]; then
                echo "    replacing hand-made absolute symlink $target"
                rm "$target"
            elif [[ -e "$target" && ! -L "$target" && ! "$target" -ef "$src" ]]; then
                echo "    backing up $target -> $target.pre-dotfiles.$STAMP"
                mv "$target" "$target.pre-dotfiles.$STAMP"
            fi
        done < <(find "$DOTFILES/$pkg" -type f ! -name .DS_Store -print0)
    done
}

# -R (restow) makes re-runs prune links to files deleted from the repo.
do_stow() {
    cd "$DOTFILES"
    stow --no-folding --ignore='\.DS_Store' -R -t "$HOME" "${PACKAGES[@]}"
}

main() {
    require_not_root; init_log
    has_cmd stow || die "GNU stow not installed (Linux: packages module; macOS: brew module)."
    unfold .local
    unfold .local/bin
    mkdir -p "$HOME/.local/bin"
    remove_legacy_links
    clear_conflicts
    run_step "Linking ${PACKAGES[*]}" do_stow
}
[[ "${1:-}" =~ ^(-h|--help)$ ]] && { print_usage "$0"; exit 0; }
main "$@"
