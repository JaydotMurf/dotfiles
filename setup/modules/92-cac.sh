#!/usr/bin/env bash
# cac — Google Chrome + DoD PKI certs + CAC (smart card) middleware on Ubuntu.
#
# What it does (idempotent; safe to re-run to pick up new DoD bundles):
#   1. Installs pcscd, ccid, OpenSC, NSS tools, curl
#   2. Installs Google Chrome (if missing)
#   3. Downloads the DISA DoD PKI bundle and VERIFIES its DoD-signed checksums
#   4. Installs DoD CAs into the system store (curl/wget/openssl/python)
#   5. Imports DoD CAs into Chrome's NSS DB (roots trusted, intermediates untrusted)
#   6. Registers the OpenSC PKCS#11 module in Chrome's NSS DB
#
# Usage: 92-cac.sh [--check] [--yes] [--skip-chrome] [--help]
#   (or ./install.sh cac;  health check any time: ./install.sh cac --check)
# @os linux
# @group extra
# @desc DoD CAC: Chrome, verified DoD PKI certs, OpenSC, pcscd
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/apt-repos.sh"

# ---------- configuration ---------------------------------------------------
DOD_CERT_URL="https://dl.dod.cyber.mil/wp-content/uploads/pki-pke/zip/unclass-certificates_pkcs7_DoD.zip"
SYSTEM_CERT_DIR="/usr/local/share/ca-certificates/dod"
NSS_DB="$HOME/.pki/nssdb"
NSS_MODULE_NAME="OpenSC"
NICKNAME_STATE="$STATE_DIR/dod-nss-nicknames.txt"

# SHA-256 fingerprints of the DoD Root CAs allowed to anchor the bundle's
# code-signing chain. Cross-check against https://crl.disa.mil if a new root
# is ever added. (Root CA 3..6)
TRUSTED_ROOT_SHA256=(
    "B1:07:B3:3F:45:3E:55:10:F6:8E:51:31:10:C6:F6:94:4B:AC:C2:63:DF:01:37:F8:21:C1:B3:C2:F8:F8:63:D2"
    "55:9A:51:89:45:2B:13:F8:23:3F:00:22:36:3C:06:F2:6E:3C:51:7C:1D:4B:77:44:50:35:95:9D:F3:24:4F:74"
    "1F:4E:DE:9D:C2:A2:41:F6:52:1B:F5:18:42:4A:CD:49:EB:E8:44:20:E6:9D:AF:5B:AC:57:AF:1F:8E:E2:94:A9"
    "2A:5E:41:AC:A9:3D:F7:CC:49:6D:23:69:B7:A0:A0:37:04:5D:50:2F:1A:BA:AF:76:97:5F:C0:7C:66:60:CF:93"
)

PACKAGES=(curl unzip openssl ca-certificates libnss3-tools pcscd libccid pcsc-tools opensc opensc-pkcs11)

# ---------- args ------------------------------------------------------------
MODE=install
SKIP_CHROME=0
ASSUME_YES=0
usage() { print_usage "$0"; }
while (($#)); do
    case $1 in
        --check)       MODE=check ;;
        --yes|-y)      ASSUME_YES=1 ;;
        --skip-chrome) SKIP_CHROME=1 ;;
        -h|--help)     usage; exit 0 ;;
        *)             usage; die "Unknown option: $1" ;;
    esac
    shift
done
export ASSUME_YES

# ---------- helpers ---------------------------------------------------------
nss() { certutil -d "sql:$NSS_DB" "$@"; }

# Directory inside the unzipped bundle (located fresh by each step).
bundle_dir() {
    local sig
    sig=$(find "$WORK_DIR/bundle" -name 'Certificates_PKCS7_*_DoD.sha256' 2>/dev/null | head -n1)
    [[ -n $sig ]] || { echo "Bundle layout not recognised" >&2; return 1; }
    dirname "$sig"
}

