# Shared settings and helpers for the libvirt test VM. Source, don't run.
# shellcheck shell=bash
# shellcheck disable=SC2034  # settings are used by the sourcing scripts

source "$(dirname "${BASH_SOURCE[0]}")/../../setup/lib/common.sh"

export LIBVIRT_DEFAULT_URI=qemu:///system

VM_NAME=${VM_NAME:-dotfiles-test}
VM_USER=${VM_USER:-tester}
SNAPSHOT=fresh

UBUNTU_VERSION=26.04.1
ISO_NAME=ubuntu-${UBUNTU_VERSION}-desktop-amd64.iso
ISO_BASE_URL=https://releases.ubuntu.com/${UBUNTU_VERSION}
# "Ubuntu CD Image Automatic Signing Key (2012)", which signs SHA256SUMS.
UBUNTU_CD_KEY=843938DF228D22F7B3742BC0D94AA3F0EFE21092

CACHE_DIR=${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles-test
VM_STATE_DIR=$STATE_DIR/test-vm
SSH_KEY=$VM_STATE_DIR/id_ed25519
KNOWN_HOSTS=$VM_STATE_DIR/known_hosts

require_libvirt() {
    has_cmd virsh && has_cmd virt-install ||
        die "libvirt tools missing: sudo apt install libvirt-daemon-system virt-manager virtinst"
    virsh list >/dev/null 2>&1 ||
        die "Can't reach $LIBVIRT_DEFAULT_URI. Are you in the libvirt group? (log out and back in after usermod)"
}

vm_exists() { virsh dominfo "$VM_NAME" >/dev/null 2>&1; }
vm_state()  { virsh domstate "$VM_NAME" 2>/dev/null; }

# The VM's IPv4 address from the default network's DHCP lease, or nothing.
vm_ip() {
    virsh domifaddr "$VM_NAME" --source lease 2>/dev/null |
        awk '$3 == "ipv4" { sub(/\/.*/, "", $4); print $4; exit }'
}

vm_ssh() {
    local ip=$1; shift
    ssh -i "$SSH_KEY" -o UserKnownHostsFile="$KNOWN_HOSTS" \
        -o StrictHostKeyChecking=accept-new -o ConnectTimeout=5 \
        -o BatchMode=yes "$VM_USER@$ip" "$@"
}

# Wait up to $1 seconds (default 180) for a DHCP lease and SSH. Prints the IP.
wait_for_ssh() {
    local timeout=${1:-180} ip="" waited=0
    while (( waited < timeout )); do
        ip=$(vm_ip)
        if [[ -n $ip ]] && vm_ssh "$ip" true 2>/dev/null; then
            echo "$ip"; return 0
        fi
        sleep 3; waited=$((waited + 3))
    done
    return 1
}

# Shut down cleanly; force it off after $1 seconds (default 120).
vm_shutdown() {
    local timeout=${1:-120} waited=0
    [[ $(vm_state) == "shut off" ]] && return 0
    virsh shutdown "$VM_NAME" >/dev/null
    while [[ $(vm_state) != "shut off" ]]; do
        if (( waited >= timeout )); then
            warn "$VM_NAME didn't shut down in ${timeout}s; forcing it off"
            virsh destroy "$VM_NAME" >/dev/null
            break
        fi
        sleep 2; waited=$((waited + 2))
    done
}
