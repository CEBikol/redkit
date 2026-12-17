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
source "$DIR/redkit-lib.sh"

usage() {
    cat <<EOF
redkit — console toolkit help and maintenance

Usage:
  redkit -h                 Show this help and the main recommendations
  redkit -s                 Show environment and UFW status (read-only)
  redkit -T                 Show configured and built-in Tmux key bindings
  redkit -u                 Install missing components and enforce pins
  redkit upgrade [--dry-run] [name...]
                            Snapshot state and upgrade unpinned components
  redkit freeze [name...]   Pin current component versions
  redkit rollback [name...] Restore versions from pins.txt
  redkit snapshot           Save the current component state
  redkit doctor             Run read-only health checks
  redkit -u [setup options] Install missing components (setup.sh --yes)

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

latest_component_target() {
    local component="$1" kind="${component%%:*}" name="${component#*:}" spec url
    if [ "$kind" = pipx ]; then
        spec="$(pipx_spec "$name")"
        if [[ "$spec" == git+* ]]; then
            url="${spec#git+}"
        else
            python3 - "$name" <<'PY'
import json
import urllib.request
import sys

with urllib.request.urlopen(f"https://pypi.org/pypi/{sys.argv[1]}/json", timeout=30) as response:
    print(json.load(response)["info"]["version"])
PY
            return
        fi
    else
        url="$(git_entry "$name")"
        url="${url%%|*}"
    fi
    git ls-remote "$url" HEAD | while read -r commit _; do printf '%s\n' "$commit"; done
}

dry_run_upgrade() {
    local component installed pin target current action
    local failed=0
    local -a components=("$@")
    printf '%-22s | %-20s | %-20s | %s\n' "Component" "Installed" "Target" "Plan"
    for component in "${components[@]}"; do
        installed="$(component_installed_version "$component" 2>/dev/null || true)"
        pin="$(component_pin_value "$component" 2>/dev/null || true)"
        target="${pin:-$(latest_component_target "$component" 2>/dev/null || echo unknown)}"
        current="$installed"
        if [ "${component%%:*}" = pipx ] && [[ "$(pipx_spec "${component#*:}")" == git+* ]] && [ -n "$installed" ]; then
            current="$(pipx_git_commit "${component#*:}")"
        fi
        if [ "$target" = unknown ] || [ -z "$target" ]; then
            action=failed
            failed=$((failed + 1))
        elif [ -z "$installed" ]; then
            action=install
        elif [ -n "$pin" ]; then
            if component_matches_pin "$component"; then action=skipped; else action="enforce pin"; fi
        elif [ "$current" = "$target" ]; then
            action=skipped
        else
            action=upgrade
        fi
        print_component_result "$component" "${installed:-missing}" "$target" "$action"
    done
    echo "Dry run only: no snapshot, package, repository, or file was changed."
    [ "$failed" -eq 0 ]
}

upgrade_components() {
    local dry_run="$1"
    shift
    local component failed=0 changed=0
    local -a components=()
    if [ "$#" -eq 0 ]; then
        mapfile -t components < <(component_list)
    else
        for component in "$@"; do
            components+=("$(component_resolve "$component")") || return 1
        done
    fi
    if [ "$dry_run" -eq 1 ]; then
        dry_run_upgrade "${components[@]}"
        return
    fi

    snapshot_create
    if [ "$#" -eq 0 ]; then
        if [ "$REDKIT_VERBOSE" = 1 ]; then
            exec "$DIR/setup.sh" --yes --upgrade --verbose
        else
            exec "$DIR/setup.sh" --yes --upgrade
        fi
    fi

    printf '%-22s | %-20s | %-20s | %s\n' "Component" "Installed" "Pinned/target" "Action"
    for component in "${components[@]}"; do
        if component_apply upgrade "$component"; then
            [ "$COMPONENT_ACTION" != skipped ] && changed=$((changed + 1))
        else
            failed=$((failed + 1))
        fi
    done
    echo "Upgrade complete: $changed changed, $failed failed."
    [ "$failed" -eq 0 ]
}

doctor_result() {
    local result="$1"
    shift
    if [ "$result" = PASS ]; then
        DOCTOR_PASSED=$((DOCTOR_PASSED + 1))
    else
        DOCTOR_FAILED=$((DOCTOR_FAILED + 1))
    fi
    printf '%s %s\n' "$result" "$*"
}

doctor_command() {
    local label="$1" output status=0
    shift
    output="$("$@" 2>&1)" || status=$?
    if [ "$status" -eq 0 ] && [ -n "$output" ]; then
        doctor_result PASS "$label"
    else
        doctor_result FAIL "$label (exit $status)"
    fi
}

run_doctor() {
    DOCTOR_PASSED=0
    DOCTOR_FAILED=0
    local output status=0 component installed pin

    output="$(nxc --version 2>&1)" || status=$?
    if [ -n "$output" ] && [[ "$output" =~ [0-9]+\.[0-9]+ ]]; then
        doctor_result PASS "nxc --version"
    else
        doctor_result FAIL "nxc --version"
    fi
    doctor_command "evil-winrm --version" evil-winrm --version
    doctor_command "sqlmap --version" sqlmap --version
    doctor_command "mitmproxy --version" mitmproxy --version
    doctor_command "responder -h" responder -h
    doctor_command "testssl.sh --help" testssl.sh --help

    if command -v deepce.sh >/dev/null 2>&1 || [ -x "$TOOLS_DIR/deepce/deepce.sh" ]; then
        doctor_result PASS "deepce.sh is present"
    else
        doctor_result FAIL "deepce.sh is missing"
    fi
    if [ -d "$TOOLS_DIR/seclists" ]; then
        doctor_result PASS "SecLists directory is present"
    else
        doctor_result FAIL "SecLists directory is missing"
    fi
    if [ -f "$WORDLISTS_DIR/rockyou.txt" ]; then
        doctor_result PASS "rockyou.txt is present"
    else
        doctor_result FAIL "rockyou.txt is missing"
    fi
    if [ -L "$REDKIT_BIN" ] && [ "$(readlink -f "$REDKIT_BIN")" = "$DIR/redkit.sh" ]; then
        doctor_result PASS "redkit symlink"
    else
        doctor_result FAIL "redkit symlink"
    fi

    while IFS= read -r component; do
        installed="$(component_installed_version "$component" 2>/dev/null || true)"
        pin="$(component_pin_value "$component" 2>/dev/null || true)"
        if [ -z "$installed" ]; then
            doctor_result FAIL "$component is missing"
        elif [ -n "$pin" ]; then
            if component_matches_pin "$component"; then
                doctor_result PASS "$component matches pin"
            else
                doctor_result FAIL "$component differs from pin ($installed != $pin)"
            fi
        else
            doctor_result PASS "$component is installed"
        fi
    done < <(component_list)

    echo "Doctor summary: $DOCTOR_PASSED passed, $DOCTOR_FAILED failed."
    [ "$DOCTOR_FAILED" -eq 0 ]
}

show_tmux_bindings() {
    cat <<EOF
Tmux key bindings
Configuration: $DIR/dotfiles/.tmux.conf

Modifier model:
  Ctrl+b                  Tmux prefix (built-in default)
  Alt                     WM-style modifier for direct bindings

Custom pane navigation:
  Alt+h / Alt+j / Alt+k / Alt+l
                          Focus left / down / up / right without the prefix
  Ctrl+b h/j/k/l          Same navigation with the prefix
  Alt+Shift+h/j/k/l       Resize the pane by five cells
  Alt+z                   Toggle pane zoom

Custom splits and windows:
  Ctrl+b v                Vertical split, preserving the current directory
  Ctrl+b s                Horizontal split, preserving the current directory
  Ctrl+b | / Ctrl+b -     Alternative vertical / horizontal splits
  Alt+t / Alt+Enter         New window in the current directory
  Alt+q                     Close the current window after confirmation
  Alt+1 ... Alt+9         Select window 1 ... 9
  Shift+Left / Right      Previous / next window

Custom configuration and copy mode:
  Alt+r / Ctrl+b r          Reload ~/.tmux.conf without restarting Tmux
  Ctrl+b [                Enter copy mode (built-in)
  v                       Begin selection in copy-mode-vi
  Ctrl+v                  Toggle rectangle selection in copy-mode-vi
  y                       Copy the selection and leave copy mode
  q                       Leave copy mode (built-in)

Useful built-in bindings retained:
  Ctrl+b % / Ctrl+b "     Vertical / horizontal split
  Ctrl+b arrow keys       Focus a pane
  Ctrl+b z                Toggle pane zoom
  Ctrl+b c                New window
  Ctrl+b n / Ctrl+b p     Next / previous window
  Ctrl+b x                Close a pane after confirmation
  Ctrl+b d                Detach from the session
  Ctrl+b ]                Paste the Tmux buffer
  Ctrl+b ?                List built-in and custom bindings

Mouse scrolling is enabled. Outside copy mode, the wheel scrolls the pane
history; in copy mode, the Vim-style bindings above apply.

Inspect the effective tables of a running Tmux server:
  tmux list-keys
  tmux list-keys -T copy-mode-vi
EOF
}

show_status() {
    echo "redkit status"
    echo "  Repository:   $DIR"
    echo "  Lab network:  $LAB_NET"
    echo "  Active shell: ${SHELL:-unknown}"
    echo "  Login shell:  $(getent passwd "$(id -un)" | cut -d: -f7)"
    echo "  Python tools: $([ -d "$PIPX_HOME" ] && echo present || echo missing) ($PIPX_HOME)"
    echo "  Git projects: $([ -d "$TOOLS_DIR" ] && echo present || echo missing) ($TOOLS_DIR)"
    echo
    printf '%-22s | %-20s | %-20s | %s\n' "Component" "Installed" "Pinned" "State"
    local component installed pin state
    while IFS= read -r component; do
        installed="$(component_installed_version "$component" 2>/dev/null || true)"
        pin="$(component_pin_value "$component" 2>/dev/null || true)"
        if [ -z "$installed" ]; then
            state=MISSING
        elif [ -z "$pin" ]; then
            state=unpinned
        elif component_matches_pin "$component"; then
            state=pinned
        else
            state=MISMATCH
        fi
        printf '%-22s | %-20s | %-20s | %s\n' "$component" "${installed:-missing}" "${pin:-none}" "$state"
    done < <(component_list)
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
    -T|--tmux)
        shift
        [ "$#" -eq 0 ] || { echo "Usage: redkit -T" >&2; exit 1; }
        show_tmux_bindings
        ;;
    -u|--update)
        shift
        exec "$DIR/setup.sh" --yes "$@"
        ;;
    upgrade)
        shift
        dry_run=0
        components=()
        while [ "$#" -gt 0 ]; do
            case "$1" in
                --dry-run) dry_run=1 ;;
                -v|--verbose) REDKIT_VERBOSE=1 ;;
                --*) echo "Unknown flag for upgrade: $1" >&2; echo "See redkit upgrade -h" >&2; exit 1 ;;
                *) components+=("$1") ;;
            esac
            shift
        done
        upgrade_components "$dry_run" "${components[@]}"
        ;;
    freeze)
        shift
        freeze_components "$@"
        ;;
    rollback)
        shift
        state=""
        if [ "${1:-}" = --state ]; then
            [ "$#" -ge 2 ] || { echo "Usage: redkit rollback --state <file> [name...]" >&2; exit 1; }
            state="$2"
            shift 2
        fi
        rollback_components "$state" "$@"
        ;;
    snapshot)
        shift
        [ "$#" -eq 0 ] || { echo "Usage: redkit snapshot" >&2; exit 1; }
        snapshot_create
        ;;
    doctor)
        shift
        [ "$#" -eq 0 ] || { echo "Usage: redkit doctor" >&2; exit 1; }
        run_doctor
        ;;
    *)
        echo "Unknown option: $1" >&2
        echo "Run redkit -h for help." >&2
        exit 1
        ;;
esac
