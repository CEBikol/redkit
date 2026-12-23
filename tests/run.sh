#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/redkit-tests.XXXXXX")"
PASSED=0
TMUX_SOCKET="redkit-test-$$"
cleanup() {
    if command -v tmux >/dev/null 2>&1; then
        tmux -L "$TMUX_SOCKET" kill-server >/dev/null 2>&1 || true
    fi
    rm -rf -- "$TEST_ROOT"
}
trap cleanup EXIT

pass() {
    PASSED=$((PASSED + 1))
    printf 'PASS %s\n' "$1"
}

fail() {
    printf 'FAIL %s\n' "$1" >&2
    exit 1
}

assert_file_contains() {
    grep -q "$2" "$1" || fail "$2 not found in $1"
}

bash -n "$ROOT/setup.sh" "$ROOT/redkit.sh" "$ROOT/redkit-lib.sh" "$ROOT/hardening.sh" "$ROOT/live/build-live.sh"
sh -n "$ROOT/live/hooks/0099-redkit-seclists.chroot" "$ROOT/live/hooks/0100-redkit.chroot" "$ROOT/live/live-config/9999-redkit-zsh"
zsh -n "$ROOT/dotfiles/.zshrc"
[ -f "$ROOT/.dockerignore" ]
python3 - "$ROOT/dotfiles/.zshrc" <<'PY'
from pathlib import Path
import sys
text = Path(sys.argv[1]).read_text()
assert text.index('zsh-syntax-highlighting.zsh') > text.index('key-bindings.zsh')
PY
pass "syntax and dockerignore"

for command in -u upgrade freeze rollback doctor snapshot -s -T tmux-alt log; do
    safe="${command//-/}"
    "$ROOT/redkit.sh" "$command" -h > "$TEST_ROOT/$safe-help.txt"
    python3 - "$TEST_ROOT/$safe-help.txt" <<'PY'
from pathlib import Path
import sys
raw = Path(sys.argv[1]).read_bytes()
assert all(byte < 128 for byte in raw)
text = raw.decode('ascii')
for section in ('Syntax:', 'Arguments and flags:', 'Behavior and side effects:', 'Exit codes:', 'Examples:'):
    assert section in text, section
PY
done
pass "ASCII help for every command"

HOME_DIR="$TEST_ROOT/home"
mkdir -p "$HOME_DIR"
export HOME="$HOME_DIR"
"$ROOT/redkit.sh" log on >/dev/null
[ -f "$HOME/.config/redkit/logging.enabled" ]
"$ROOT/redkit.sh" log status | grep -q enabled
"$ROOT/redkit.sh" log off >/dev/null
[ ! -e "$HOME/.config/redkit/logging.enabled" ]
pass "logging toggles"

"$ROOT/redkit.sh" tmux-alt on >/dev/null
[ -f "$HOME/.config/redkit/tmux-alt-bindings.conf" ]
"$ROOT/redkit.sh" tmux-alt off >/dev/null
[ ! -e "$HOME/.config/redkit/tmux-alt-bindings.conf" ]
[ -f "$HOME/.config/redkit/tmux-alt-bindings.disabled" ]
"$ROOT/redkit.sh" -T | grep -q 'Alt bindings: disabled'
"$ROOT/redkit.sh" tmux-alt on >/dev/null
pass "Alt binding toggles and help status"
bash "$ROOT/tests/setup-alt.sh"
pass "setup Alt prompt and disabled-state preservation"
bash "$ROOT/tests/live-layout.sh"
pass "Live skeleton contains the user Alt binding configuration"

cp "$ROOT/dotfiles/.zshrc" "$HOME/.zshrc"
"$ROOT/redkit.sh" log on >/dev/null
printf 'exit\n' | HOME="$HOME" script -q -c 'zsh -i' /dev/null >/dev/null 2>&1
log_count="$(find "$HOME/redkit-workspace/logs" -type f -name 'session-*.log' | wc -l)"
[ "$log_count" -eq 1 ] || fail "expected one session log, got $log_count"
"$ROOT/redkit.sh" log off >/dev/null
printf 'exit\n' | HOME="$HOME" script -q -c 'zsh -i' /dev/null >/dev/null 2>&1
second_count="$(find "$HOME/redkit-workspace/logs" -type f -name 'session-*.log' | wc -l)"
[ "$second_count" -eq 1 ] || fail "logging continued after disable"
pass "automatic session recording and disable behavior"

