# Shared component and version helpers for setup.sh and redkit.sh.

TOOLS_DIR="${REDKIT_TOOLS_DIR:-/opt/pentest-tools}"
WORDLISTS_DIR="$TOOLS_DIR/wordlists"
PIPX_HOME="${PIPX_HOME:-/opt/pipx}"
PIPX_BIN_DIR="${PIPX_BIN_DIR:-/usr/local/bin}"
PINS_FILE="${REDKIT_PINS_FILE:-$DIR/pins.txt}"
CHECKSUMS_FILE="${REDKIT_CHECKSUMS_FILE:-$DIR/checksums.txt}"
ROCKYOU_URL="${REDKIT_ROCKYOU_URL:-https://github.com/brannondorsey/naive-hashcat/releases/download/data/rockyou.txt}"
STATE_DIR="${REDKIT_STATE_DIR:-/var/lib/redkit}"
REDKIT_BIN="${REDKIT_BIN:-/usr/local/bin/redkit}"
REDKIT_VERBOSE="${REDKIT_VERBOSE:-0}"
SUDO="${SUDO:-}"
GIT_TERMINAL_PROMPT=0
export PIPX_HOME PIPX_BIN_DIR GIT_TERMINAL_PROMPT

component_list() {
    local line entry name
    while IFS= read -r line; do
        entry="${line%% *}"
        case "$entry" in ''|'#'*) continue ;; esac
        name="${entry%%|*}"
        printf 'pipx:%s\n' "$name"
    done < "$DIR/pipx-tools.txt"
    while IFS='|' read -r name _; do
        case "$name" in ''|'#'*) continue ;; esac
        printf 'git:%s\n' "$name"
    done < "$DIR/git-tools.txt"
}

tmux_alt_enable_for_home() {
    local home="$1" config_dir="$1/.config/redkit"
    mkdir -p "$config_dir"
    ln -sf "$DIR/dotfiles/tmux-alt.conf" "$config_dir/tmux-alt-bindings.conf"
    rm -f -- "$config_dir/tmux-alt-bindings.disabled"
}

tmux_alt_disable_for_home() {
    local home="$1" config_dir="$1/.config/redkit"
    mkdir -p "$config_dir"
    rm -f -- "$config_dir/tmux-alt-bindings.conf"
    : > "$config_dir/tmux-alt-bindings.disabled"
}

tmux_alt_is_enabled_for_home() {
    [ -f "$1/.config/redkit/tmux-alt-bindings.conf" ]
}

component_resolve() {
    local name="$1" entry entries
    case "$name" in
        nxc|nxcdb) name=netexec ;;
        certipy) name=certipy-ad ;;
        bloodhound-ce-python) name=bloodhound-ce ;;
    esac
    entries="$(component_list)"
    if [[ "$name" == *:* ]]; then
        if [ "${name%%:*}" = git ] && [ "${name#*:}" = netexec ]; then
            name="pipx:netexec"
        elif [ "${name%%:*}" = git ] && [ "${name#*:}" = enum4linux-ng ]; then
            name="pipx:enum4linux-ng"
        fi
        while IFS= read -r entry; do
            [ "$entry" = "$name" ] && { printf '%s\n' "$name"; return 0; }
        done <<< "$entries"
    else
        while IFS= read -r entry; do
            [ "${entry#*:}" = "$name" ] && { printf '%s\n' "$entry"; return 0; }
        done <<< "$entries"
    fi
    echo "Unknown component: $1" >&2
    return 1
}

pipx_spec() {
    local name="$1" line entry
    while IFS= read -r line; do
        entry="${line%% *}"
        case "$entry" in ''|'#'*) continue ;; esac
        if [ "${entry%%|*}" = "$name" ]; then
            if [[ "$entry" == *'|'* ]]; then
                printf '%s\n' "${entry#*|}"
            else
                printf '%s\n' "$name"
            fi
            return 0
        fi
    done < "$DIR/pipx-tools.txt"
    return 1
}

