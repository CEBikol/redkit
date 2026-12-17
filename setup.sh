#!/bin/bash
# ============================================
# setup.sh — deploy the redkit console pentest kit on Debian.
#
# Usage:
#   ./setup.sh                    # auto-detect environment, ask for confirmation
#   ./setup.sh --yes              # auto-detect, no questions
#   ./setup.sh --profile=vm       # force: container | vm | wsl | hardware
#
# The script is idempotent: re-running installs what is missing,
# updates git clones and does not break what is already installed.
# ============================================
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLS_DIR=/opt/pentest-tools
WORDLISTS_DIR=/opt/pentest-tools/wordlists
export PIPX_HOME=/opt/pipx
export PIPX_BIN_DIR=/usr/local/bin

PROFILE=""
ASSUME_YES=0
for arg in "$@"; do
    case "$arg" in
        --profile=*) PROFILE="${arg#*=}" ;;
        --yes|-y)    ASSUME_YES=1 ;;
        *) echo "Unknown argument: $arg" >&2; exit 1 ;;
    esac
done

# ---------- Environment detection ----------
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
        # fallback for minimal systems without systemd (containers)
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

# ---------- Privileges ----------
SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    SUDO="sudo"
    command -v sudo >/dev/null || { echo "Root or sudo required" >&2; exit 1; }
fi

# ---------- APT components ----------
# Fresh netinst ships "main" only; some packages (e.g. nikto) live in non-free.
# Enable contrib/non-free/non-free-firmware in both formats.
echo ">>> Ensuring APT components: main contrib non-free non-free-firmware"
if [ -f /etc/apt/sources.list.d/debian.sources ]; then
    $SUDO sed -i -E '/^Components:/ s/.*/Components: main contrib non-free non-free-firmware/' \
        /etc/apt/sources.list.d/debian.sources
fi
if [ -f /etc/apt/sources.list ]; then
    $SUDO sed -i -E '/^deb / s/main.*/main contrib non-free non-free-firmware/' \
        /etc/apt/sources.list
fi

# ---------- apt ----------
echo ">>> Installing apt packages"
$SUDO apt update
mapfile -t PKGS < <(grep -hE '^[a-zA-Z0-9]' "$DIR/packages.txt")
case "$PROFILE" in
    vm)       mapfile -t EXTRA < <(grep -hE '^[a-zA-Z0-9]' "$DIR/packages.vm.txt"); PKGS+=("${EXTRA[@]}") ;;
    hardware) mapfile -t EXTRA < <(grep -hE '^[a-zA-Z0-9]' "$DIR/packages.hardware.txt"); PKGS+=("${EXTRA[@]}") ;;
esac
DEBIAN_FRONTEND=noninteractive $SUDO apt install -y --no-install-recommends "${PKGS[@]}"

# ---------- pipx ----------
echo ">>> Installing Python tools via pipx"
while IFS= read -r line; do
    pkg="${line%% *}"
    [ -z "$pkg" ] && continue
    if $SUDO env PIPX_HOME="$PIPX_HOME" PIPX_BIN_DIR="$PIPX_BIN_DIR" \
            pipx list --short 2>/dev/null | grep -q "^${pkg} "; then
        echo "    $pkg — already installed"
    else
        $SUDO env PIPX_HOME="$PIPX_HOME" PIPX_BIN_DIR="$PIPX_BIN_DIR" \
            pipx install "$pkg"
    fi
done < <(grep -E '^[a-zA-Z0-9]' "$DIR/pipx-tools.txt")

# ---------- evil-winrm (gem) ----------
echo ">>> evil-winrm"
if ! gem list -i evil-winrm >/dev/null 2>&1; then
    $SUDO gem install evil-winrm
fi

# ---------- git projects ----------
echo ">>> Installing git projects into $TOOLS_DIR"
$SUDO mkdir -p "$TOOLS_DIR" "$WORDLISTS_DIR"

clone_or_pull() { # $1 — url, $2 — target directory
    if [ -d "$2/.git" ]; then
        $SUDO git -C "$2" pull --ff-only || true
    else
        $SUDO git clone --depth 1 "$1" "$2"
    fi
}

while IFS='|' read -r name url kind entry; do
    case "$name" in ''|'#'*) continue ;; esac
    target="$TOOLS_DIR/$name"
    clone_or_pull "$url" "$target"
    case "$kind" in
        venv)
            if [ ! -d "$target/.venv" ]; then
                $SUDO python3 -m venv "$target/.venv"
            fi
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
        plain) ;; # clone only
    esac
done < "$DIR/git-tools.txt"

# ---------- rockyou ----------
if [ ! -f "$WORDLISTS_DIR/rockyou.txt" ]; then
    echo ">>> Downloading rockyou.txt (~133 MB)"
    $SUDO curl -fL --retry 2 -o "$WORDLISTS_DIR/rockyou.txt" \
        https://github.com/brannondorsey/naive-hashcat/releases/download/data/rockyou.txt \
        || echo "    Failed to download rockyou, can retry later"
fi

# ---------- dotfiles ----------
TARGET_USER="${SUDO_USER:-$USER}"
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
echo ">>> Dotfiles for $TARGET_USER"
for f in .zshrc .tmux.conf .vimrc; do
    ln -sf "$DIR/dotfiles/$f" "$TARGET_HOME/$f"
done

# ---------- Profile-specific actions ----------
case "$PROFILE" in
    vm)
        command -v systemctl >/dev/null && $SUDO systemctl enable --now ssh || true
        ;;
    hardware)
        command -v systemctl >/dev/null && $SUDO systemctl enable --now NetworkManager || true
        ;;
    wsl)
        echo ">>> Reminder: .wslconfig on the Windows side — see TOOLS.txt"
        ;;
esac

# ---------- zsh as default shell (except containers) ----------
if [ "$PROFILE" != container ] && [ "$(getent passwd "$TARGET_USER" | cut -d: -f7)" != /usr/bin/zsh ]; then
    $SUDO chsh -s /usr/bin/zsh "$TARGET_USER"
fi

cat <<EOF

>>> Done.
    Profile:        $PROFILE
    Python tools:   $PIPX_HOME (binaries in $PIPX_BIN_DIR)
    Git projects:   $TOOLS_DIR
    Wordlists:      $TOOLS_DIR/seclists, $WORDLISTS_DIR/rockyou.txt
    Documentation:  $DIR/TOOLS.txt

    Next: re-login (or run zsh), then initialize pass:
      gpg --full-generate-key
      pass init "<your-gpg-id>"
EOF
