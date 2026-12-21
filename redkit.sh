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

REDKIT_CONFIG_DIR="${REDKIT_CONFIG_DIR:-$HOME/.config/redkit}"
REDKIT_WORKSPACE="${REDKIT_WORKSPACE:-$HOME/redkit-workspace}"
REDKIT_LOG_ENABLED_FILE="$REDKIT_CONFIG_DIR/logging.enabled"
REDKIT_LOG_DIR="$REDKIT_WORKSPACE/logs"

is_live() {
    [ "${REDKIT_FORCE_LIVE:-0}" = 1 ] || [ -d /run/live ] || grep -qs 'boot=live' /proc/cmdline
}

usage() {
    cat <<EOF
redkit - console toolkit help and maintenance

Commands:
  redkit -h                 Show this overview
  redkit -s                 Show installed/pinned versions and system status
  redkit -T                 Show configured and built-in Tmux key bindings
  redkit tmux-alt on|off    Toggle direct Alt key bindings
  redkit -u                 Install missing components and enforce pins
  redkit upgrade            Snapshot and upgrade unpinned components
  redkit freeze             Record installed versions in pins.txt
  redkit rollback           Restore versions from pins.txt or a state file
  redkit snapshot           Save the current component state
  redkit log on|off         Enable or disable interactive session logging
  redkit doctor             Run read-only health checks

Use redkit <command> -h for complete command documentation.
For -u, -s and -T use, for example: redkit -u -h

Main scenarios:
  redkit -u
  redkit upgrade --dry-run
  redkit upgrade nxc sqlmap
  redkit freeze nxc
  redkit rollback nxc

Recommended upgrade ritual:
  1. Create a VM snapshot.
  2. redkit upgrade
  3. redkit doctor
  4. On failure: redkit rollback --state latest [name...]

Paths:
  Repository:    $DIR
  Pins:          $PINS_FILE
  Python tools:  $PIPX_HOME
  Git projects:  $TOOLS_DIR
  State files:   $STATE_DIR
  Documentation: $DIR/TOOLS.txt

Manual UFW workflow (redkit does not apply these commands):
  sudo ufw status verbose
  sudo ufw allow from 10.0.0.0/24 comment 'lab session'
  sudo ufw delete allow from 10.0.0.0/24

Manual hardening:
  sudo $DIR/hardening.sh    # Install packages only; apply no configuration
  sudo ufw default deny incoming
  sudo ufw default allow outgoing
  sudo ufw allow OpenSSH comment 'management access'
  sudo ufw enable
  sudo systemctl enable --now fail2ban

Use redkit only for systems and labs you are authorized to test.
EOF
}

usage_update() {
    cat <<'EOF'
redkit -u - install missing components and enforce pins

Syntax:
  redkit -u [--profile=container|vm|wsl|hardware] [--yes] [-v]

Arguments and flags:
  --profile=PROFILE  Force the environment profile instead of auto-detection.
  --yes              Accept the detected profile; redkit -u supplies it anyway.
  -v, --verbose      Show full apt, pipx and git output instead of compact output.
  -h, --help         Show this help without changing the system.

Behavior and side effects:
  Installs APT packages and missing pipx/git/gem components. Existing unpinned
  pipx packages and git clones are not upgraded. A mismatching pinned component
  is brought to its pinned version. Also refreshes the redkit symlink, dotfiles,
  login shell and profile-specific SSH/NetworkManager setup.
  APT versions are not pinned or rolled back.

Exit codes:
  0  All requested operations completed.
  1  Invalid arguments or at least one component failed.

Examples:
  redkit -u
  redkit -u --profile=vm
  redkit -u -v
EOF
}