git_entry() {
    local name="$1"
    while IFS='|' read -r entry_name url kind entry; do
        [ "$entry_name" = "$name" ] || continue
        printf '%s|%s|%s\n' "$url" "$kind" "$entry"
        return 0
    done < "$DIR/git-tools.txt"
    return 1
}

pin_lookup() {
    local key="$1" line
    [ -f "$PINS_FILE" ] || return 1
    while IFS= read -r line; do
        case "$line" in ''|'#'*) continue ;; esac
        if [ "${line%%=*}" = "$key" ]; then
            printf '%s\n' "$line"
            return 0
        fi
    done < "$PINS_FILE"
    return 1
}

component_pin_entry() {
    local component="$1" kind="${component%%:*}" name="${component#*:}" spec
    if [ "$kind" = pipx ]; then
        spec="$(pipx_spec "$name")"
        if [[ "$spec" == git+* ]]; then
            pin_lookup "git:$name" && return 0
        fi
    fi
    pin_lookup "$kind:$name"
}

component_pin_value() {
    local entry
    entry="$(component_pin_entry "$1")" || return 1
    printf '%s\n' "${entry#*=}"
}

component_is_pinned() {
    component_pin_entry "$1" >/dev/null 2>&1
}

validate_pins() {
    local line key name entry known entries
    [ -f "$PINS_FILE" ] || return 0
    entries="$(component_list)"
    while IFS= read -r line; do
        case "$line" in ''|'#'*) continue ;; esac
        key="${line%%=*}"
        name="${key#*:}"
        known=0
        while IFS= read -r entry; do
            if [ "$entry" = "$key" ] || { [[ "$key" == git:* ]] && [ "$entry" = "pipx:$name" ]; }; then
                known=1
                break
            fi
        done <<< "$entries"
        [ "$known" -eq 1 ] || echo "WARNING: unknown pin $key" >&2
    done < "$PINS_FILE"
}

run_quiet() {
    local log status
    if [ "$REDKIT_VERBOSE" = 1 ]; then
        "$@"
        return
    fi
    log="$(mktemp "${TMPDIR:-/tmp}/redkit-command.XXXXXX")"
    status=0
    "$@" >"$log" 2>&1 || status=$?
    if [ "$status" -eq 0 ]; then
        rm -f -- "$log"
        return 0
    fi
    cat "$log" >&2
    rm -f -- "$log"
    return "$status"
}

pipx_installed_version() {
    local wanted="$1" name version entries
    entries="$($SUDO env GIT_TERMINAL_PROMPT=0 PIPX_HOME="$PIPX_HOME" PIPX_BIN_DIR="$PIPX_BIN_DIR" pipx list --short 2>/dev/null)"
    while read -r name version _; do
        [ "$name" = "$wanted" ] && { printf '%s\n' "$version"; return 0; }
    done <<< "$entries"
    return 1
}

pipx_git_commit() {
    local name="$1"
    $SUDO python3 - "$PIPX_HOME/venvs/$name" "$name" 2>/dev/null <<'PY'
import glob
import json
import os
import re
import sys

normalized = re.sub(r"[-_.]+", "_", sys.argv[2]).lower()
for path in glob.glob(os.path.join(sys.argv[1], "lib", "python*", "site-packages", "*.dist-info", "direct_url.json")):
    dist_name = os.path.basename(os.path.dirname(path)).split(".dist-info")[0].rsplit("-", 1)[0]
    dist_name = re.sub(r"[-_.]+", "_", dist_name).lower()
    if dist_name != normalized:
        continue
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
        commit = data.get("vcs_info", {}).get("commit_id")
        if commit:
            print(commit)
            break
    except (OSError, ValueError):
        pass
PY
}

