#!/bin/bash
# setup.sh — deploy the redkit console pentest kit on Debian.
# Usage:
#   ./setup.sh                    # auto-detect environment, ask for confirmation
#   ./setup.sh --yes              # auto-detect, no questions
#   ./setup.sh --profile=vm       # force: container | vm | wsl | hardware
# Idempotent: re-running installs what is missing, updates git clones.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLS_DIR=/opt/pentest-tools
WORDLISTS_DIR=/opt/pentest-tools/wordlists
export PIPX_HOME=/opt/pipx
export PIPX_BIN_DIR=/usr/local/bin

APT_NEW=0
APT_PRESENT=0
PIPX_INSTALLED=0
PIPX_PRESENT=0
GIT_CLONED=0
GIT_UPDATED=0
GIT_PRESENT=0
GIT_FAILED=0

PROFILE=""
ASSUME_YES=0
for arg in "$@"; do
    case "$arg" in
        --profile=*) PROFILE="${arg#*=}" ;;
        --yes|-y)    ASSUME_YES=1 ;;
        *) echo "Unknown argument: $arg" >&2; exit 1 ;;
    esac
done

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
echo ">>> Profile: $PROFILE"

SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    SUDO="sudo"
    command -v sudo >/dev/null || { echo "Root or sudo required" >&2; exit 1; }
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

TARGET_USER="${SUDO_USER:-$USER}"

# Pre-answer the wireshark-common debconf question: allow non-root packet
# capture via dumpcap capabilities + wireshark group (no interactive prompt).
echo ">>> Preseeding wireshark-common (allow non-root capture)"
echo "wireshark-common wireshark-common/install-setuid boolean true" \
    | $SUDO debconf-set-selections

echo ">>> Installing apt packages"
$SUDO apt update
mapfile -t PKGS < <(grep -hE '^[a-zA-Z0-9]' "$DIR/packages.txt")
case "$PROFILE" in
    vm)       mapfile -t EXTRA < <(grep -hE '^[a-zA-Z0-9]' "$DIR/packages.vm.txt"); PKGS+=("${EXTRA[@]}") ;;
    hardware) mapfile -t EXTRA < <(grep -hE '^[a-zA-Z0-9]' "$DIR/packages.hardware.txt"); PKGS+=("${EXTRA[@]}") ;;
esac
for pkg in "${PKGS[@]}"; do
    if dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q '^install ok installed$'; then
        APT_PRESENT=$((APT_PRESENT + 1))
    else
        APT_NEW=$((APT_NEW + 1))
    fi
done
DEBIAN_FRONTEND=noninteractive $SUDO apt install -y --no-install-recommends "${PKGS[@]}"

# Add the invoking user to the wireshark group (tshark/dumpcap without sudo).
if getent group wireshark >/dev/null 2>&1; then
    $SUDO usermod -aG wireshark "$TARGET_USER"
fi

echo ">>> Installing Python tools via pipx"
# Entry format in pipx-tools.txt:
#   name                      -> pipx install name (PyPI)
#   name|git+https://...      -> pipx install from a git repository
while IFS= read -r line; do
    entry="${line%% *}"
    [ -z "$entry" ] && continue
    if [[ "$entry" == *"|"* ]]; then
        pkg="${entry%%|*}"
        spec="${entry#*|}"
    else
        pkg="$entry"
        spec="$entry"
    fi
    if $SUDO env PIPX_HOME="$PIPX_HOME" PIPX_BIN_DIR="$PIPX_BIN_DIR" \
            pipx list --short 2>/dev/null | grep -q "^${pkg} "; then
        PIPX_PRESENT=$((PIPX_PRESENT + 1))
        echo "    $pkg — already installed"
    else
        $SUDO env PIPX_HOME="$PIPX_HOME" PIPX_BIN_DIR="$PIPX_BIN_DIR" \
            pipx install "$spec"
        PIPX_INSTALLED=$((PIPX_INSTALLED + 1))
    fi
done < <(grep -E '^[a-zA-Z0-9]' "$DIR/pipx-tools.txt")