usage_upgrade() {
    cat <<'EOF'
redkit upgrade - upgrade unpinned components

Syntax:
  redkit upgrade [--dry-run] [-v] [name...]

Arguments and flags:
  name...          Upgrade only these components; aliases such as nxc are allowed.
  --dry-run        Print installed/target/action without changing anything.
  -v, --verbose    Show full pipx and git output instead of compact output.
  -h, --help       Show this help without creating a snapshot.

Behavior and side effects:
  Creates /var/lib/redkit/state-<timestamp>.txt and updates the latest symlink
  before any actual upgrade. Pinned components are never upgraded. Without names
  all components are considered; with names all other components are untouched.
  The latest 10 state files are retained. APT packages are not upgraded here.

Live restriction:
  Upgrade is rejected inside Live. On a VM use upgrade -> doctor -> freeze ->
  commit pins.txt -> tag stable-* -> build-live.sh -> write a new Live USB.

Exit codes:
  0  The plan or all requested upgrades completed.
  1  Invalid input, target lookup failure, or a component failed.

Examples:
  redkit upgrade --dry-run
  redkit upgrade nxc sqlmap
  redkit upgrade -v mitmproxy
EOF
}

usage_freeze() {
    cat <<'EOF'
redkit freeze - record installed versions in pins.txt

Syntax:
  redkit freeze [name...]
  redkit freeze -h

Arguments and flags:
  name...       Freeze only these components; aliases such as nxc are allowed.
  -h, --help    Show this help without writing files.

Behavior and side effects:
  Without names, rewrites pins.txt with every installed component version.
  With names, replaces only those entries and preserves all other lines,
  including comments and blank lines. Creates pins.txt.bak before writing.
  Git clones use full commit hashes. Git-backed pipx packages use their VCS
  commit from direct_url.json. Missing components cannot be frozen selectively.

Exit codes:
  0  pins.txt was written successfully.
  1  Unknown, missing or unreadable component; no intended update is hidden.

Examples:
  redkit freeze
  redkit freeze nxc sqlmap
  redkit freeze mitmproxy
EOF
}

usage_rollback() {
    cat <<'EOF'
redkit rollback - restore component versions

Syntax:
  redkit rollback [-v] [name...]
  redkit rollback --state <file|latest> [-v] [name...]

Arguments and flags:
  name...           Roll back only these components; other components are untouched.
  --state FILE      Read versions from a state file instead of pins.txt.
                    "latest" resolves to /var/lib/redkit/latest.
  -v, --verbose     Show full pipx and git output instead of compact output.
  -h, --help        Show this help without changing components.

Behavior and side effects:
  Uses pipx install --force for Python packages and git checkout for clones.
  Reinstalls venv requirements after a git checkout. Without names all listed
  components with a target are considered; components without a target are skipped.
  APT is never rolled back. State rollback suggests freeze for the restored versions.
  Live rollback is rejected; rebuild the ISO from a known-good stable-* tag.

Exit codes:
  0  All requested rollbacks completed or had no target.
  1  Invalid input, missing state file, or a component failed.

Examples:
  redkit rollback nxc sqlmap
  redkit rollback --state latest
  redkit rollback --state latest nxc
EOF
}

usage_doctor() {
    cat <<'EOF'
redkit doctor - run read-only health checks

Syntax:
  redkit doctor
  redkit doctor -h

Arguments and flags:
  -h, --help  Show this help without running checks.

Behavior and side effects:
  Checks core command versions/help, deepce.sh, SecLists, rockyou.txt, the redkit
  symlink, component presence and installed/pinned agreement. Prints PASS or FAIL
  per check and a final summary. nxc is evaluated by its version output because
  it may exit 1 without a protocol. No files, services, or packages are changed.
  Doctor is supported in Live as a pre-deployment USB check.

Exit codes:
  0  Every check passed.
  1  At least one check failed or an argument was invalid.

Examples:
  redkit doctor
  redkit doctor && redkit freeze
EOF
}