pipx_git_requested_revision() {
    local name="$1"
    $SUDO python3 - "$PIPX_HOME/venvs/$name" "$name" 2>/dev/null <<'PY'
import glob
import json
import os
import re
import sys

normalized = re.sub(r"[-_.]+", "_", sys.argv[2]).lower()
for path in glob.glob(os.path.join(sys.argv[1], "lib", "python*", "site-packages", "*.dist-info", "direct_url.json")):
    dist_name = os.path.basename(os.path.dirname(path)).split(".dist-info")[0].rsplit("-", 1)[0]
    dist_name = re.sub(r"[-_.]+", "_", dist_name).lower()
    if dist_name != normalized:
        continue
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
        revision = data.get("vcs_info", {}).get("requested_revision")
        if revision:
            print(revision)
            break
    except (OSError, ValueError):
        pass
PY
}

git_cmd() {
    $SUDO env GIT_TERMINAL_PROMPT=0 git -c http.version=HTTP/1.1 "$@"
}

git_installed_commit() {
    git_cmd -C "$TOOLS_DIR/$1" rev-parse HEAD 2>/dev/null
}

component_installed_version() {
    local component="$1"
    case "${component%%:*}" in
        pipx) pipx_installed_version "${component#*:}" ;;
        git) git_installed_commit "${component#*:}" ;;
    esac
}

component_matches_pin() {
    local component="$1" pin="${2:-}" current kind name spec
    if [ -z "$pin" ]; then
        pin="$(component_pin_value "$component")" || return 1
    fi
    kind="${component%%:*}"
    name="${component#*:}"
    if [ "$kind" = pipx ]; then
        spec="$(pipx_spec "$name")"
        if [[ "$spec" == git+* ]]; then
            current="$(pipx_git_commit "$name")"
            [ -n "$current" ] || return 1
            [[ "$current" == "$pin"* ]] && return 0
            local requested
            requested="$(pipx_git_requested_revision "$name")"
            [ -n "$requested" ] && [ "$requested" = "$pin" ]
            return
        fi
        current="$(pipx_installed_version "$name")" || return 1
        [ "$current" = "$pin" ]
        return
    fi
    current="$(git_installed_commit "$name")" || return 1
    [[ "$current" == "$pin"* ]] && return 0
    local resolved
    resolved="$(git_cmd -C "$TOOLS_DIR/$name" rev-parse "${pin}^{commit}" 2>/dev/null || true)"
    [ -n "$resolved" ] && [ "$resolved" = "$current" ]
}

print_component_result() {
    local component="$1" from="$2" to="$3" action="$4"
    printf '%-22s | %-20s | %-20s | %s\n' "$component" "$from" "$to" "$action"
}

git_clone_retry() {
    local url="$1" target="$2" attempt
    for attempt in 1 2 3; do
        if run_quiet git_cmd clone --depth 1 "$url" "$target"; then
            return 0
        fi
        $SUDO rm -rf -- "$target"
        [ "$attempt" -lt 3 ] && sleep $((attempt * 2))
    done
    return 1
}

git_checkout_ref() {
    local target="$1" ref="$2"
    if git_cmd -C "$target" cat-file -e "${ref}^{commit}" 2>/dev/null; then
        run_quiet git_cmd -C "$target" checkout --detach "$ref"
    else
        local attempt
        for attempt in 1 2 3; do
            if run_quiet git_cmd -C "$target" fetch --depth 1 origin "$ref"; then
                run_quiet git_cmd -C "$target" checkout --detach FETCH_HEAD
                return
            fi
            [ "$attempt" -lt 3 ] && sleep $((attempt * 2))
        done
        return 1
    fi
}

git_post_install() {
    local name="$1" kind="$2" entry="$3" target="$TOOLS_DIR/$1"
    case "$kind" in
        venv)
            [ -d "$target/.venv" ] || run_quiet $SUDO python3 -m venv "$target/.venv" || return 1
            if [ -f "$target/requirements.txt" ]; then
                run_quiet $SUDO "$target/.venv/bin/pip" install -q -r "$target/requirements.txt" || return 1
            fi
            printf '#!/bin/sh\nexec %s/.venv/bin/python3 %s/%s "$@"\n' \
                "$target" "$target" "$entry" | $SUDO tee "$PIPX_BIN_DIR/$name" >/dev/null || return 1
            $SUDO chmod +x "$PIPX_BIN_DIR/$name"
            ;;
        script)
            printf '#!/bin/sh\nexec python3 %s/%s "$@"\n' \
                "$target" "$entry" | $SUDO tee "$PIPX_BIN_DIR/$name" >/dev/null || return 1
            $SUDO chmod +x "$PIPX_BIN_DIR/$name"
            ;;
        bash)
            $SUDO chmod +x "$target/$entry" || return 1
            $SUDO ln -sf "$target/$entry" "$PIPX_BIN_DIR/$entry"
            ;;
        plain) ;;
    esac
}

