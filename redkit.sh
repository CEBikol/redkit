#!/bin/bash
# redkit.sh — help, status and updates for an installed redkit environment.
set -euo pipefail

SCRIPT="$(readlink -f "${BASH_SOURCE[0]}")"
DIR="$(cd "$(dirname "$SCRIPT")" && pwd)"
LAB_NET="${LAB_NET:-192.168.56.0/24}"

SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    SUDO="sudo"
fi

usage() {
    cat <<EOF
redkit — console toolkit help and maintenance

Usage:
  redkit -h                 Show this help and the main recommendations
  redkit -s                 Show environment and UFW status (read-only)
  redkit -u [setup options] Update the installed toolkit (setup.sh --yes)

Paths:
  Repository:        $DIR
  Python tools:      /opt/pipx
  Git projects:      /opt/pentest-tools
  Documentation:     $DIR/TOOLS.txt

Updates and shell:
  redkit -u                  Install missing items and refresh the toolkit
  redkit -u --profile=vm     Force a profile for this update
  exec zsh                   Load the configured shell without re-login

System inspection with standard tools:
  systemctl status ssh --no-pager
  nmcli device status
  nmtui
  ip -br addr
  ip route
  df -h
  free -h
  # Perform the one-time VM network migration from the VM console, not SSH.
  # The commands are in TOOLS.txt.

Manual UFW workflow:
  sudo ufw status verbose
  sudo ufw allow from 10.0.0.0/24 comment 'lab session'
  # Perform only the authorized lab activity.
  sudo ufw delete allow from 10.0.0.0/24

  LAB_NET is currently $LAB_NET. Prefer an explicit CIDR or a single host (/32).
  Delete the same CIDR that was allowed. Opening a rule does not configure
  routes, NAT, listeners, or network interfaces. Stop listeners separately.

Manual hardening:
  sudo $DIR/hardening.sh
  # The script installs UFW, Fail2ban and unattended-upgrades only.
  # It does not change firewall rules, services, or update configuration.

  sudo ufw default deny incoming
  sudo ufw default allow outgoing
  sudo ufw allow OpenSSH comment 'management access'
  sudo ufw enable
  sudo systemctl enable --now fail2ban
  sudoedit /etc/apt/apt.conf.d/20auto-upgrades

  Review every command before applying it. Keep SSH access until key login
  has been verified in a new session. Do not disable IPv6 or apply generic
  sysctl hardening: that can break mitm6, pivoting, or containers.

Core installation checks:
  nxc --version              # Prints the version; may exit 1 without a protocol
  evil-winrm --version
  sqlmap --version
  mitmproxy --version
  ls /opt/pentest-tools

Local secrets:
  gpg --full-generate-key
  pass init "<your-gpg-id>"

Docker with layer-2 access:
  docker run -it --rm --network host --cap-add NET_RAW --cap-add NET_ADMIN pentest-kit

Safety:
  Use redkit only for systems and labs you are authorized to test.
  Use the standard system tools directly so their effects remain explicit.
EOF
}

show_status() {
    echo "redkit status"
    echo "  Repository:   $DIR"
    echo "  Lab network:  $LAB_NET"
    echo "  Active shell: ${SHELL:-unknown}"
    echo "  Login shell:  $(getent passwd "$(id -un)" | cut -d: -f7)"
    echo "  Python tools: $([ -d /opt/pipx ] && echo present || echo missing)"
    echo "  Git projects: $([ -d /opt/pentest-tools ] && echo present || echo missing)"
    if command -v ufw >/dev/null 2>&1; then
        echo
        if [ -n "$SUDO" ] && ! command -v sudo >/dev/null 2>&1; then
            echo "  UFW: installed; root or sudo is required to inspect its status"
        else
            $SUDO ufw status verbose
        fi
    else
        echo "  UFW:          not installed (see redkit -h for manual setup)"
    fi
}

case "${1:-}" in
    ''|-h|--help)
        usage
        ;;
    -s|--status)
        shift
        [ "$#" -eq 0 ] || { echo "Usage: redkit -s" >&2; exit 1; }
        show_status
        ;;
    -u|--update)
        shift
        exec "$DIR/setup.sh" --yes "$@"
        ;;
    *)
        echo "Unknown option: $1" >&2
        echo "Run redkit -h for help." >&2
        exit 1
        ;;
esac