usage_snapshot() {
    cat <<'EOF'
redkit snapshot - save the current component state

Syntax:
  redkit snapshot
  redkit snapshot -h

Arguments and flags:
  -h, --help  Show this help without creating a state file.

Behavior and side effects:
  Writes /var/lib/redkit/state-<timestamp>.txt with pipx versions, git commits,
  VCS commits for git-backed pipx packages and the redkit repository commit.
  Updates /var/lib/redkit/latest and retains only the latest 10 state files.
  Does not change installed components or pins.txt.

Exit codes:
  0  State was saved.
  1  Arguments were invalid or the state directory could not be written.

Examples:
  redkit snapshot
  redkit rollback --state latest
EOF
}

usage_status() {
    cat <<'EOF'
redkit -s - show system and component status

Syntax:
  redkit -s
  redkit -s -h

Arguments and flags:
  -h, --help  Show this help without querying the system.

Behavior and side effects:
  Prints repository paths, active/login shells, tool directories, an
  installed/pinned table with MISSING and MISMATCH markers, and UFW status.
  UFW inspection may use sudo. This command is read-only and works in Live.

Exit codes:
  0  Status was displayed, including when mismatches are present.
  1  Invalid arguments or a required status query failed.

Examples:
  redkit -s
  redkit -s | less
EOF
}

usage_tmux() {
    cat <<'EOF'
redkit -T - show the Tmux keymap

Syntax:
  redkit -T
  redkit --tmux
  redkit -T -h

Arguments and flags:
  -h, --help  Show this command help instead of the keymap.

Behavior and side effects:
  Prints custom and important built-in key bindings from the redkit Tmux setup.
  The command is read-only and does not start, stop, or reload a Tmux server.
  For the exact effective table of a running server, use tmux list-keys.

Exit codes:
  0  The keymap or help was displayed.
  1  An unsupported argument was supplied.

Examples:
  redkit -T
  redkit --tmux
  tmux list-keys -T copy-mode-vi
EOF
}

usage_tmux_alt() {
    cat <<'EOF'
redkit tmux-alt - enable or disable direct Alt key bindings

Syntax:
  redkit tmux-alt on
  redkit tmux-alt off
  redkit tmux-alt status
  redkit tmux-alt -h

Arguments and flags:
  on           Enable the direct Alt-based pane/window bindings.
  off          Disable them; prefix-based Vim navigation remains available.
  status       Show the current setting.
  -h, --help   Show this help without changing configuration.

Behavior and side effects:
  Creates or removes ~/.config/redkit/tmux-alt-bindings.conf and a disabled marker.
  The base ~/.tmux.conf sources that file only when it exists.
  Apply to a running server with: tmux source-file ~/.tmux.conf
  This is useful in WSL, where Alt+Enter may be reserved by the host terminal.
  setup.sh also asks about Alt bindings during an interactive installation.

Exit codes:
  0  The setting or status was applied/displayed.
  1  Invalid arguments or the configuration could not be written.

Examples:
  redkit tmux-alt off
  tmux source-file ~/.tmux.conf
  redkit tmux-alt on
  redkit tmux-alt status
EOF
}