component_apply() {
    local mode="$1" component="$2" override="${3:-}"
    local kind name installed pin spec target url kind_git entry from to action
    local before_commit="" after_commit=""
    COMPONENT_ACTION=failed
    kind="${component%%:*}"
    name="${component#*:}"
    installed="$(component_installed_version "$component" 2>/dev/null || true)"
    from="${installed:-missing}"
    pin="$(component_pin_value "$component" 2>/dev/null || true)"
    if [ -n "$override" ]; then pin="$override"; fi
    to="${pin:-latest}"

    if [ "$kind" = pipx ]; then
        spec="$(pipx_spec "$name")"
        if [[ "$spec" == git+* ]] && [ -n "$installed" ]; then
            before_commit="$(pipx_git_commit "$name")"
        fi
        if [[ "$spec" == git+* ]]; then
            if [ -n "$pin" ] && [ -n "$installed" ] && component_matches_pin "$component" "$pin"; then
                COMPONENT_ACTION=skipped
                print_component_result "$component" "$from" "$pin" skipped
                return 0
            fi
            if [ -n "$installed" ] && [ -z "$pin" ] && [ "$mode" != upgrade ]; then
                COMPONENT_ACTION=skipped
                print_component_result "$component" "$from" none skipped
                return 0
            fi
        else
            if [ -n "$installed" ] && { { [ -n "$pin" ] && [ "$installed" = "$pin" ]; } || { [ -z "$pin" ] && [ "$mode" != upgrade ]; }; }; then
                COMPONENT_ACTION=skipped
                print_component_result "$component" "$from" "${pin:-none}" skipped
                return 0
            fi
        fi

        local install_spec="$spec"
        [ -n "$pin" ] && install_spec="$spec@$pin"
        if [[ "$spec" != git+* ]] && [ -n "$pin" ]; then install_spec="$name==$pin"; fi
        if [ "$mode" = upgrade ] && [ -n "$installed" ] && [ -z "$pin" ]; then
            if ! run_quiet $SUDO env GIT_TERMINAL_PROMPT=0 PIPX_HOME="$PIPX_HOME" PIPX_BIN_DIR="$PIPX_BIN_DIR" pipx upgrade "$name"; then
                print_component_result "$component" "$from" "$to" failed
                return 1
            fi
        elif [ -n "$installed" ]; then
            if ! run_quiet $SUDO env GIT_TERMINAL_PROMPT=0 PIPX_HOME="$PIPX_HOME" PIPX_BIN_DIR="$PIPX_BIN_DIR" pipx install --force "$install_spec"; then
                print_component_result "$component" "$from" "$to" failed
                return 1
            fi
        else
            if ! run_quiet $SUDO env GIT_TERMINAL_PROMPT=0 PIPX_HOME="$PIPX_HOME" PIPX_BIN_DIR="$PIPX_BIN_DIR" pipx install "$install_spec"; then
                print_component_result "$component" "$from" "$to" failed
                return 1
            fi
        fi
        to="$(pipx_installed_version "$name" 2>/dev/null || true)"
        if [ -z "$to" ]; then
            COMPONENT_ACTION=failed
            print_component_result "$component" "$from" "$to" failed
            return 1
        fi
        if [[ "$spec" == git+* ]]; then
            after_commit="$(pipx_git_commit "$name")"
        fi
        if [ "$mode" = rollback ]; then COMPONENT_ACTION="rolled back";
        elif [ -z "$installed" ]; then COMPONENT_ACTION=installed;
        elif [ "$from" = "$to" ] && [ "$before_commit" = "$after_commit" ]; then COMPONENT_ACTION=skipped;
        else COMPONENT_ACTION=updated; fi
        print_component_result "$component" "$from" "$to" "$COMPONENT_ACTION"
        return 0
    fi

    target="$TOOLS_DIR/$name"
    url="$(git_entry "$name")"
    kind_git="$(cut -d'|' -f2 <<< "$url")"
    entry="$(cut -d'|' -f3 <<< "$url")"
    url="${url%%|*}"
    local before="$installed" changed=0
    if [ ! -d "$target/.git" ]; then
        if [ -n "$pin" ]; then
            git_clone_retry "$url" "$target" && git_checkout_ref "$target" "$pin"
        else
            git_clone_retry "$url" "$target"
        fi || {
            print_component_result "$component" "$from" "$to" failed
            return 1
        }
        changed=1
    elif [ -n "$pin" ]; then
        local resolved current
        current="$(git_installed_commit "$name")"
        resolved="$(git_cmd -C "$target" rev-parse "${pin}^{commit}" 2>/dev/null || true)"
        if [[ "$current" != "$pin"* ]] && [ "$current" != "$resolved" ]; then
            if ! git_checkout_ref "$target" "$pin"; then
                print_component_result "$component" "$from" "$to" failed
                return 1
            fi
            changed=1
        fi
    elif [ "$mode" = upgrade ]; then
        if ! git_cmd -C "$target" symbolic-ref -q HEAD >/dev/null 2>&1; then
            local remote_default branch
            run_quiet git_cmd -C "$target" remote set-head origin --auto
            remote_default="$(git_cmd -C "$target" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || true)"
            branch="${remote_default#origin/}"
            if [ -z "$branch" ]; then
                print_component_result "$component" "$from" "$to" failed
                return 1
            fi
            if git_cmd -C "$target" show-ref --verify --quiet "refs/heads/$branch"; then
                run_quiet git_cmd -C "$target" checkout "$branch"
            else
                run_quiet git_cmd -C "$target" checkout -b "$branch" "origin/$branch"
            fi
        fi
        if ! run_quiet git_cmd -C "$target" pull --ff-only; then
            print_component_result "$component" "$from" "$to" failed
            return 1
        fi
        [ "$(git_installed_commit "$name")" != "$before" ] && changed=1
    fi
    if [ "$changed" -eq 1 ]; then
        if ! git_post_install "$name" "$kind_git" "$entry"; then
            print_component_result "$component" "$from" "$to" failed
            return 1
        fi
    fi
    to="$(git_installed_commit "$name" 2>/dev/null || true)"
    if [ -z "$to" ]; then
        COMPONENT_ACTION=failed
        print_component_result "$component" "${before:-missing}" "$to" failed
        return 1
    fi
    if [ "$changed" -eq 0 ]; then COMPONENT_ACTION=skipped;
    elif [ "$mode" = rollback ]; then COMPONENT_ACTION="rolled back";
    elif [ -z "$before" ]; then COMPONENT_ACTION=installed;
    else COMPONENT_ACTION=updated; fi
    print_component_result "$component" "${before:-missing}" "$to" "$COMPONENT_ACTION"
}

