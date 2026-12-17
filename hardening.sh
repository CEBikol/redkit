#!/bin/bash
# ============================================
# hardening.sh — baseline protection for the attacking machine.
# Run AFTER setup.sh, manually: sudo ./hardening.sh
#
# What it does (VM / hardware only):
#   - ufw: deny incoming, allow outgoing, allow SSH (keeps your access)
#   - fail2ban for sshd
#   - unattended-upgrades (security updates)
# WSL: unattended-upgrades only (perimeter is protected by Windows Firewall).
# Docker / Live: refuses — hardening makes no sense there.
#
# What it deliberately does NOT do:
#   - SSH key-only auth / PasswordAuthentication no — manual step:
#     set up the key, verify login, then disable passwords
#   - IPv6 is NOT disabled (required by mitm6)
#   - No sysctl hardening (forwarding, namespaces) — breaks pivot/containers
#
# Temporarily open the lab segment for Responder/reverse shells:
#   redkit -o [CIDR] / redkit -c [CIDR]  (installed by setup.sh)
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
[ "$(id -u)" -ne 0 ] && SUDO="sudo"

have_systemd() { command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; }

case "$PROFILE" in
    container)
        echo "Hardening does not apply inside a container: no systemd, updates = rebuild."
        echo "Protection is launch discipline: no --privileged, capabilities only as needed."
        exit 0
        ;;
    live)
        echo "Hardening is not needed in live: read-only system, no sshd installed."
        echo "Protection is LUKS on persistence and ports opened only during attacks."
        exit 0
        ;;
    wsl)
        echo ">>> WSL: installing unattended-upgrades only"
        $SUDO apt update && $SUDO apt install -y unattended-upgrades
        printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' \
            | $SUDO tee /etc/apt/apt.conf.d/20auto-upgrades >/dev/null
        echo ">>> WSL perimeter is protected by Windows Firewall; ufw is not enabled here."
        exit 0
        ;;
esac

# --- VM / hardware: full set ---
echo ">>> Packages: ufw, fail2ban, unattended-upgrades"
$SUDO apt update
DEBIAN_FRONTEND=noninteractive $SUDO apt install -y ufw fail2ban unattended-upgrades

echo ">>> Automatic security updates"
printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' \
    | $SUDO tee /etc/apt/apt.conf.d/20auto-upgrades >/dev/null

echo ">>> ufw: deny incoming / allow outgoing / allow SSH"
$SUDO ufw default deny incoming
$SUDO ufw default allow outgoing
$SUDO ufw allow OpenSSH comment 'management access'
$SUDO ufw --force enable

if have_systemd; then
    $SUDO systemctl enable --now fail2ban
else
    echo ">>> systemd is not active, fail2ban will start on next boot with systemd"
fi

cat <<EOF

>>> Done. Status: sudo ufw status verbose

SSH key-only auth — manual, in this order:
  1. On the host: ssh-copy-id user@this-machine
  2. Verify key login in a NEW session (keep the old one open)
  3. Only then: PasswordAuthentication no, PermitRootLogin no in /etc/ssh/sshd_config

During Responder / reverse-shell / mitm6, open the lab segment:
  redkit -o            # allow inbound from \$LAB_NET (default 192.168.56.0/24)
  redkit -o 10.0.0.0/24
  redkit -c 10.0.0.0/24
  redkit -s            # check UFW status
EOF