find_opensc_lib() {
    local p
    for p in /usr/lib/*-linux-gnu/opensc-pkcs11.so \
             /usr/lib/*-linux-gnu/pkcs11/opensc-pkcs11.so \
             /usr/lib64/opensc-pkcs11.so /usr/lib/opensc-pkcs11.so; do
        [[ -e $p ]] && { readlink -f "$p"; return 0; }
    done
    return 1
}

chrome_running() { pgrep -x chrome >/dev/null 2>&1; }

# ---------- steps -----------------------------------------------------------
step_packages() {
    apt_update
    apt_install "${PACKAGES[@]}"
    sudo systemctl enable --now pcscd.socket
}

step_chrome() {
    if has_cmd google-chrome; then
        echo "Chrome already installed: $(google-chrome --version)"
        return 0
    fi
    [[ $(dpkg --print-architecture) == amd64 ]] || { echo "Google Chrome for Linux is amd64-only"; return 1; }
    # Google's signed apt repo: Chrome then updates with apt upgrade.
    apt_repo chrome
    apt_update
    apt_install google-chrome-stable
}

step_download_bundle() {
    download "$DOD_CERT_URL" "$WORK_DIR/dod.zip"
    unzip -q -o "$WORK_DIR/dod.zip" -d "$WORK_DIR/bundle"
    echo "Bundle: $(basename "$(bundle_dir)")"
}

# Follows the verification procedure in the bundle's README: the .sha256 file is
# a CMS object signed by DoD PKE; we pin the root that anchors the signer.
step_verify_bundle() {
    cd "$(bundle_dir)"
    local chain=DoD_PKE_CA_chain.pem sig fp subj iss
    sig=$(ls ./*_DoD.sha256)
    subj=$(openssl x509 -in "$chain" -noout -subject)
    iss=$(openssl x509 -in "$chain" -noout -issuer)
    [[ ${subj#subject=} == "${iss#issuer=}" ]] || { echo "Signer chain root is not self-signed"; return 1; }
    fp=$(openssl x509 -in "$chain" -noout -fingerprint -sha256 | cut -d= -f2)
    local pinned=0 f
    for f in "${TRUSTED_ROOT_SHA256[@]}"; do [[ $fp == "$f" ]] && pinned=1; done
    (( pinned )) || { echo "Signer root $fp is not a pinned DoD root"; return 1; }
    echo "Signer root: ${subj#subject=} ($fp)"
    openssl smime -verify -in "$sig" -inform DER -CAfile "$chain" 2>/dev/null \
        | tr -d '\r' >checksums.txt
    [[ -s checksums.txt ]] || { echo "Signature verification failed"; return 1; }
    sha256sum -c checksums.txt
}

# Split the bundle into one PEM per cert, named after its CN.
step_extract() {
    mkdir -p "$CERT_DIR"
    local p7b
    p7b=$(ls "$(bundle_dir)"/*_DoD.pem.p7b)
    openssl pkcs7 -print_certs -in "$p7b" \
        | awk -v d="$CERT_DIR" '/BEGIN CERT/{n++; f=sprintf("%s/%03d.pem",d,n)} f{print > f} /END CERT/{close(f); f=""}'
    local c cn name
    for c in "$CERT_DIR"/*.pem; do
        cn=$(openssl x509 -in "$c" -noout -subject -nameopt multiline | awk -F' = ' '/commonName/{print $2}')
        name=$(tr -c 'A-Za-z0-9.-' '_' <<<"$cn" | sed 's/_*$//')
        mv "$c" "$CERT_DIR/$name.crt"
    done
    echo "Extracted $(ls "$CERT_DIR" | wc -l) certificates"
}

step_system_store() {
    sudo rm -rf "$SYSTEM_CERT_DIR"
    sudo install -d -m 755 "$SYSTEM_CERT_DIR"
    sudo install -m 644 "$CERT_DIR"/*.crt "$SYSTEM_CERT_DIR"/
    sudo update-ca-certificates --fresh
}

step_nss_certs() {
    mkdir -p "$NSS_DB"
    [[ -f $NSS_DB/cert9.db ]] || nss -N --empty-password

    # Remove what we installed last time (+ nicknames from the old script),
    # so CAs DISA retires disappear on re-run.
    local nick
    {
        [[ -f $NICKNAME_STATE ]] && cat "$NICKNAME_STATE"
        nss -L | awk '/^dod-ca-[0-9]+\.crt /{print $1}'
    } | sort -u | while IFS= read -r nick; do
        [[ -n $nick ]] || continue
        while nss -D -n "$nick" 2>/dev/null; do :; done
    done

    mkdir -p "$(dirname "$NICKNAME_STATE")"
    : >"$NICKNAME_STATE"
    local c trust subj iss
    for c in "$CERT_DIR"/*.crt; do
        nick="$(basename "$c" .crt | tr '_' ' ')"
        subj=$(openssl x509 -in "$c" -noout -subject)
        iss=$(openssl x509 -in "$c" -noout -issuer)
        # Trust anchors only on roots; intermediates are just available for chain building.
        if [[ ${subj#subject=} == "${iss#issuer=}" ]]; then trust="CT,C,C"; else trust=",,"; fi
        nss -A -t "$trust" -n "$nick" -i "$c"
        echo "$nick" >>"$NICKNAME_STATE"
    done
    echo "Imported $(wc -l <"$NICKNAME_STATE") certificates into $NSS_DB"
}

step_nss_module() {
    local lib current
    lib=$(find_opensc_lib) || { echo "opensc-pkcs11.so not found"; return 1; }
    # rawlist lines look like: library="/usr/lib/.../opensc-pkcs11.so" name="OpenSC"
    current=$(modutil -dbdir "sql:$NSS_DB" -rawlist 2>/dev/null \
        | sed -n "s/^library=\"\{0,1\}\([^\" ]*\)\"\{0,1\} name=\"\{0,1\}$NSS_MODULE_NAME\"\{0,1\}\( .*\)\{0,1\}\$/\1/p" || true)
    if [[ -n $current && $(readlink -f "$current") == "$lib" ]]; then
        echo "$NSS_MODULE_NAME already registered ($lib)"
        return 0
    fi
    [[ -n $current ]] && modutil -dbdir "sql:$NSS_DB" -delete "$NSS_MODULE_NAME" -force
    modutil -dbdir "sql:$NSS_DB" -add "$NSS_MODULE_NAME" -libfile "$lib" -force
}

# ---------- check / doctor --------------------------------------------------
run_checks() {
    local fail=0
    info "Health check"
    if systemctl is-active --quiet pcscd.socket || systemctl is-active --quiet pcscd; then
        ok "pcscd is active"
    else warn "pcscd is not running (sudo systemctl enable --now pcscd.socket)"; fail=1; fi

    has_cmd google-chrome && ok "$(google-chrome --version)" || { warn "Google Chrome not installed"; fail=1; }

    local n
    n=$(find "$SYSTEM_CERT_DIR" -name '*.crt' 2>/dev/null | wc -l)
    (( n > 0 )) && ok "$n DoD certs in system store" || { warn "No DoD certs in $SYSTEM_CERT_DIR"; fail=1; }

    if [[ -f $NSS_DB/cert9.db ]]; then
        n=$(nss -L | grep -ciE '^(dod |dod-ca-)' || true)
        (( n > 0 )) && ok "$n DoD certs in Chrome NSS DB" || { warn "No DoD certs in Chrome NSS DB"; fail=1; }
        if modutil -dbdir "sql:$NSS_DB" -list 2>/dev/null | grep "$NSS_MODULE_NAME" >/dev/null; then
            ok "OpenSC module registered in Chrome NSS DB"
        else warn "OpenSC module not registered"; fail=1; fi
    else
        warn "No NSS DB at $NSS_DB"; fail=1
    fi

    if has_cmd opensc-tool; then
        local readers
        readers=$(opensc-tool --list-readers 2>/dev/null | awk 'NR>2' || true)
        if [[ -n $readers ]]; then
            ok "Card reader(s) detected:"; sed 's/^/      /' <<<"$readers"
            local lib; lib=$(find_opensc_lib || true)
            if [[ -n $lib ]] && pkcs11-tool --module "$lib" --list-token-slots 2>/dev/null | grep 'token label' >/dev/null; then
                # Token label is LAST.FIRST.MIDDLE.<DoD ID>; mask the ID digits.
                ok "Card present: $(pkcs11-tool --module "$lib" --list-token-slots 2>/dev/null \
                    | awk -F': *' '/token label/{print $2; exit}' | sed -E 's/[0-9]{4,}/<DoD ID>/g')"
            else
                warn "No card detected in reader (insert CAC and re-run --check)"
            fi
        else
            warn "No smart card reader detected"
        fi
    fi
    return $fail
}

# ---------- main ------------------------------------------------------------
main() {
    require_not_root
    require_apt

    if [[ $MODE == check ]]; then
        run_checks && ok "All checks passed" || die "Some checks failed"
        exit 0
    fi

    init_log cac
    info "DoD CAC setup for Chrome"
    sudo_keepalive
    make_workdir
    CERT_DIR="$WORK_DIR/certs"

    if chrome_running; then
        warn "Chrome is running. It only loads new certs/modules on restart."
        if confirm "Close Chrome now?"; then
            pkill -TERM -x chrome || true
            for _ in {1..10}; do chrome_running || break; sleep 0.5; done
            chrome_running && warn "Chrome still running; restart it manually when done."
        fi
    fi

    run_step "Installing smart card & NSS packages" step_packages
    if (( SKIP_CHROME )); then
        skip "Google Chrome (--skip-chrome)"
    else
        run_step "Installing Google Chrome"          step_chrome
    fi
    run_step "Downloading DoD PKI bundle"            step_download_bundle
    run_step "Verifying DoD signature & checksums"   step_verify_bundle
    run_step "Extracting certificates"               step_extract
    run_step "Updating system CA store"              step_system_store
    run_step "Importing DoD certs into Chrome"       step_nss_certs
    run_step "Registering OpenSC with Chrome"        step_nss_module

    echo
    run_checks || true
    echo
    ok "Done. Insert your CAC and (re)start Chrome."
}

main "$@"