checksum_verify() {
    local file="$1" artifact="$2" expected actual line
    while IFS= read -r line; do
        case "$line" in ''|'#'*) continue ;; esac
        if [ "${line%%=*}" = "$artifact" ]; then
            expected="${line#*=}"
            break
        fi
    done < "$CHECKSUMS_FILE"
    if [ -z "${expected:-}" ]; then
        echo "No SHA-256 checksum for $artifact in $CHECKSUMS_FILE" >&2
        return 1
    fi
    actual="$(sha256sum "$file" | cut -d' ' -f1)"
    if [ "$actual" != "$expected" ]; then
        echo "SHA-256 mismatch for $artifact" >&2
        return 1
    fi
}

download_rockyou() {
    local temporary="$WORDLISTS_DIR/.rockyou.txt.$$"
    $SUDO mkdir -p "$WORDLISTS_DIR"
    if ! run_quiet $SUDO curl -fL --retry 2 -o "$temporary" "$ROCKYOU_URL"; then
        $SUDO rm -f -- "$temporary"
        return 1
    fi
    if ! checksum_verify "$temporary" rockyou.txt; then
        $SUDO rm -f -- "$temporary"
        return 1
    fi
    $SUDO install -m 0644 "$temporary" "$WORDLISTS_DIR/rockyou.txt"
    $SUDO rm -f -- "$temporary"
}

