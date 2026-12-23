#!/bin/bash
# ============================================
# build-live.sh — build a live ISO from the same redkit lists.
#
# Run on a Debian machine (a VM works), as root:
#   sudo apt install live-build
#   cd redkit/live
#   sudo ./build-live.sh
#
# Result: live/build/live-image-amd64.hybrid.iso
#
# Image contents come from the shared repo lists:
#   packages.txt + packages.hardware.txt  -> live-build package list
#   setup.sh --profile=container          -> pipx, gem, git projects, rockyou
#   dotfiles/                             -> /etc/skel for the live user
#
# Requirements: root, at least 50 GB free disk space, network.
# The build can take several hours. Using tmux and keeping a log is recommended.
# Rebuild: sudo lb clean in live/build/, then run this script again.
# ============================================
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
BUILD="$HERE/build"

if [ "$(id -u)" -ne 0 ]; then
    echo "Run as root: sudo ./build-live.sh" >&2
    exit 1
fi

if ! command -v lb >/dev/null 2>&1; then
    echo ">>> Installing live-build"
    apt update && apt install -y live-build
fi

mkdir -p "$BUILD"
cd "$BUILD"
if [ -d .build ]; then
    echo ">>> Cleaning previous live-build state"
    lb clean
fi

echo ">>> lb config"
lb config \
    --distribution trixie \
    --architectures amd64 \
    --archive-areas "main contrib non-free non-free-firmware" \
    --bootappend-live "boot=live components persistence" \
    --debian-installer none \
    --iso-application "redkit" \
    --iso-volume "REDKIT_LIVE"

echo ">>> Package list from shared lists"
mkdir -p config/package-lists
grep -hE '^[a-zA-Z0-9]' "$REPO/packages.txt" "$REPO/packages.hardware.txt" \
    > config/package-lists/redkit.list.chroot

echo ">>> Copying repository into the image (/opt/redkit)"
mkdir -p config/includes.chroot/opt/redkit
( cd "$REPO" && tar --exclude='./live/build' -cf - . ) \
    | tar -xf - -C config/includes.chroot/opt/redkit

echo ">>> Dotfiles to /etc/skel (for the live user)"
mkdir -p config/includes.chroot/etc/skel
cp "$REPO/dotfiles/.zshrc" "$REPO/dotfiles/.tmux.conf" "$REPO/dotfiles/.vimrc" \
    config/includes.chroot/etc/skel/

echo ">>> Optional Alt bindings for the live user"
mkdir -p config/includes.chroot/etc/skel/.config/redkit
cp "$REPO/dotfiles/tmux-alt.conf" \
    config/includes.chroot/etc/skel/.config/redkit/tmux-alt-bindings.conf

reuse_local_seclists() {
    local source_dir="${REDKIT_LIVE_SECLISTS_SOURCE:-/opt/pentest-tools/seclists}" pin="" installed resolved line
    [ -f "$REPO/pins.txt" ] || return 0
    while IFS= read -r line; do
        if [ "${line%%=*}" = git:seclists ]; then
            pin="${line#*=}"
            break
        fi
    done < "$REPO/pins.txt"
    [ -n "$pin" ] || return 0
    [ -d "$source_dir/.git" ] || return 0
    installed="$(git -c safe.directory="$source_dir" -C "$source_dir" rev-parse HEAD 2>/dev/null || true)"
    [ -n "$installed" ] || return 0
    resolved="$(git -c safe.directory="$source_dir" -C "$source_dir" rev-parse "${pin}^{commit}" 2>/dev/null || true)"
    if [[ "$installed" != "$pin"* ]] && [ "$installed" != "$resolved" ]; then
        return 0
    fi

    echo ">>> Archiving local SecLists at the pinned commit"
    mkdir -p config/includes.chroot/opt/redkit-cache
    rm -f config/includes.chroot/opt/redkit-cache/seclists.tar.gz
    tar -C "$source_dir" -czf config/includes.chroot/opt/redkit-cache/seclists.tar.gz .
}
reuse_local_seclists

echo ">>> zsh as default shell for the live user (live-config)"
mkdir -p config/includes.chroot/lib/live/config
cp "$HERE/live-config/9999-redkit-zsh" config/includes.chroot/lib/live/config/
chmod +x config/includes.chroot/lib/live/config/9999-redkit-zsh

echo ">>> Chroot hook: install the toolkit with the same setup.sh"
mkdir -p config/hooks/live
cp "$HERE/hooks/0099-redkit-seclists.chroot" "$HERE/hooks/0100-redkit.chroot" config/hooks/live/
chmod +x config/hooks/live/0099-redkit-seclists.chroot config/hooks/live/0100-redkit.chroot

echo ">>> Building ISO (slow: package downloads, pipx, SecLists, squashfs)"
lb build

echo
echo ">>> Done: $BUILD/live-image-amd64.hybrid.iso"
echo "    Test:       qemu-system-x86_64 -enable-kvm -m 2048 -cdrom $BUILD/live-image-amd64.hybrid.iso -boot d"
echo "    To USB:     sudo dd if=$BUILD/live-image-amd64.hybrid.iso of=/dev/sdX bs=4M status=progress oflag=sync"