FIXTURE="$TEST_ROOT/repo"
mkdir -p "$FIXTURE" "$TEST_ROOT/bin"
cat > "$FIXTURE/pipx-tools.txt" <<'EOF'
demo
ghost
netexec|git+https://example.invalid/netexec.git
EOF
cat > "$FIXTURE/git-tools.txt" <<EOF
demo-git|file://$TEST_ROOT/origin|plain|
pinned-git|file://$TEST_ROOT/origin|plain|
ghost-git|file://$TEST_ROOT/ghost|plain|
EOF
printf '# test pins\n' > "$FIXTURE/pins.txt"
cat > "$TEST_ROOT/bin/pipx" <<'EOF'
#!/bin/bash
set -euo pipefail
cmd="${1:-}"
[ "$#" -eq 0 ] || shift
case "$cmd" in
    list)
        while IFS= read -r line; do printf '%s\n' "$line"; done < "$REDKIT_TEST_STATE"
        ;;
    install)
        spec="${!#}"
        [ "$spec" = demo==1.0.0 ] || exit 1
        printf 'demo 1.0.0\nnetexec 1.4.0\n' > "$REDKIT_TEST_STATE"
        ;;
    upgrade)
        [ "${1:-}" = demo ] || exit 1
        printf 'demo 2.0.0\nnetexec 1.4.0\n' > "$REDKIT_TEST_STATE"
        ;;
esac
EOF
chmod +x "$TEST_ROOT/bin/pipx"
cat > "$TEST_ROOT/bin/sudo" <<'EOF'
#!/bin/bash
exec "$@"
EOF
chmod +x "$TEST_ROOT/bin/sudo"
cat > "$TEST_ROOT/bin/infocmp" <<'EOF'
#!/bin/bash
[ "${1:-}" != xterm-kitty ]
EOF
chmod +x "$TEST_ROOT/bin/infocmp"
export PATH="$TEST_ROOT/bin:$PATH"
ZDOTDIR="$HOME" TERM=xterm-kitty zsh -ic 'printf "%s\n" "$TERM"' > "$TEST_ROOT/term-fallback.txt"
grep -q 'xterm-256color' "$TEST_ROOT/term-fallback.txt"
ZDOTDIR="$HOME" TERM=dumb zsh -ic 'printf "%s\n" "$TERM"' > "$TEST_ROOT/term-dumb.txt"
grep -q 'dumb' "$TEST_ROOT/term-dumb.txt"
pass "unknown SSH terminfo falls back without changing dumb terminals"
export REDKIT_TEST_STATE="$TEST_ROOT/pipx-state.txt"
export REDKIT_TOOLS_DIR="$TEST_ROOT/tools"
export REDKIT_PINS_FILE="$FIXTURE/pins.txt"
export REDKIT_STATE_DIR="$TEST_ROOT/state"
export PIPX_HOME="$TEST_ROOT/pipx"
export PIPX_BIN_DIR="$TEST_ROOT/bin-output"
printf 'demo 1.0.0\nnetexec 1.4.0\n' > "$REDKIT_TEST_STATE"

