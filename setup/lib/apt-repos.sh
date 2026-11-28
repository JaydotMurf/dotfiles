# shellcheck shell=bash
# setup/lib/apt-repos.sh — third-party apt repositories, one function each.
#
#   apt_repo <name>    # adds the repo + signing key if missing (no-op if present)
#
# File names and keyring paths match what each vendor's own instructions
# (or package) create. apt refuses to run if the same repo appears twice
# with different Signed-By keys, so reusing the vendor's paths keeps this
# safe on machines that were set up by hand.

# _add_repo <sources-file> <keyring-path> <key-url> <dearmor:yes|no> <content>
_add_repo() {
    local file=$1 keyring=$2 key_url=$3 dearmor=$4 content=$5
    [[ -f $file ]] && { echo "apt repo already present: $file"; return 0; }
    local tmp; tmp=$(mktemp)
    download "$key_url" "$tmp"
    sudo install -d -m 755 "$(dirname "$keyring")"
    if [[ $dearmor == yes ]]; then
        sudo gpg --dearmor --yes -o "$keyring" "$tmp"
    else
        sudo install -m 644 "$tmp" "$keyring"
    fi
    sudo chmod 644 "$keyring"
    rm -f "$tmp"
    printf '%s\n' "$content" | sudo tee "$file" >/dev/null
    echo "added apt repo: $file"
}

apt_repo() {
    local arch; arch=$(dpkg --print-architecture)
    case $1 in
        vscode)
            _add_repo /etc/apt/sources.list.d/vscode.sources /usr/share/keyrings/microsoft.gpg \
                https://packages.microsoft.com/keys/microsoft.asc yes \
"Types: deb
URIs: https://packages.microsoft.com/repos/code
Suites: stable
Components: main
Architectures: amd64,arm64,armhf
Signed-By: /usr/share/keyrings/microsoft.gpg" ;;
        chrome)
            _add_repo /etc/apt/sources.list.d/google-chrome.sources /usr/share/keyrings/google-chrome.gpg \
                https://dl.google.com/linux/linux_signing_key.pub yes \
"Types: deb
URIs: https://dl.google.com/linux/chrome-stable/deb/
Suites: stable
Components: main
Architectures: amd64
Signed-By: /usr/share/keyrings/google-chrome.gpg" ;;
        signal)
            _add_repo /etc/apt/sources.list.d/signal-desktop.sources /usr/share/keyrings/signal-desktop-keyring.gpg \
                https://updates.signal.org/desktop/apt/keys.asc yes \
"Types: deb
URIs: https://updates.signal.org/desktop/apt
Suites: xenial
Components: main
Architectures: amd64
Signed-By: /usr/share/keyrings/signal-desktop-keyring.gpg" ;;
        tailscale)
            _add_repo /etc/apt/sources.list.d/tailscale.list /usr/share/keyrings/tailscale-archive-keyring.gpg \
                "https://pkgs.tailscale.com/stable/ubuntu/$CODENAME.noarmor.gpg" no \
"deb [signed-by=/usr/share/keyrings/tailscale-archive-keyring.gpg] https://pkgs.tailscale.com/stable/ubuntu $CODENAME main" ;;
        docker)
            _add_repo /etc/apt/sources.list.d/docker.sources /etc/apt/keyrings/docker.asc \
                https://download.docker.com/linux/ubuntu/gpg no \
"Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $CODENAME
Components: stable
Architectures: $arch
Signed-By: /etc/apt/keyrings/docker.asc" ;;
        *) echo "unknown apt repo recipe: $1" >&2; return 2 ;;
    esac
}