echo ">>> evil-winrm"
GEM_STATUS="already installed"
if ! gem list -i evil-winrm >/dev/null 2>&1; then
    $SUDO gem install evil-winrm
    GEM_STATUS="installed"
fi

echo ">>> Installing git projects into $TOOLS_DIR"
$SUDO mkdir -p "$TOOLS_DIR" "$WORDLISTS_DIR"

clone_or_pull() {
    local before after
    if [ -d "$2/.git" ]; then
        before="$($SUDO git -C "$2" rev-parse HEAD 2>/dev/null || true)"
        if $SUDO git -C "$2" pull --ff-only; then
            after="$($SUDO git -C "$2" rev-parse HEAD 2>/dev/null || true)"
            if [ "$before" != "$after" ]; then
                GIT_UPDATED=$((GIT_UPDATED + 1))
            else
                GIT_PRESENT=$((GIT_PRESENT + 1))
            fi
        else
            GIT_FAILED=$((GIT_FAILED + 1))
        fi
    else
        $SUDO git clone --depth 1 "$1" "$2"
        GIT_CLONED=$((GIT_CLONED + 1))
    fi
}

while IFS='|' read -r name url kind entry; do
    case "$name" in ''|'#'*) continue ;; esac
    target="$TOOLS_DIR/$name"
    clone_or_pull "$url" "$target"
    case "$kind" in
        venv)
            [ -d "$target/.venv" ] || $SUDO python3 -m venv "$target/.venv"
            if [ -f "$target/requirements.txt" ]; then
                $SUDO "$target/.venv/bin/pip" install -q -r "$target/requirements.txt"
            fi
            printf '#!/bin/sh\nexec %s/.venv/bin/python3 %s/%s "$@"\n' \
                "$target" "$target" "$entry" | $SUDO tee "/usr/local/bin/$name" >/dev/null
            $SUDO chmod +x "/usr/local/bin/$name"
            ;;
        script)
            printf '#!/bin/sh\nexec python3 %s/%s "$@"\n' \
                "$target" "$entry" | $SUDO tee "/usr/local/bin/$name" >/dev/null
            $SUDO chmod +x "/usr/local/bin/$name"
            ;;
        bash)
            $SUDO chmod +x "$target/$entry"
            $SUDO ln -sf "$target/$entry" "/usr/local/bin/$entry"
            ;;
        plain) ;;
    esac
done < "$DIR/git-tools.txt"

ROCKYOU_STATUS="already present"
if [ ! -f "$WORDLISTS_DIR/rockyou.txt" ]; then
    echo ">>> Downloading rockyou.txt (~133 MB)"
    if $SUDO curl -fL --retry 2 -o "$WORDLISTS_DIR/rockyou.txt" \
            https://github.com/brannondorsey/naive-hashcat/releases/download/data/rockyou.txt; then
        ROCKYOU_STATUS="downloaded"
    else
        ROCKYOU_STATUS="download failed"
        echo "    Failed to download rockyou, can retry later"
    fi
fi

TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
REDKIT_BIN=/usr/local/bin/redkit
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
    pipx tools:     $PIPX_INSTALLED installed; $PIPX_PRESENT already present
    evil-winrm:     $GEM_STATUS
    Git projects:   $GIT_CLONED cloned; $GIT_UPDATED updated; $GIT_PRESENT unchanged; $GIT_FAILED failed
    rockyou.txt:    $ROCKYOU_STATUS
    redkit CLI:     $CLI_STATUS ($REDKIT_BIN)
    Dotfiles:       $DOTFILES_CHANGED installed or refreshed; $((3 - DOTFILES_CHANGED)) already configured
    Login shell:    $SHELL_STATUS

    Python tools:   $PIPX_HOME (binaries in $PIPX_BIN_DIR)
    Git projects:   $TOOLS_DIR
    Wordlists:      $TOOLS_DIR/seclists, $WORDLISTS_DIR/rockyou.txt
    Documentation:  $DIR/TOOLS.txt

    Next: run redkit -h for commands and recommendations.
    Re-login (or run exec zsh), then initialize pass:
      gpg --full-generate-key
      pass init "<your-gpg-id>"
EOF
