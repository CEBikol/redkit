#!/bin/bash
# ============================================
# hardening.sh — install baseline protection packages.
# Run AFTER setup.sh, manually: sudo ./hardening.sh
#
# VM / hardware: ufw, fail2ban, unattended-upgrades.
# WSL: unattended-upgrades only.
# Docker / Live: no packages installed.
#
# This script deliberately applies no configuration:
#   - no UFW rules, defaults, or activation
#   - no service enablement
#   - no automatic-update configuration
#   - no SSH, IPv6, or sysctl changes
# Review and apply the printed standard commands manually.
# ============================================
set -euo pipefail

detect_profile() {
    if [ -d /run/live ] || grep -qs 'boot=live' /proc/cmdline; then
        echo live; return
    fi
    if grep -qi microsoft /proc/version 2>/dev/null; then
        echo wsl; return
    fi
    if [ -f /.dockerenv ] || grep -qsE 'docker|kubepods|containerd|libpod' /proc/1/cgroup; then
        echo container; return
    fi
    if command -v systemd-detect-virt >/dev/null 2>&1 && systemd-detect-virt -q; then
        echo vm; return
    fi
    echo hardware
}

PROFILE="$(detect_profile)"
echo ">>> Environment: $PROFILE"

SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    SUDO="sudo"
    command -v sudo >/dev/null || { echo "Root or sudo required" >&2; exit 1; }
fi

case "$PROFILE" in
    container)
        echo "No packages installed: update and protect the container image instead."
        exit 0
        ;;
    live)
        echo "No packages installed: use LUKS persistence and review rules manually."
        exit 0
        ;;
    wsl)
        PKGS=(unattended-upgrades)
        ;;
    vm|hardware)
        PKGS=(ufw fail2ban unattended-upgrades)
        ;;
esac

echo ">>> Installing packages only: ${PKGS[*]}"
$SUDO apt update
$SUDO env DEBIAN_FRONTEND=noninteractive apt install -y "${PKGS[@]}"

cat <<EOF

>>> Package installation complete.
No firewall rules, services, or update configuration were changed.
EOF

if [ "$PROFILE" = wsl ]; then
    cat <<'EOF'
WSL perimeter filtering remains on the Windows side.
To configure automatic updates manually:
  sudoedit /etc/apt/apt.conf.d/20auto-upgrades
EOF
else
    cat <<'EOF'
Review and apply the standard commands manually:
  sudo ufw default deny incoming
  sudo ufw default allow outgoing
  sudo ufw allow OpenSSH comment 'management access'
  sudo ufw enable
  sudo systemctl enable --now fail2ban
  sudoedit /etc/apt/apt.conf.d/20auto-upgrades

Check the result:
  sudo ufw status verbose
  systemctl status fail2ban --no-pager

Temporary lab access (use the same CIDR when deleting the rule):
  sudo ufw allow from 192.168.56.0/24 comment 'lab session'
  sudo ufw delete allow from 192.168.56.0/24
EOF
fi

cat <<'EOF'
SSH key-only auth remains a separate manual step:
  1. On the host: ssh-copy-id user@this-machine
  2. Verify key login in a NEW session (keep the old one open)
  3. Only then edit PasswordAuthentication and PermitRootLogin in sshd_config

IPv6 and sysctl settings are not changed.
EOF