mkdir -p "$TEST_ROOT/origin"
git init -q -b main "$TEST_ROOT/origin"
printf 'one\n' > "$TEST_ROOT/origin/data.txt"
git -C "$TEST_ROOT/origin" add data.txt
git -C "$TEST_ROOT/origin" -c user.name=Test -c user.email=test@example.invalid commit -q -m one
COMMIT_A="$(git -C "$TEST_ROOT/origin" rev-parse HEAD)"
mkdir -p "$PIPX_HOME/venvs/netexec/lib/python3/site-packages/netexec-0.dist-info"
mkdir -p "$PIPX_HOME/venvs/netexec/lib/python3/site-packages/impacket-0.dist-info"
printf '{"url":"https://example.invalid/impacket","vcs_info":{"commit_id":"9999999999999999999999999999999999999999"}}\n' > "$PIPX_HOME/venvs/netexec/lib/python3/site-packages/impacket-0.dist-info/direct_url.json"
printf '{"url":"git+https://example.invalid/netexec.git","vcs_info":{"commit_id":"%s","requested_revision":"v1.4.0"}}\n' "$COMMIT_A" > "$PIPX_HOME/venvs/netexec/lib/python3/site-packages/netexec-0.dist-info/direct_url.json"

DIR="$FIXTURE"
SUDO=""
source "$ROOT/redkit-lib.sh"
printf 'git:netexec=v1.4.0\n' > "$REDKIT_PINS_FILE"
component_matches_pin pipx:netexec
component_matches_pin pipx:netexec "$COMMIT_A"
component_matches_pin pipx:netexec "${COMMIT_A:0:8}"
component_apply install pipx:netexec >/dev/null
[ "$COMPONENT_ACTION" = skipped ]
pass "Git tag and full/short hash pin matching"

if component_apply install pipx:ghost >/dev/null 2>&1; then
    fail "missing pipx package was reported as installed"
fi
[ "$COMPONENT_ACTION" = failed ]
pass "pipx success exit without an installed package is rejected"

component_apply install git:demo-git >/dev/null
[ "$(git_installed_commit demo-git)" = "$COMMIT_A" ]
printf 'two\n' >> "$TEST_ROOT/origin/data.txt"
git -C "$TEST_ROOT/origin" add data.txt
git -C "$TEST_ROOT/origin" -c user.name=Test -c user.email=test@example.invalid commit -q -m two
COMMIT_B="$(git -C "$TEST_ROOT/origin" rev-parse HEAD)"
component_apply install git:demo-git >/dev/null
[ "$(git_installed_commit demo-git)" = "$COMMIT_A" ]
pass "install-missing does not pull"

printf 'git:pinned-git=%s\n' "$COMMIT_A" > "$REDKIT_PINS_FILE"
component_apply install git:pinned-git >/dev/null
[ "$(git_installed_commit pinned-git)" = "$COMMIT_A" ]
[ "$(git_cmd -C "$TOOLS_DIR/pinned-git" rev-parse --is-shallow-repository)" = true ]
: > "$REDKIT_PINS_FILE"
pass "pinned clone uses shallow fetch of the exact commit"

cp "$ROOT/redkit.sh" "$ROOT/redkit-lib.sh" "$FIXTURE/"
chmod +x "$FIXTURE/redkit.sh"
dry_output="$("$FIXTURE/redkit.sh" upgrade --dry-run demo-git)"
[ "$(git_installed_commit demo-git)" = "$COMMIT_A" ]
[ ! -e "$REDKIT_STATE_DIR" ]
grep -q upgrade <<< "$dry_output"
pass "dry-run has no side effects"

component_apply upgrade git:demo-git >/dev/null
[ "$(git_installed_commit demo-git)" = "$COMMIT_B" ]
pass "explicit upgrade pulls unpinned clone"

snapshot_create > /dev/null
latest="$(readlink -f "$REDKIT_STATE_DIR/latest")"
[ "$(stat -c '%a' "$latest")" = 644 ]
[ -r "$latest" ]
printf 'demo 2.0.0\nnetexec 1.4.0\n' > "$REDKIT_TEST_STATE"
rollback_components latest >/dev/null
[ "$(pipx_installed_version demo)" = 1.0.0 ]
chmod 000 "$latest"
if rollback_components latest >/dev/null 2>&1; then
    fail "unreadable state was accepted"
fi
chmod 0644 "$latest"
printf 'corrupt\n' > "$latest"
if rollback_components latest >/dev/null 2>&1; then
    fail "corrupt state was accepted"
