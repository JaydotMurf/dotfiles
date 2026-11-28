#!/usr/bin/env bash
# Run install.sh in a clean VM and check the result.
#
# Usage: test/vm/run.sh [--keep] [--once] [module...]   default modules: core
#
#   1. reverts the VM to the 'fresh' snapshot and boots it
#   2. copies this working tree (tracked + untracked, not ignored) to ~/dev/dotfiles
#   3. runs ./install.sh -y <modules>, then test/verify.sh <modules>
#   4. runs install.sh again and fails if the second run changed anything
#   5. saves the logs on the host and shuts the VM down
#
#   --keep   leave the VM running afterwards (ssh in to poke around)
#   --once   skip the second run
#
# Results: ~/.local/state/linux-setup/test-vm/runs/<timestamp>/
# Set up the VM first with test/vm/create.sh.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/vm-lib.sh"

KEEP=0 TWICE=1 MODULES=()
while (( $# )); do
    case $1 in
        -h|--help) print_usage "$0"; exit 0 ;;
        --keep) KEEP=1 ;;
        --once) TWICE=0 ;;
        -*) die "Unknown option: $1 (see --help)" ;;
        *) MODULES+=("$1") ;;
    esac
    shift
done
(( ${#MODULES[@]} )) || MODULES=(core)

RUN_DIR=$VM_STATE_DIR/runs/$(date +%Y%m%d-%H%M%S)
# shellcheck disable=SC2088  # expanded by the VM's shell, not here
REMOTE_REPO='~/dev/dotfiles'

# What a re-run must leave alone: installed packages and versions, the shape
# of $HOME (paths, types, link targets; not timestamps), apt sources and the
# login shell. Caches, logs and shell history are expected to change. Runs
# under bash: after the first run the login shell is zsh.
# shellcheck disable=SC2016  # expanded in the VM
FINGERPRINT='
    dpkg-query -W -f "\${Package} \${Version}\n"
    for b in /home/linuxbrew/.linuxbrew/bin/brew; do [ -x $b ] && $b list --versions; done
    snap list 2>/dev/null | awk "{ print \$1, \$2 }"
    cd ~ && find . -xdev \( -path ./.cache -o -path ./.local/state -o -path ./snap \
        -o -path ./.local/share/zinit -o -path ./.npm -o -name "*.pre-dotfiles.*" \
        -o -path ./.zsh_history -o -path ./.zcompdump\* -o -path ./.gnupg \) -prune \
        -o -printf "%y %p %l\n" | sort
    sha256sum /etc/apt/sources.list.d/* /etc/apt/keyrings/* /usr/share/keyrings/* 2>/dev/null
    getent passwd "$(id -un)" | cut -d: -f7
'

revert_and_boot() {
    virsh snapshot-info "$VM_NAME" "$SNAPSHOT" >/dev/null 2>&1 ||
        die "No '$SNAPSHOT' snapshot. Build the VM with test/vm/create.sh first."
    [[ $(vm_state) == "shut off" ]] || virsh destroy "$VM_NAME" >/dev/null
    virsh snapshot-revert "$VM_NAME" "$SNAPSHOT" >/dev/null
    virsh start "$VM_NAME" >/dev/null
}

copy_tree() {
    local ip=$1
    vm_ssh "$ip" "rm -rf $REMOTE_REPO && mkdir -p $REMOTE_REPO"
    (cd "$DOTFILES" && git ls-files -co --exclude-standard -z |
        tar --null -T - -cf -) | vm_ssh "$ip" "tar -xf - -C $REMOTE_REPO"
}

# remote_install <ip> <label>: install.sh's output goes to $RUN_DIR/<label>.out.
remote_install() {
    local ip=$1 label=$2 start rc
    start=$(date +%s)
    set +e
    vm_ssh "$ip" "cd $REMOTE_REPO && ./install.sh -y ${MODULES[*]}" >"$RUN_DIR/$label.out" 2>&1
    rc=$?
    set -e
    echo "$(( $(date +%s) - start ))" >"$RUN_DIR/$label.seconds"
    return "$rc"
}

fetch_logs() {
    local ip=$1
    mkdir -p "$RUN_DIR/vm-logs"
    vm_ssh "$ip" 'tar -cf - -C ~/.local/state/linux-setup logs 2>/dev/null' |
        tar -xf - -C "$RUN_DIR/vm-logs" 2>/dev/null || true
}

main() {
    require_libvirt
    mkdir -p "$RUN_DIR"
    LOG_FILE=$RUN_DIR/run.log; : >"$LOG_FILE"; export LOG_FILE
    printf '%s# results: %s%s\n' "$C_DIM" "$RUN_DIR" "$C_RESET"
    info "Testing: ${MODULES[*]}"

    run_step "Reverting $VM_NAME to '$SNAPSHOT' and booting" revert_and_boot
    printf '    Waiting for SSH ... '
    local ip
    ip=$(wait_for_ssh 240) || { echo; die "VM didn't come up on SSH within 240s"; }
    printf '%s%s%s\n' "$C_GREEN" "$ip" "$C_RESET"
    if (( ! KEEP )); then add_cleanup 'vm_shutdown >/dev/null 2>&1 || true'; fi

    run_step "Copying the working tree" copy_tree "$ip"

    local result=0
    printf '    install.sh %s (first run) ... ' "${MODULES[*]}"
    if remote_install "$ip" first; then
        printf '%sok%s (%ss)\n' "$C_GREEN" "$C_RESET" "$(cat "$RUN_DIR/first.seconds")"
    else
        printf '%sFAILED%s\n' "$C_RED" "$C_RESET"
        tail -n 25 "$RUN_DIR/first.out" >&2
        fetch_logs "$ip"
        die "First run failed. Full output: $RUN_DIR/first.out"
    fi

    info "verify.sh"
    vm_ssh "$ip" "cd $REMOTE_REPO && ./test/verify.sh ${MODULES[*]}" | tee "$RUN_DIR/verify.out" || result=1

    if (( TWICE )); then
        vm_ssh "$ip" bash -s <<<"$FINGERPRINT" >"$RUN_DIR/state-1.txt" 2>/dev/null || true
        printf '    install.sh %s (second run) ... ' "${MODULES[*]}"
        if remote_install "$ip" second; then
            printf '%sok%s (%ss)\n' "$C_GREEN" "$C_RESET" "$(cat "$RUN_DIR/second.seconds")"
        else
            printf '%sFAILED%s\n' "$C_RED" "$C_RESET"; result=1
        fi
        vm_ssh "$ip" bash -s <<<"$FINGERPRINT" >"$RUN_DIR/state-2.txt" 2>/dev/null || true
        if diff -u "$RUN_DIR/state-1.txt" "$RUN_DIR/state-2.txt" >"$RUN_DIR/rerun.diff"; then
            ok "Second run changed nothing"
        else
            warn "Second run changed the system:"; head -n 30 "$RUN_DIR/rerun.diff" >&2
            result=1
        fi
    fi

    fetch_logs "$ip"
    if (( KEEP )); then
        info "VM left running: ssh -i $SSH_KEY -o UserKnownHostsFile=$KNOWN_HOSTS $VM_USER@$ip"
    fi
    echo
    if (( result )); then die "Run FAILED. Results: $RUN_DIR"; fi
    ok "Run passed. Results: $RUN_DIR"
}
main
