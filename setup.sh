#!/bin/bash
# setup.sh — deploy the redkit console pentest kit on Debian.
# Usage:
#   ./setup.sh                    # install missing, ask for confirmation
#   ./setup.sh --yes              # install missing, no questions
#   ./setup.sh --yes --upgrade    # upgrade unpinned components
#   ./setup.sh --profile=vm       # force: container | vm | wsl | hardware
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/redkit-lib.sh"

APT_NEW=0
APT_PRESENT=0
PIPX_INSTALLED=0
PIPX_PRESENT=0
GIT_CLONED=0
GIT_UPDATED=0
GIT_PRESENT=0
GIT_FAILED=0
PINNED_COUNT=0
UPDATED_COUNT=0
SKIPPED_COUNT=0
FAILED_COUNT=0

PROFILE=""
ASSUME_YES=0
UPGRADE=0
for arg in "$@"; do
    case "$arg" in
        --profile=*) PROFILE="${arg#*=}" ;;
        --yes|-y)    ASSUME_YES=1 ;;
        --upgrade)   UPGRADE=1 ;;
        -v|--verbose) REDKIT_VERBOSE=1 ;;
        *) echo "Unknown argument: $arg" >&2; exit 1 ;;
    esac
done

print_setup_banner() {
    cat <<'EOF'
  _____  ______  _____  _  __ _____ _______
 |  __ \|  ____|  __ \| |/ /|_   _|__   __|
 | |__) | |__  | |  | | ' /   | |    | |
 |  _  /|  __| | |  | |  <    | |    | |
 | | \ \| |____| |__| | . \  _| |_   | |
 |_|  \_\______|_____/|_|\_\|_____|  |_|

WARNING: this script will rewrite parts of this Debian system.
It can change APT sources, install packages, write /opt and /usr/local/bin,
replace dotfiles, set Zsh as the login shell and enable SSH/NetworkManager.
It is intended for a dedicated VM or lab machine, not a production desktop.
The installer creates /usr/local/bin/redkit as a symlink to this repository
and links dotfiles from the same checkout. Use only a trusted repository path
with trusted write permissions. Do not move or delete it after installation.
EOF
}

print_setup_banner
if [ "$ASSUME_YES" -eq 0 ]; then
    if [ -t 0 ]; then
        echo "Type YES to apply these changes, or anything else to abort:"
        read -r setup_confirmation
        if [ "$setup_confirmation" != YES ]; then
            echo "Aborted by user."
            exit 1
        fi
    else
        echo "Non-interactive setup requires --yes. Aborting without changes." >&2
        exit 1
    fi
fi

detect_profile() {
    if grep -qi microsoft /proc/version 2>/dev/null; then
        echo wsl; return
    fi
    if [ -f /.dockerenv ] || grep -qsE 'docker|kubepods|containerd|libpod' /proc/1/cgroup; then
        echo container; return
    fi
    if command -v systemd-detect-virt >/dev/null 2>&1; then
        if systemd-detect-virt -q --container; then echo container; return; fi
        if systemd-detect-virt -q; then echo vm; return; fi
    else
        local product
        product="$(cat /sys/class/dmi/id/product_name 2>/dev/null || true)"
        case "$product" in
            *KVM*|*QEMU*|*VirtualBox*|*VMware*|*HVM*|*Virt*) echo vm; return ;;
        esac
    fi
    echo hardware
}

is_live() {
    [ "${REDKIT_FORCE_LIVE:-0}" = 1 ] || [ -d /run/live ] || grep -qs 'boot=live' /proc/cmdline
}

if [ -z "$PROFILE" ]; then
    PROFILE="$(detect_profile)"
    if [ "$ASSUME_YES" -eq 0 ] && [ -t 0 ]; then
        echo "Detected environment: $PROFILE"
        echo "Press Enter to confirm, or type: container / vm / wsl / hardware"
        read -r answer
        [ -n "$answer" ] && PROFILE="$answer"
    fi
fi
case "$PROFILE" in
    container|vm|wsl|hardware) ;;
    *) echo "Invalid profile: $PROFILE" >&2; exit 1 ;;
esac
TMUX_ALT_CHOICE=auto
if [ "$ASSUME_YES" -eq 0 ] && [ -t 0 ]; then
    echo "Enable Alt-based tmux bindings? [Y/n]"
    read -r tmux_alt_answer
    case "$tmux_alt_answer" in
        n|N|no|No|NO) TMUX_ALT_CHOICE=disabled ;;
        *) TMUX_ALT_CHOICE=enabled ;;
    esac
fi
if [ "$UPGRADE" -eq 1 ] && is_live; then
    echo "Live is frozen. Rebuild the ISO from pinned versions instead." >&2
    exit 1
