#!/bin/bash
# ============================================
# build-live.sh — сборка live ISO из того же набора redkit.
#
# Запуск на Debian-машине (можно в VM), от root:
#   sudo apt install live-build
#   cd redkit/live
#   sudo ./build-live.sh
#
# Результат: live/build/live-image-amd64.hybrid.iso
#
# Состав образа берётся из общих списков репозитория:
#   packages.txt + packages.hardware.txt  -> package-list live-build
#   setup.sh --profile=container          -> pipx, gem, git-проекты, rockyou
#   dotfiles/                             -> /etc/skel для live-пользователя
#
# Требования: root, ~10 ГБ свободного места, сеть.
# Повторная сборка: sudo lb clean в live/build/, затем снова этот скрипт.
# ============================================
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
BUILD="$HERE/build"

if [ "$(id -u)" -ne 0 ]; then
    echo "Запускайте от root: sudo ./build-live.sh" >&2
    exit 1
fi

if ! command -v lb >/dev/null 2>&1; then
    echo ">>> Установка live-build"
    apt update && apt install -y live-build
fi

mkdir -p "$BUILD"
cd "$BUILD"

echo ">>> lb config"
lb config \
    --distribution trixie \
    --architectures amd64 \
    --archive-areas "main contrib non-free non-free-firmware" \
    --bootappend-live "boot=live components persistence" \
    --debian-installer none \
    --iso-application "redkit" \
    --iso-volume "REDKIT_LIVE"

echo ">>> Package-list из общих списков"
mkdir -p config/package-lists
grep -hE '^[a-zA-Z0-9]' "$REPO/packages.txt" "$REPO/packages.hardware.txt" \
    > config/package-lists/redkit.list.chroot

echo ">>> Копирование репозитория в образ (/opt/redkit)"
mkdir -p config/includes.chroot/opt/redkit
( cd "$REPO" && tar --exclude='./live/build' -cf - . ) \
    | tar -xf - -C config/includes.chroot/opt/redkit

echo ">>> Dotfiles в /etc/skel (для live-пользователя)"
mkdir -p config/includes.chroot/etc/skel
cp "$REPO/dotfiles/.zshrc" "$REPO/dotfiles/.tmux.conf" "$REPO/dotfiles/.vimrc" \
    config/includes.chroot/etc/skel/

echo ">>> zsh по умолчанию для live-пользователя (live-config)"
mkdir -p config/includes.chroot/lib/live/config
cp "$HERE/live-config/9999-redkit-zsh" config/includes.chroot/lib/live/config/
chmod +x config/includes.chroot/lib/live/config/9999-redkit-zsh

echo ">>> Chroot-хук: установка инструментария тем же setup.sh"
mkdir -p config/hooks/live
cp "$HERE/hooks/0100-redkit.chroot" config/hooks/live/
chmod +x config/hooks/live/0100-redkit.chroot

echo ">>> Сборка ISO (долго: скачивание пакетов, pipx, SecLists, squashfs)"
lb build

echo
echo ">>> Готово: $BUILD/live-image-amd64.hybrid.iso"
echo "    Тест:      qemu-system-x86_64 -enable-kvm -m 2048 -cdrom $BUILD/live-image-amd64.hybrid.iso -boot d"
echo "    На флешку: sudo dd if=$BUILD/live-image-amd64.hybrid.iso of=/dev/sdX bs=4M status=progress oflag=sync"
