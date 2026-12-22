#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/redkit-live-layout.XXXXXX")"
trap 'rm -rf -- "$TEST_ROOT"' EXIT
FIXTURE="$TEST_ROOT/repo"
mkdir -p "$FIXTURE/live/hooks" "$FIXTURE/live/live-config" "$FIXTURE/dotfiles" "$FIXTURE/bin"
cp "$ROOT/live/build-live.sh" "$FIXTURE/live/"
cp "$ROOT/live/hooks/0100-redkit.chroot" "$FIXTURE/live/hooks/"
cp "$ROOT/live/live-config/9999-redkit-zsh" "$FIXTURE/live/live-config/"
cp "$ROOT/dotfiles/.zshrc" "$ROOT/dotfiles/.tmux.conf" "$ROOT/dotfiles/.vimrc" "$ROOT/dotfiles/tmux-alt.conf" "$FIXTURE/dotfiles/"
cp "$ROOT/packages.txt" "$ROOT/packages.hardware.txt" "$FIXTURE/"
cat > "$FIXTURE/bin/lb" <<'EOF'
#!/bin/bash
exit 0
EOF
cat > "$FIXTURE/bin/id" <<'EOF'
#!/bin/bash
if [ "${1:-}" = -u ]; then
    echo 0
else
    /usr/bin/id "$@"
fi
EOF
chmod +x "$FIXTURE/bin/lb" "$FIXTURE/bin/id" "$FIXTURE/live/build-live.sh"
PATH="$FIXTURE/bin:$PATH" "$FIXTURE/live/build-live.sh" > "$TEST_ROOT/build.out"
SKEL="$FIXTURE/live/build/config/includes.chroot/etc/skel"
[ -f "$SKEL/.tmux.conf" ]
[ -f "$SKEL/.config/redkit/tmux-alt-bindings.conf" ]
cmp -s "$ROOT/dotfiles/tmux-alt.conf" "$SKEL/.config/redkit/tmux-alt-bindings.conf"
grep -q 'source-file ~/.config/redkit/tmux-alt-bindings.conf' "$SKEL/.tmux.conf"