fi

echo ">>> Profile: $PROFILE"
if [ "$UPGRADE" -eq 1 ]; then
    echo ">>> Mode: upgrade (unpinned components only)"
else
    echo ">>> Mode: install-missing (pins are enforced)"
fi

SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    SUDO="sudo"
    command -v sudo >/dev/null || { echo "Root or sudo required" >&2; exit 1; }
fi
validate_pins
if [ "$UPGRADE" -eq 1 ]; then
    snapshot_create
fi

# Fresh netinst ships "main" only; some packages (e.g. nikto) live in non-free.
echo ">>> Ensuring APT components: main contrib non-free non-free-firmware"
if [ -f /etc/apt/sources.list.d/debian.sources ]; then
    $SUDO sed -i -E '/^Components:/ s/.*/Components: main contrib non-free non-free-firmware/' \
        /etc/apt/sources.list.d/debian.sources
fi
if [ -f /etc/apt/sources.list ]; then
    $SUDO sed -i -E '/^deb / s/main.*/main contrib non-free non-free-firmware/' \
        /etc/apt/sources.list
fi

TARGET_USER="${SUDO_USER:-${USER:-root}}"

# Pre-answer the wireshark-common debconf question: allow non-root packet
# capture via dumpcap capabilities + wireshark group (no interactive prompt).
echo ">>> Preseeding wireshark-common (allow non-root capture)"
echo "wireshark-common wireshark-common/install-setuid boolean true" \
    | $SUDO debconf-set-selections

echo ">>> Installing apt packages"
mapfile -t PKGS < <(grep -hE '^[a-zA-Z0-9]' "$DIR/packages.txt")
case "$PROFILE" in
    vm)       mapfile -t EXTRA < <(grep -hE '^[a-zA-Z0-9]' "$DIR/packages.vm.txt"); PKGS+=("${EXTRA[@]}") ;;
    hardware) mapfile -t EXTRA < <(grep -hE '^[a-zA-Z0-9]' "$DIR/packages.hardware.txt"); PKGS+=("${EXTRA[@]}") ;;
esac
MISSING_PKGS=()
for pkg in "${PKGS[@]}"; do
    if dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q '^install ok installed$'; then
        APT_PRESENT=$((APT_PRESENT + 1))
    else
        APT_NEW=$((APT_NEW + 1))
        MISSING_PKGS+=("$pkg")
    fi
done
if [ "${#MISSING_PKGS[@]}" -gt 0 ]; then
    $SUDO apt update
    $SUDO env DEBIAN_FRONTEND=noninteractive \
        apt install -y --no-install-recommends "${MISSING_PKGS[@]}"
else
    echo ">>> APT packages: all present; nothing to install"
fi

# Add the invoking user to the wireshark group (tshark/dumpcap without sudo).
if getent group wireshark >/dev/null 2>&1; then
    $SUDO usermod -aG wireshark "$TARGET_USER"
fi

echo ">>> Python and git components"
printf '%-22s | %-20s | %-20s | %s\n' "Component" "Installed" "Pinned/target" "Action"
while IFS= read -r component; do
    component_is_pinned "$component" && PINNED_COUNT=$((PINNED_COUNT + 1))
    if component_apply "$([ "$UPGRADE" -eq 1 ] && echo upgrade || echo install)" "$component"; then
        case "$COMPONENT_ACTION" in
            installed)
                [ "${component%%:*}" = pipx ] && PIPX_INSTALLED=$((PIPX_INSTALLED + 1)) || GIT_CLONED=$((GIT_CLONED + 1))
                ;;
            updated)
                UPDATED_COUNT=$((UPDATED_COUNT + 1))
                [ "${component%%:*}" = pipx ] || GIT_UPDATED=$((GIT_UPDATED + 1))
                ;;
            skipped)
                SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
                if [ "${component%%:*}" = pipx ]; then
                    PIPX_PRESENT=$((PIPX_PRESENT + 1))
                else
                    GIT_PRESENT=$((GIT_PRESENT + 1))
                fi
                ;;
        esac
    else
        FAILED_COUNT=$((FAILED_COUNT + 1))
        [ "${component%%:*}" = pipx ] || GIT_FAILED=$((GIT_FAILED + 1))
    fi
done < <(component_list)

echo ">>> evil-winrm"
GEM_STATUS="already installed"
if ! gem list -i evil-winrm >/dev/null 2>&1; then
    run_quiet $SUDO gem install evil-winrm || {
        GEM_STATUS="failed"
        FAILED_COUNT=$((FAILED_COUNT + 1))
    }
    [ "$GEM_STATUS" = failed ] || GEM_STATUS="installed"
