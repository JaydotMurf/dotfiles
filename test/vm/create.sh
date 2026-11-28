#!/usr/bin/env bash
# Build the golden Ubuntu desktop test VM (libvirt/KVM).
#
# Usage: test/vm/create.sh              fetch + verify the ISO, create the VM, start the installer
#        test/vm/create.sh --finalize   after the manual install: SSH key, sudo, snapshot 'fresh'
#        test/vm/create.sh --destroy    delete the VM, its disk and snapshots (keeps the ISO)
#
# Step 1 opens the Ubuntu installer. Install with:
#   user: tester (any password), and nothing else changed.
# Then inside the VM:  sudo apt install -y openssh-server
# Then run --finalize from a host terminal (it asks for the VM password twice;
# re-running it skips whatever is already done).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/vm-lib.sh"

MEMORY_MB=${MEMORY_MB:-6144}  # 26.04 desktop installer stalls at 4 GB
VCPUS=${VCPUS:-4}
DISK_GB=${DISK_GB:-40}

ensure_pool() {
    if virsh pool-info default >/dev/null 2>&1; then return 0; fi
    virsh pool-define-as default dir --target /var/lib/libvirt/images >/dev/null
    virsh pool-build default >/dev/null
    virsh pool-start default >/dev/null
    virsh pool-autostart default >/dev/null
}

# Download the ISO into the cache and check it against SHA256SUMS, whose
# signature must come from Ubuntu's pinned CD image key.
fetch_iso() {
    local dir=$CACHE_DIR/iso gnupg
    mkdir -p "$dir"
    download "$ISO_BASE_URL/SHA256SUMS" "$dir/SHA256SUMS"
    download "$ISO_BASE_URL/SHA256SUMS.gpg" "$dir/SHA256SUMS.gpg"

    gnupg=$(mktemp -d)
    # A throwaway keyring: never touch the user's own.
    if ! GNUPGHOME=$gnupg gpg -q --keyserver hkps://keyserver.ubuntu.com \
            --recv-keys "$UBUNTU_CD_KEY" 2>/dev/null ||
       ! GNUPGHOME=$gnupg gpg --status-fd 1 --verify "$dir/SHA256SUMS.gpg" "$dir/SHA256SUMS" 2>/dev/null |
            grep "^\[GNUPG:\] VALIDSIG $UBUNTU_CD_KEY " >/dev/null; then
        rm -rf "$gnupg"
        echo "SHA256SUMS signature check failed" >&2; return 1
    fi
    rm -rf "$gnupg"

    if [[ ! -f $dir/$ISO_NAME ]] || ! (cd "$dir" && grep " \*$ISO_NAME\$" SHA256SUMS | sha256sum -c --status); then
        echo "downloading $ISO_NAME (about 6.5 GB)"
        curl --fail --location --retry 3 --proto '=https' --tlsv1.2 -C - \
             -o "$dir/$ISO_NAME" "$ISO_BASE_URL/$ISO_NAME"
        (cd "$dir" && grep " \*$ISO_NAME\$" SHA256SUMS | sha256sum -c --status) || {
            rm -f "$dir/$ISO_NAME"
            echo "$ISO_NAME failed its checksum; deleted it, re-run to download again" >&2; return 1
        }
    fi
}

# Copy the verified ISO into the libvirt pool so the qemu user can read it
# without opening up permissions on $HOME.
upload_iso() {
    local src=$CACHE_DIR/iso/$ISO_NAME size
    size=$(stat -c %s "$src")
    if virsh vol-info "$ISO_NAME" --pool default --bytes 2>/dev/null |
            awk '/^Capacity/ { print $2 }' | grep -x "$size" >/dev/null; then
        return 0
    fi
    virsh vol-delete "$ISO_NAME" --pool default >/dev/null 2>&1 || true
    virsh vol-create-as default "$ISO_NAME" "$size" --format raw >/dev/null
    virsh vol-upload "$ISO_NAME" "$src" --pool default ||
        { virsh vol-delete "$ISO_NAME" --pool default >/dev/null 2>&1; return 1; }
}

create_vm() {
    local iso
    iso=$(virsh vol-path "$ISO_NAME" --pool default)
    virt-install \
        --name "$VM_NAME" \
        --memory "$MEMORY_MB" --vcpus "$VCPUS" --cpu host-passthrough \
        --osinfo detect=on,name=linux2024 \
        --boot uefi,firmware.feature0.name=secure-boot,firmware.feature0.enabled=no \
        --disk pool=default,size="$DISK_GB",format=qcow2,bus=virtio \
        --cdrom "$iso" \
        --network network=default,model=virtio \
        --graphics spice --video virtio --channel spicevmc \
        --noautoconsole
}

# Target of the CD drive if it still holds media. The source column reads
# "-" once virt-install has ejected the ISO on the installer's reboot.
loaded_cdrom() {
    virsh domblklist "$VM_NAME" --details | awk '$2 == "cdrom" && $4 != "-" { print $3; exit }'
}