snapshot_create() {
    local stamp destination temporary component version commit spec
    $SUDO mkdir -p "$STATE_DIR"
    stamp="$(date -u +%Y%m%dT%H%M%S%N)"
    destination="$STATE_DIR/state-$stamp.txt"
    temporary="$(mktemp "${TMPDIR:-/tmp}/redkit-state.XXXXXX")"
    printf 'redkit=%s\n' "$(git -C "$DIR" rev-parse HEAD 2>/dev/null || echo unknown)" > "$temporary"
    while IFS= read -r component; do
        if [ "${component%%:*}" = pipx ]; then
            version="$(pipx_installed_version "${component#*:}" 2>/dev/null || true)"
            [ -n "$version" ] && printf '%s=%s\n' "$component" "$version" >> "$temporary"
            spec="$(pipx_spec "${component#*:}")"
            if [[ "$spec" == git+* ]]; then
                commit="$(pipx_git_commit "${component#*:}")"
                [ -n "$commit" ] && printf 'git:%s=%s\n' "${component#*:}" "$commit" >> "$temporary"
            fi
        else
            commit="$(git_installed_commit "${component#*:}" 2>/dev/null || true)"
            [ -n "$commit" ] && printf '%s=%s\n' "$component" "$commit" >> "$temporary"
        fi
    done < <(component_list)
    $SUDO install -m 0644 "$temporary" "$destination"
    rm -f -- "$temporary"
    $SUDO ln -sfn "$(basename "$destination")" "$STATE_DIR/latest"

    local -a states=()
    local index remove_count
    mapfile -t states < <(find "$STATE_DIR" -maxdepth 1 -type f -name 'state-*.txt' | sort)
    remove_count=$((${#states[@]} - 10))
    for ((index = 0; index < remove_count; index++)); do
        $SUDO rm -f -- "${states[$index]}"
    done
    printf '%s\n' "$destination"
}

state_file_resolve() {
    local requested="$1"
    if [ "$requested" = latest ]; then
        printf '%s\n' "$STATE_DIR/latest"
    elif [[ "$requested" = /* ]]; then
        printf '%s\n' "$requested"
    elif [ -f "$requested" ]; then
        readlink -f "$requested"
    else
        printf '%s\n' "$STATE_DIR/$requested"
    fi
}

state_lookup() {
    local file="$1" key="$2" line
    [ -f "$file" ] || return 2
    [ -r "$file" ] || return 2
    while IFS= read -r line; do
        case "$line" in ''|'#'*) continue ;; esac
        if [ "${line%%=*}" = "$key" ]; then
            printf '%s\n' "${line#*=}"
            return 0
        fi
    done < "$file"
    return 1
}

state_component_value() {
    local file="$1" component="$2" name="${component#*:}" spec
    if [ "${component%%:*}" = pipx ]; then
        spec="$(pipx_spec "$name")"
        if [[ "$spec" == git+* ]]; then
            state_lookup "$file" "git:$name" && return 0
        fi
    fi
    state_lookup "$file" "$component"
}

freeze_components() {
    local full=0 component installed spec commit entry line key skip
    local -a components=() entries=() frozen_components=()
    if [ "$#" -eq 0 ]; then
        full=1
        mapfile -t components < <(component_list)
    else
        for component in "$@"; do
            components+=("$(component_resolve "$component")") || return 1
        done
    fi

    for component in "${components[@]}"; do
        installed="$(component_installed_version "$component" 2>/dev/null || true)"
        if [ -z "$installed" ]; then
            if [ "$full" -eq 1 ]; then
                continue
            fi
            echo "Cannot freeze $component: component is not installed" >&2
            return 1
        fi
        if [ "${component%%:*}" = pipx ]; then
            spec="$(pipx_spec "${component#*:}")"
            if [[ "$spec" == git+* ]]; then
                commit="$(pipx_git_commit "${component#*:}")"
                if [ -z "$commit" ]; then
                    echo "Cannot freeze $component: VCS commit is unknown; add git:${component#*:}=<ref> manually" >&2
                    return 1
                fi
                entry="git:${component#*:}=$commit"
            else
                entry="pipx:${component#*:}=$installed"
            fi
        else
            entry="git:${component#*:}=$installed"
        fi
        entries+=("$entry")
        frozen_components+=("$component")
    done

    local temporary
    temporary="$(mktemp "${TMPDIR:-/tmp}/redkit-pins.XXXXXX")"
    if [ "$full" -eq 1 ]; then
        cat > "$temporary" <<'EOF'
# redkit frozen component versions.
# Generated by redkit freeze. Edit pins manually or refreeze intentionally.
# APT packages are not pinned.
EOF
    else
        while IFS= read -r line; do
            key="${line%%=*}"
            skip=0
            for entry in "${entries[@]}"; do
                [ "$key" = "${entry%%=*}" ] && skip=1
            done
            [ "$skip" -eq 1 ] || printf '%s\n' "$line" >> "$temporary"
        done < "$PINS_FILE"
    fi
    for entry in "${entries[@]}"; do
        printf '%s\n' "$entry" >> "$temporary"
    done

    cp "$PINS_FILE" "$PINS_FILE.bak"
    chmod 0644 "$temporary"
    mv "$temporary" "$PINS_FILE"

    printf '%-22s | %-20s | %-20s | %s\n' "Component" "Installed" "Pinned" "Action"
    local index
    for index in "${!entries[@]}"; do
        component="${frozen_components[$index]}"
        entry="${entries[$index]}"
        [ -n "$entry" ] || continue
        print_component_result "$component" "$(component_installed_version "$component")" "${entry#*=}" pinned
    done
    echo "Pinned ${#entries[@]} components. Backup: $PINS_FILE.bak"
}

rollback_components() {
    local requested_state="$1"
    shift
    local state_file="" component target installed
    local failed=0 changed=0
    local -a components=()
    if [ -n "$requested_state" ]; then
        state_file="$(state_file_resolve "$requested_state")"
        if [ ! -f "$state_file" ]; then
            echo "State file not found: $state_file" >&2
            return 1
        fi
        if [ ! -r "$state_file" ]; then
            echo "State file not readable: $state_file" >&2
            return 1
        fi
        if ! grep -qE '^(redkit|pipx:[^=]+|git:[^=]+)=.' "$state_file"; then
            echo "State file has no valid records: $state_file" >&2
            return 1
        fi
    fi
    if [ "$#" -eq 0 ]; then
        mapfile -t components < <(component_list)
    else
        for component in "$@"; do
            components+=("$(component_resolve "$component")") || return 1
        done
    fi

    printf '%-22s | %-20s | %-20s | %s\n' "Component" "Installed" "Pinned/target" "Action"
    for component in "${components[@]}"; do
        if [ -n "$state_file" ]; then
            target="$(state_component_value "$state_file" "$component" 2>/dev/null || true)"
        else
            target="$(component_pin_value "$component" 2>/dev/null || true)"
        fi
        installed="$(component_installed_version "$component" 2>/dev/null || true)"
        if [ -z "$target" ]; then
            print_component_result "$component" "${installed:-missing}" none skipped
            continue
        fi
        if component_apply rollback "$component" "$target"; then
            [ "$COMPONENT_ACTION" != skipped ] && changed=$((changed + 1))
        else
            failed=$((failed + 1))
        fi
    done
    echo "Rollback complete: $changed changed, $failed failed."
    if [ -n "$state_file" ]; then
        echo "To pin the restored versions, run redkit freeze with the same component names."
    fi
    [ "$failed" -eq 0 ]
}