fi

$SUDO mkdir -p "$TOOLS_DIR" "$WORDLISTS_DIR"
ROCKYOU_STATUS="already present"
if [ ! -f "$WORDLISTS_DIR/rockyou.txt" ]; then
    echo ">>> Downloading rockyou.txt (~133 MB)"
    if download_rockyou; then
        ROCKYOU_STATUS="downloaded"
    else
        ROCKYOU_STATUS="download failed"
        FAILED_COUNT=$((FAILED_COUNT + 1))
        echo "    Failed to download rockyou, can retry later"
    fi
fi

TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
CLI_STATUS="already configured"
echo ">>> redkit CLI"
if [ "$(readlink "$REDKIT_BIN" 2>/dev/null || true)" != "$DIR/redkit.sh" ]; then
    $SUDO ln -sf "$DIR/redkit.sh" "$REDKIT_BIN"
    CLI_STATUS="installed or refreshed"
fi

echo ">>> Dotfiles for $TARGET_USER"
DOTFILES_CHANGED=0
for f in .zshrc .tmux.conf .vimrc; do
    if [ "$(readlink "$TARGET_HOME/$f" 2>/dev/null || true)" = "$DIR/dotfiles/$f" ]; then
        continue
    fi
    ln -sf "$DIR/dotfiles/$f" "$TARGET_HOME/$f"
    DOTFILES_CHANGED=$((DOTFILES_CHANGED + 1))
done

$SUDO install -d -m 0700 -o "$TARGET_USER" -g "$TARGET_USER" \
    "$TARGET_HOME/redkit-workspace/logs" "$TARGET_HOME/.config/redkit"

TMUX_ALT_STATUS=enabled
if [ "$TMUX_ALT_CHOICE" = disabled ]; then
    tmux_alt_disable_for_home "$TARGET_HOME"
    TMUX_ALT_STATUS=disabled
elif [ "$TMUX_ALT_CHOICE" = auto ] && [ -f "$TARGET_HOME/.config/redkit/tmux-alt-bindings.disabled" ]; then
    TMUX_ALT_STATUS=disabled
else
    tmux_alt_enable_for_home "$TARGET_HOME"
fi

case "$PROFILE" in
    vm)       command -v systemctl >/dev/null && $SUDO systemctl enable --now ssh || true ;;
    hardware) command -v systemctl >/dev/null && $SUDO systemctl enable --now NetworkManager || true ;;
    wsl)      echo ">>> Reminder: .wslconfig on the Windows side — see TOOLS.txt" ;;
esac

SHELL_STATUS="not changed (container profile)"
if [ "$PROFILE" != container ]; then
    current_shell="$(getent passwd "$TARGET_USER" | cut -d: -f7)"
    if [ "$current_shell" != /usr/bin/zsh ]; then
        $SUDO chsh -s /usr/bin/zsh "$TARGET_USER"
        SHELL_STATUS="set to /usr/bin/zsh (re-login required)"
    else
        SHELL_STATUS="already /usr/bin/zsh"
    fi
fi

cat <<EOF

>>> Change summary
    Profile:        $PROFILE
    APT packages:   $APT_NEW newly requested; $APT_PRESENT already present
    Components:     $PINNED_COUNT pinned; $UPDATED_COUNT updated; $SKIPPED_COUNT skipped; $FAILED_COUNT failed
    pipx tools:     $PIPX_INSTALLED installed; $PIPX_PRESENT already present
    evil-winrm:     $GEM_STATUS
    Git projects:   $GIT_CLONED cloned; $GIT_UPDATED updated; $GIT_PRESENT unchanged; $GIT_FAILED failed
    rockyou.txt:    $ROCKYOU_STATUS
    redkit CLI:     $CLI_STATUS ($REDKIT_BIN)
    Dotfiles:       $DOTFILES_CHANGED installed or refreshed; $((3 - DOTFILES_CHANGED)) already configured
    Login shell:    $SHELL_STATUS
    Tmux Alt keys:  $TMUX_ALT_STATUS
    Workspace:      $TARGET_HOME/redkit-workspace

    Python tools:   $PIPX_HOME (binaries in $PIPX_BIN_DIR)
    Git projects:   $TOOLS_DIR
    Wordlists:      $TOOLS_DIR/seclists, $WORDLISTS_DIR/rockyou.txt
    Documentation:  $DIR/TOOLS.txt

    Next: run redkit -h for commands and recommendations.
    Re-login (or run exec zsh), then initialize pass:
      gpg --full-generate-key
      pass init "<your-gpg-id>"
EOF

[ "$FAILED_COUNT" -eq 0 ]