usage_log() {
    cat <<'EOF'
redkit log - control interactive shell session logging

Syntax:
  redkit log on
  redkit log off
  redkit log status
  redkit log path
  redkit log -h

Arguments and flags:
  on           Enable logging for new interactive Zsh sessions.
  off          Disable logging for new sessions; existing logs are preserved.
  status       Show whether logging is enabled.
  path         Print the log directory.
  -h, --help   Show this help without changing configuration.

Behavior and side effects:
  on creates ~/.config/redkit/logging.enabled and ~/redkit-workspace/logs.
  off removes only the enable marker. New sessions started through script(1)
  record terminal input and output to session-<timestamp>-<pid>.log with mode 0600.
  Nested Tmux shells do not create additional logs; the outer session records Tmux.
  Configuration is per user. Run redkit log as the user who owns the sessions.
  Open a new Zsh session after changing the setting.
  Logs may contain passwords, tokens and other sensitive input. Review and protect
  the workspace accordingly; delete sensitive logs explicitly when no longer needed.

Exit codes:
  0  The requested setting or status was applied/displayed.
  1  Invalid arguments or the configuration could not be written.

Examples:
  redkit log on
  redkit log status
  redkit log off
  redkit log path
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

    if [ "$#" -gt 0 ]; then
        snapshot_create
    fi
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
Alt bindings: $(tmux_alt_is_enabled_for_home "$HOME" && echo enabled || echo disabled)
Toggle: redkit tmux-alt on|off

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

manage_tmux_alt() {
    local action="$1"
    case "$action" in
        on)
            tmux_alt_enable_for_home "$HOME"
            echo "Alt bindings enabled. Apply with: tmux source-file ~/.tmux.conf"
            ;;
        off)
            tmux_alt_disable_for_home "$HOME"
            echo "Alt bindings disabled. Apply with: tmux source-file ~/.tmux.conf"
            ;;
        status)
            if tmux_alt_is_enabled_for_home "$HOME"; then
                echo "Tmux Alt bindings: enabled"
            else
                echo "Tmux Alt bindings: disabled"
            fi
            ;;
        *)
            echo "Unknown tmux-alt action: $action" >&2
            echo "See redkit tmux-alt -h" >&2
            return 1
            ;;
    esac
}

manage_session_logging() {
    local action="$1"
    case "$action" in
        on)
            install -d -m 0700 "$REDKIT_CONFIG_DIR" "$REDKIT_LOG_DIR"
            : > "$REDKIT_LOG_ENABLED_FILE"
            chmod 0600 "$REDKIT_LOG_ENABLED_FILE"
            echo "Session logging enabled. Open a new Zsh session to start recording."
            echo "Log directory: $REDKIT_LOG_DIR"
            ;;
        off)
            rm -f -- "$REDKIT_LOG_ENABLED_FILE"
            echo "Session logging disabled for new sessions. Existing logs are preserved."
            ;;
        status)
            if [ -f "$REDKIT_LOG_ENABLED_FILE" ]; then
                echo "Session logging: enabled ($REDKIT_LOG_DIR)"
            else
                echo "Session logging: disabled"
            fi
            ;;
        path)
            printf '%s\n' "$REDKIT_LOG_DIR"
            ;;
        *)
            echo "Unknown log action: $action" >&2
            echo "See redkit log -h" >&2
            return 1
            ;;
    esac
}

