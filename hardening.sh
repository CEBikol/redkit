#!/bin/bash
# ============================================
# hardening.sh — базовая защита атакующей машины.
# Запуск ПОСЛЕ setup.sh, вручную: sudo ./hardening.sh
#
# Что делает (только VM / hardware):
#   - ufw: deny incoming, allow outgoing, allow SSH (чтобы не отрезать доступ)
#   - fail2ban для sshd
#   - unattended-upgrades (security-обновления)
# WSL: только unattended-upgrades (периметр защищает Windows Firewall).
# Docker / Live: отказ — там это не имеет смысла.
#
# Чего НЕ делает сознательно:
#   - SSH по ключам / PasswordAuthentication no — настраивается вручную,
#     сначала ключ и проверка входа, потом отключение пароля
#   - IPv6 не отключается (нужен для mitm6)
#   - sysctl-hardening (forwarding, namespaces) — ломает pivot и контейнеры
#
# Временное открытие сегмента для Responder/reverse-shell:
#   lab-open [CIDR] / lab-close [CIDR]  (функции в .zshrc)
# ============================================
set -euo pipefail

detect_profile() {
    if [ -d /run/live ] || grep -qs 'boot=live' /proc/cmdline; then
        echo live; return
    fi
    if grep -qi microsoft /proc/version 2>/dev/null; then
        echo wsl; return
    fi
    if [ -f /.dockerenv ] || grep -qsE 'docker|kubepods|containerd|libpod' /proc/1/cgroup; then
        echo container; return
    fi
    if command -v systemd-detect-virt >/dev/null 2>&1 && systemd-detect-virt -q; then
        echo vm; return
    fi
    echo hardware
}

PROFILE="$(detect_profile)"
echo ">>> Среда: $PROFILE"

SUDO=""
[ "$(id -u)" -ne 0 ] && SUDO="sudo"

have_systemd() { command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; }

case "$PROFILE" in
    container)
        echo "В контейнере харденинг не применяется: нет systemd, обновление = пересборка."
        echo "Защита — дисциплина запуска: без --privileged, capabilities только по необходимости."
        exit 0
        ;;
    live)
        echo "В live харденинг не нужен: система read-only, sshd не установлен."
        echo "Защита — LUKS на persistence и порты, открытые только на время атаки."
        exit 0
        ;;
    wsl)
        echo ">>> WSL: ставим только unattended-upgrades"
        $SUDO apt update && $SUDO apt install -y unattended-upgrades
        printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' \
            | $SUDO tee /etc/apt/apt.conf.d/20auto-upgrades >/dev/null
        echo ">>> Периметр WSL защищается Windows Firewall; ufw здесь не включаем."
        exit 0
        ;;
esac

# --- VM / hardware: полный набор ---
echo ">>> Пакеты: ufw, fail2ban, unattended-upgrades"
$SUDO apt update
DEBIAN_FRONTEND=noninteractive $SUDO apt install -y ufw fail2ban unattended-upgrades

echo ">>> Автоматические security-обновления"
printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' \
    | $SUDO tee /etc/apt/apt.conf.d/20auto-upgrades >/dev/null

echo ">>> ufw: deny incoming / allow outgoing / allow SSH"
$SUDO ufw default deny incoming
$SUDO ufw default allow outgoing
$SUDO ufw allow OpenSSH comment 'management access'
$SUDO ufw --force enable

if have_systemd; then
    $SUDO systemctl enable --now fail2ban
else
    echo ">>> systemd не активен, fail2ban запустится при следующей загрузке с systemd"
fi

cat <<EOF

>>> Готово. Статус: sudo ufw status verbose

SSH по ключам — вручную, в таком порядке:
  1. На хосте: ssh-copy-id пользователь@эта-машина
  2. Проверить вход по ключу в НОВОЙ сессии (старую не закрывать)
  3. Только потом: PasswordAuthentication no, PermitRootLogin no в /etc/ssh/sshd_config

На время Responder / reverse-shell / mitm6 откройте сегмент лабы:
  lab-open            # разрешить входящие из \$LAB_NET (по умолчанию 192.168.56.0/24)
  lab-open 10.0.0.0/24
  lab-close           # закрыть обратно
EOF
