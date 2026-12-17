#!/bin/bash
# redkit.sh — command-line helper for an installed redkit environment.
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
redkit — console toolkit helper

Usage:
  redkit -h                 Show this help and the main recommendations
  redkit -o [CIDR]          Allow inbound traffic from the lab network
  redkit -c [CIDR]          Remove the inbound lab network rule
  redkit -s                 Show environment and UFW status
  redkit -u [setup options] Update the installed toolkit (setup.sh --yes)
  redkit -H                 Run the optional hardening script

Defaults and paths:
  Lab network:       $LAB_NET (override with LAB_NET or an explicit CIDR)
  Repository:        $DIR
  Python tools:      /opt/pipx
  Git projects:      /opt/pentest-tools
  Documentation:     $DIR/TOOLS.txt

Typical authorized lab session:
  redkit -s
  redkit -o 10.0.0.0/24
  # Run only the required lab tools and listeners.
  redkit -c 10.0.0.0/24

  Open and close the lab network immediately before and after the activity.
  Without an argument, -o and -c use LAB_NET. Keep the management SSH rule.

First-time setup and maintenance:
  redkit -u                  Install missing items and refresh the toolkit
  redkit -u --profile=vm     Force a profile for this update
  redkit -H                  Enable UFW, Fail2ban and security updates
  exec zsh                   Load the configured shell without re-login

Network checks and interactive configuration:
  nmcli device status
  nmtui
  # The one-time VM migration from /etc/network/interfaces is in TOOLS.txt.
  # Perform that migration from the VM console, not over SSH.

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
  Do not leave lab firewall rules open after the session.
EOF
}

require_ufw() {
    if ! command -v ufw >/dev/null 2>&1; then
        echo "UFW is not installed. Run redkit -H on VM or hardware first." >&2
        exit 1
    fi
    if [ -n "$SUDO" ] && ! command -v sudo >/dev/null 2>&1; then
        echo "Root or sudo is required to manage UFW." >&2
        exit 1
    fi
}

lab_open() {
    [ "$#" -le 1 ] || { echo "Usage: redkit -o [CIDR]" >&2; exit 1; }
    local cidr="${1:-$LAB_NET}"
    require_ufw
    $SUDO ufw allow from "$cidr" comment 'redkit lab session'
    echo "Inbound lab access opened for $cidr."
    echo "Close it after the session: redkit -c $cidr"
}

lab_close() {
    [ "$#" -le 1 ] || { echo "Usage: redkit -c [CIDR]" >&2; exit 1; }
    local cidr="${1:-$LAB_NET}"
    require_ufw
    $SUDO ufw delete allow from "$cidr"
    echo "Inbound lab access closed for $cidr."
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
        $SUDO ufw status verbose
    else
        echo "  UFW:          not installed (run redkit -H on VM or hardware)"
    fi
}

case "${1:-}" in
    ''|-h|--help)
        usage
        ;;
    -o|--open)
        shift
        lab_open "$@"
        ;;
    -c|--close)
        shift
        lab_close "$@"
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
    -H|--hardening)
        shift
        [ "$#" -eq 0 ] || { echo "Usage: redkit -H" >&2; exit 1; }
        exec "$DIR/hardening.sh"
        ;;
    *)
        echo "Unknown option: $1" >&2
        echo "Run redkit -h for help." >&2
        exit 1
        ;;
esac