fi
pass "state readability and rollback validation"

printf 'rockyou fixture\n' > "$TEST_ROOT/rockyou-source.txt"
good_hash="$(sha256sum "$TEST_ROOT/rockyou-source.txt" | cut -d' ' -f1)"
printf 'rockyou.txt=%s\n' "$good_hash" > "$TEST_ROOT/checksums.txt"
CHECKSUMS_FILE="$TEST_ROOT/checksums.txt"
ROCKYOU_URL="file://$TEST_ROOT/rockyou-source.txt"
download_rockyou
[ -f "$WORDLISTS_DIR/rockyou.txt" ]
rm -- "$WORDLISTS_DIR/rockyou.txt"
printf 'rockyou.txt=0000000000000000000000000000000000000000000000000000000000000000\n' > "$TEST_ROOT/checksums.txt"
if download_rockyou >/dev/null 2>&1; then
    fail "checksum mismatch was accepted"
fi
[ ! -e "$WORDLISTS_DIR/rockyou.txt" ]
pass "artifact checksum success and mismatch rejection"

printf 'git:unknown=abc\n' > "$REDKIT_PINS_FILE"
validate_pins 2> "$TEST_ROOT/pins-error.txt" || true
assert_file_contains "$TEST_ROOT/pins-error.txt" 'WARNING: unknown pin'
if grep -q 'Broken pipe' "$TEST_ROOT/pins-error.txt"; then
    fail "Broken pipe in validate_pins"
fi
component_resolve nxc > /dev/null 2> "$TEST_ROOT/resolve-error.txt"
if [ -s "$TEST_ROOT/resolve-error.txt" ]; then
    cat "$TEST_ROOT/resolve-error.txt" >&2
    fail "component resolution wrote to stderr"
fi
pass "pin validation and component resolution without broken pipes"

if run_quiet bash -c 'exit 7'; then
    fail "run_quiet converted a failed command to success"
else
    quiet_status=$?
fi
[ "$quiet_status" -eq 7 ]
pass "run_quiet preserves command failure status"

RETRY_COUNT=0
git_cmd() {
    RETRY_COUNT=$((RETRY_COUNT + 1))
    if [ "$RETRY_COUNT" -eq 3 ]; then
        mkdir -p "${!#}/.git"
        return 0
    fi
    return 1
}
git_clone_retry https://example.invalid/repo "$TEST_ROOT/retry-clone"
[ "$RETRY_COUNT" -eq 3 ]
pass "git clone retries and succeeds on the third attempt"

git_cmd() { return 0; }
if component_apply install git:ghost-git >/dev/null 2>&1; then
    fail "missing git repository was reported as installed"
fi
[ "$COMPONENT_ACTION" = failed ]
pass "git success exit without a repository HEAD is rejected"

if command -v tmux >/dev/null 2>&1; then
    cp "$ROOT/dotfiles/.tmux.conf" "$HOME/.tmux.conf"
    tmux -L "$TMUX_SOCKET" -f "$HOME/.tmux.conf" new-session -d -s test
    tmux -L "$TMUX_SOCKET" list-keys | grep -q 'M-Enter'
    tmux -L "$TMUX_SOCKET" list-keys | grep -q 'M-r'
    "$ROOT/redkit.sh" tmux-alt off >/dev/null
    tmux -L "$TMUX_SOCKET" source-file "$HOME/.tmux.conf"
    if tmux -L "$TMUX_SOCKET" list-keys | grep -q 'M-Enter'; then
        fail "Alt binding remained after disable"
    fi
    pass "Tmux effective bindings and reload"
else
    printf 'SKIP tmux binary is not installed\n'
fi

if [ "${REDKIT_TEST_DOCKER:-0}" = 1 ]; then
    if command -v docker >/dev/null 2>&1; then
        docker build -t redkit-test "$ROOT"
        pass "Docker build"
    else
        fail "REDKIT_TEST_DOCKER=1 but docker is unavailable"
    fi
fi

printf 'Test summary: %d passed\n' "$PASSED"