show_status() {
    echo "redkit status"
    echo "  Repository:   $DIR"
    echo "  Lab network:  $LAB_NET"
    echo "  Active shell: ${SHELL:-unknown}"
    echo "  Login shell:  $(getent passwd "$(id -un)" | cut -d: -f7)"
    echo "  Python tools: $([ -d "$PIPX_HOME" ] && echo present || echo missing) ($PIPX_HOME)"
    echo "  Git projects: $([ -d "$TOOLS_DIR" ] && echo present || echo missing) ($TOOLS_DIR)"
    if [ -f "$REDKIT_LOG_ENABLED_FILE" ]; then
        echo "  Session log:  enabled ($REDKIT_LOG_DIR)"
    else
        echo "  Session log:  disabled"
    fi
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
        if [ "${1:-}" = -h ] || [ "${1:-}" = --help ]; then usage_status; exit 0; fi
        [ "$#" -eq 0 ] || { echo "Unknown argument for -s: $1" >&2; echo "See redkit -s -h" >&2; exit 1; }
        show_status
        ;;
    -T|--tmux)
        shift
        if [ "${1:-}" = -h ] || [ "${1:-}" = --help ]; then usage_tmux; exit 0; fi
        [ "$#" -eq 0 ] || { echo "Unknown argument for -T: $1" >&2; echo "See redkit -T -h" >&2; exit 1; }
        show_tmux_bindings
        ;;
    tmux-alt)
        shift
        if [ "${1:-}" = -h ] || [ "${1:-}" = --help ]; then usage_tmux_alt; exit 0; fi
        action="${1:-status}"
        [ "$#" -le 1 ] || { echo "Usage: redkit tmux-alt on|off|status" >&2; echo "See redkit tmux-alt -h" >&2; exit 1; }
        manage_tmux_alt "$action"
        ;;
    -u|--update)
        shift
        setup_args=()
        while [ "$#" -gt 0 ]; do
            case "$1" in
                -h|--help) usage_update; exit 0 ;;
                --profile=*|--yes|-v|--verbose) setup_args+=("$1") ;;
                *) echo "Unknown argument for -u: $1" >&2; echo "See redkit -u -h" >&2; exit 1 ;;
            esac
            shift
        done
        exec "$DIR/setup.sh" --yes "${setup_args[@]}"
        ;;
    upgrade)
        shift
        dry_run=0
        components=()
        while [ "$#" -gt 0 ]; do
            case "$1" in
                -h|--help) usage_upgrade; exit 0 ;;
                --dry-run) dry_run=1 ;;
                -v|--verbose) REDKIT_VERBOSE=1 ;;
                -*) echo "Unknown flag for upgrade: $1" >&2; echo "See redkit upgrade -h" >&2; exit 1 ;;
                *) components+=("$1") ;;
            esac
            shift
        done
        if is_live; then
            echo "Live is frozen: rebuild the ISO from pinned versions on another machine." >&2
            echo "Inside Live, use redkit doctor and redkit -s; do not upgrade components." >&2
            exit 1
        fi
        upgrade_components "$dry_run" "${components[@]}"
        ;;
    freeze)
        shift
        components=()
        while [ "$#" -gt 0 ]; do
            case "$1" in
                -h|--help) usage_freeze; exit 0 ;;
                -*) echo "Unknown flag for freeze: $1" >&2; echo "See redkit freeze -h" >&2; exit 1 ;;
                *) components+=("$1") ;;
            esac
            shift
        done
        freeze_components "${components[@]}"
        ;;
    rollback)
        shift
        state=""
        components=()
        while [ "$#" -gt 0 ]; do
            case "$1" in
                -h|--help) usage_rollback; exit 0 ;;
                --state)
                    [ "$#" -ge 2 ] || { echo "--state requires a file or latest" >&2; echo "See redkit rollback -h" >&2; exit 1; }
                    state="$2"
                    shift
                    ;;
                -v|--verbose) REDKIT_VERBOSE=1 ;;
                -*) echo "Unknown flag for rollback: $1" >&2; echo "See redkit rollback -h" >&2; exit 1 ;;
                *) components+=("$1") ;;
            esac
            shift
        done
        if is_live; then
            echo "Live rollback is disabled: rebuild the ISO from a known-good stable-* tag." >&2
            echo "Do not create a non-reproducible persistence layer by changing components." >&2
            exit 1
        fi
        rollback_components "$state" "${components[@]}"
        ;;
    snapshot)
        shift
        if [ "${1:-}" = -h ] || [ "${1:-}" = --help ]; then usage_snapshot; exit 0; fi
        [ "$#" -eq 0 ] || { echo "Unknown argument for snapshot: $1" >&2; echo "See redkit snapshot -h" >&2; exit 1; }
        snapshot_create
        ;;
    log)
        shift
        if [ "${1:-}" = -h ] || [ "${1:-}" = --help ]; then usage_log; exit 0; fi
        action="${1:-status}"
        [ "$#" -le 1 ] || { echo "Usage: redkit log on|off|status|path" >&2; echo "See redkit log -h" >&2; exit 1; }
        manage_session_logging "$action"
        ;;
    doctor)
        shift
        if [ "${1:-}" = -h ] || [ "${1:-}" = --help ]; then usage_doctor; exit 0; fi
        [ "$#" -eq 0 ] || { echo "Unknown argument for doctor: $1" >&2; echo "See redkit doctor -h" >&2; exit 1; }
        run_doctor
        ;;
    *)
        echo "Unknown option: $1" >&2
        echo "Run redkit -h for help." >&2
        exit 1
        ;;
esac