create() {
    require_libvirt
    if vm_exists; then
        die "$VM_NAME already exists. Use --finalize, or --destroy to start over."
    fi
    init_log create-vm
    run_step "Setting up the default storage pool" ensure_pool
    run_live "Fetching and verifying $ISO_NAME" fetch_iso
    run_live "Copying the ISO into the libvirt pool" upload_iso
    run_step "Creating $VM_NAME (${MEMORY_MB} MB, ${VCPUS} vCPU, ${DISK_GB} GB, UEFI)" create_vm
    ok "Installer is booting. Open it with: virt-manager --connect qemu:///system --show-domain-console $VM_NAME"
    cat <<EOF

    In the installer: user '$VM_USER', any password, defaults for everything else.
    After the first login, open a terminal in the VM and run:
        sudo apt install -y openssh-server
    Then, from a terminal on this host:
        $0 --finalize
EOF
}

finalize() {
    require_libvirt
    vm_exists || die "$VM_NAME doesn't exist. Run $0 first."
    if virsh snapshot-info "$VM_NAME" "$SNAPSHOT" >/dev/null 2>&1; then
        die "Snapshot '$SNAPSHOT' already exists. To rebuild: $0 --destroy, then $0"
    fi
    init_log finalize-vm

    mkdir -p "$VM_STATE_DIR"; chmod 700 "$VM_STATE_DIR"
    if [[ ! -f $SSH_KEY ]]; then
        ssh-keygen -q -t ed25519 -N '' -C "dotfiles-test" -f "$SSH_KEY"
    fi
    [[ $(vm_state) == running ]] || virsh start "$VM_NAME" >/dev/null

    info "Waiting for $VM_NAME to get an address"
    local ip="" waited=0
    while [[ -z $ip ]]; do
        (( waited < 180 )) || die "No DHCP lease after 180s. Is the VM booted to the desktop?"
        sleep 3; waited=$((waited + 3)); ip=$(vm_ip)
    done
    # The lease can outlive a reboot, so an address alone doesn't mean the
    # VM is up. Wait for sshd to accept connections.
    waited=0
    until timeout 3 bash -c "exec 3<>/dev/tcp/$ip/22" 2>/dev/null; do
        (( waited < 180 )) || die "Nothing listening on $ip:22 after 180s. Is openssh-server installed in the VM?"
        sleep 3; waited=$((waited + 3))
    done
    ok "$VM_NAME is at $ip, SSH is up"

    # Each step is skipped when already done, so a re-run needs no password.
    if vm_ssh "$ip" true 2>/dev/null; then
        skip "Test SSH key already installed"
    else
        [[ -t 0 ]] || die "Installing the SSH key asks for the VM password; run this from a terminal."
        info "Installing the test SSH key (enter the VM password for '$VM_USER')"
        ssh-copy-id -i "$SSH_KEY.pub" -o UserKnownHostsFile="$KNOWN_HOSTS" \
            -o StrictHostKeyChecking=accept-new "$VM_USER@$ip" >/dev/null ||
            die "ssh-copy-id failed. Is openssh-server installed in the VM?"
    fi

    if vm_ssh "$ip" sudo -n true 2>/dev/null; then
        skip "Passwordless sudo already set up"
    else
        [[ -t 0 ]] || die "Setting up sudo asks for the VM password; run this from a terminal."
        info "Allowing passwordless sudo for '$VM_USER' (enter the VM password again)"
        ssh -t -i "$SSH_KEY" -o UserKnownHostsFile="$KNOWN_HOSTS" "$VM_USER@$ip" \
            "echo '$VM_USER ALL=(ALL) NOPASSWD:ALL' | sudo tee /etc/sudoers.d/90-$VM_USER >/dev/null && sudo chmod 440 /etc/sudoers.d/90-$VM_USER"
        vm_ssh "$ip" sudo -n true || die "passwordless sudo isn't working in the VM"
    fi

    run_step "Shutting down $VM_NAME" vm_shutdown
    local cdrom
    cdrom=$(loaded_cdrom)
    if [[ -n $cdrom ]]; then
        run_step "Ejecting the installer ISO" virsh change-media "$VM_NAME" "$cdrom" --eject --config
    fi
    run_step "Taking snapshot '$SNAPSHOT'" \
        virsh snapshot-create-as "$VM_NAME" "$SNAPSHOT" --description "clean install + ssh + sudo"
    ok "Golden VM ready: $(virsh snapshot-list "$VM_NAME" --name | xargs)"
}

destroy() {
    require_libvirt
    vm_exists || { skip "$VM_NAME doesn't exist"; return 0; }
    confirm "Delete $VM_NAME, its disk and all its snapshots?" || return 0
    [[ $(vm_state) == "shut off" ]] || virsh destroy "$VM_NAME" >/dev/null
    local s
    for s in $(virsh snapshot-list "$VM_NAME" --name); do
        virsh snapshot-delete "$VM_NAME" "$s" >/dev/null
    done
    # Detach the ISO first so --remove-all-storage leaves it in the pool.
    local cdrom
    cdrom=$(loaded_cdrom)
    [[ -z $cdrom ]] || virsh change-media "$VM_NAME" "$cdrom" --eject --config >/dev/null 2>&1 || true
    virsh undefine "$VM_NAME" --nvram --remove-all-storage >/dev/null
    rm -f "$KNOWN_HOSTS"
    ok "Deleted $VM_NAME"
}

case "${1:-}" in
    -h|--help)  print_usage "$0" ;;
    --finalize) finalize ;;
    --destroy)  destroy ;;
    "")         create ;;
    *)          die "Unknown option: $1 (see --help)" ;;
esac
