#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/redkit-setup-alt.XXXXXX")"
trap 'rm -rf -- "$TEST_ROOT"' EXIT
FIXTURE="$TEST_ROOT/repo"
HOME_DIR="$TEST_ROOT/home"
mkdir -p "$FIXTURE/dotfiles" "$FIXTURE/bin" "$HOME_DIR" "$TEST_ROOT/tools/wordlists"
cp "$ROOT/setup.sh" "$ROOT/redkit.sh" "$ROOT/packages.txt" "$ROOT/packages.vm.txt" "$ROOT/packages.hardware.txt" "$ROOT/pipx-tools.txt" "$ROOT/git-tools.txt" "$ROOT/pins.txt" "$FIXTURE/"
cp "$ROOT/dotfiles/.zshrc" "$ROOT/dotfiles/.tmux.conf" "$ROOT/dotfiles/.vimrc" "$ROOT/dotfiles/tmux-alt.conf" "$FIXTURE/dotfiles/"
printf 'test\n' > "$TEST_ROOT/tools/wordlists/rockyou.txt"
printf '# test pins\n' > "$FIXTURE/pins.txt"
cat > "$FIXTURE/redkit-lib.sh" <<EOF
source "$ROOT/redkit-lib.sh"
component_apply() {
    COMPONENT_ACTION=skipped
    return 0
}
EOF
cat > "$FIXTURE/bin/sudo" <<'EOF'
#!/bin/bash
exec "$@"
EOF
cat > "$FIXTURE/bin/apt" <<'EOF'
#!/bin/bash
exit 0
EOF
cat > "$FIXTURE/bin/dpkg-query" <<'EOF'
#!/bin/bash
printf 'install ok installed\n'
EOF
cat > "$FIXTURE/bin/gem" <<'EOF'
#!/bin/bash
exit 0
EOF
cat > "$FIXTURE/bin/sed" <<'EOF'
#!/bin/bash
exit 0
EOF
cat > "$FIXTURE/bin/debconf-set-selections" <<'EOF'
#!/bin/bash
while IFS= read -r _; do :; done
exit 0
EOF
cat > "$FIXTURE/bin/getent" <<EOF
#!/bin/bash
if [ "\${1:-}" = passwd ]; then
    printf 'user:x:1000:1000::%s:/bin/bash\n' "$HOME_DIR"
    exit 0
fi
exit 1
EOF
cat > "$FIXTURE/bin/ln" <<'EOF'
#!/bin/bash
destination="${!#}"
case "$destination" in
    *tmux-alt-bindings.conf) /bin/ln "$@" ;;
    *) exit 0 ;;
esac
EOF
chmod +x "$FIXTURE/setup.sh" "$FIXTURE/bin/"*
export PATH="$FIXTURE/bin:$PATH"
export REDKIT_TOOLS_DIR="$TEST_ROOT/tools"
export REDKIT_PINS_FILE="$FIXTURE/pins.txt"
export REDKIT_STATE_DIR="$TEST_ROOT/state"
export REDKIT_BIN="$TEST_ROOT/redkit"
export PIPX_HOME="$TEST_ROOT/pipx"
export PIPX_BIN_DIR="$TEST_ROOT/bin-output"

if printf 'NO\n' | script -e -q -c "$FIXTURE/setup.sh --profile=container" /dev/null > "$TEST_ROOT/setup-abort.out" 2>&1; then
    echo 'setup accepted an invalid confirmation' >&2
    exit 1
fi
grep -q 'WARNING: this script will rewrite parts of this Debian system.' "$TEST_ROOT/setup-abort.out"
printf 'YES\nn\n' | script -e -q -c "$FIXTURE/setup.sh --profile=container" /dev/null > "$TEST_ROOT/setup-no.out"
grep -q 'Enable Alt-based tmux bindings?' "$TEST_ROOT/setup-no.out"
grep -q 'symlink to this repository' "$TEST_ROOT/setup-no.out"
[ ! -e "$HOME_DIR/.config/redkit/tmux-alt-bindings.conf" ]
[ -f "$HOME_DIR/.config/redkit/tmux-alt-bindings.disabled" ]
"$FIXTURE/setup.sh" --yes --profile=container > "$TEST_ROOT/setup-preserve.out"
[ ! -e "$HOME_DIR/.config/redkit/tmux-alt-bindings.conf" ]
grep -q 'Tmux Alt keys:  disabled' "$TEST_ROOT/setup-preserve.out"
printf 'YES\ny\n' | script -e -q -c "$FIXTURE/setup.sh --profile=container" /dev/null > "$TEST_ROOT/setup-yes.out"
[ -f "$HOME_DIR/.config/redkit/tmux-alt-bindings.conf" ]
[ ! -e "$HOME_DIR/.config/redkit/tmux-alt-bindings.disabled" ]
mv "$TEST_ROOT/tools/wordlists/rockyou.txt" "$TEST_ROOT/rockyou-saved.txt"
printf 'fixture\n' > "$TEST_ROOT/rockyou-source.txt"
printf 'rockyou.txt=0000000000000000000000000000000000000000000000000000000000000000\n' > "$TEST_ROOT/checksums.txt"
if REDKIT_CHECKSUMS_FILE="$TEST_ROOT/checksums.txt" REDKIT_ROCKYOU_URL="file://$TEST_ROOT/rockyou-source.txt" "$FIXTURE/setup.sh" --yes --profile=container > "$TEST_ROOT/setup-rockyou-fail.out" 2>&1; then
    echo 'setup returned success after rockyou checksum failure' >&2
    exit 1
fi
grep -q 'rockyou.txt:    download failed' "$TEST_ROOT/setup-rockyou-fail.out"
mv "$TEST_ROOT/rockyou-saved.txt" "$TEST_ROOT/tools/wordlists/rockyou.txt"
