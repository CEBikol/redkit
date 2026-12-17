#!/bin/bash
# ============================================
# setup.sh — развёртывание консольного пентест-набора на Debian.
#
# Использование:
#   ./setup.sh                    # определить среду автоматически, спросить подтверждение
#   ./setup.sh --yes              # автоопределение без вопросов
#   ./setup.sh --profile=vm       # принудительно: container | vm | wsl | hardware
#
# Скрипт идемпотентен: повторный запуск доустанавливает недостающее,
# обновляет git-клоны и не ломает уже установленное.
# ============================================
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLS_DIR=/opt/pentest-tools
WORDLISTS_DIR=/opt/pentest-tools/wordlists
export PIPX_HOME=/opt/pipx
export PIPX_BIN_DIR=/usr/local/bin

PROFILE=""
ASSUME_YES=0
for arg in "$@"; do
    case "$arg" in
        --profile=*) PROFILE="${arg#*=}" ;;
        --yes|-y)    ASSUME_YES=1 ;;
        *) echo "Неизвестный аргумент: $arg" >&2; exit 1 ;;
    esac
done

# ---------- Определение среды ----------
detect_profile() {
    if grep -qi microsoft /proc/version 2>/dev/null; then
        echo wsl; return
    fi
    if [ -f /.dockerenv ] || grep -qsE 'docker|kubepods|containerd|libpod' /proc/1/cgroup; then
        echo container; return
    fi
    if command -v systemd-detect-virt >/dev/null 2>&1; then
        if systemd-detect-virt -q --container; then echo container; return; fi
        if systemd-detect-virt -q; then echo vm; return; fi
    else
        # fallback для минимальных систем без systemd (контейнеры)
        local product
        product="$(cat /sys/class/dmi/id/product_name 2>/dev/null || true)"
        case "$product" in
            *KVM*|*QEMU*|*VirtualBox*|*VMware*|*HVM*|*Virt*) echo vm; return ;;
        esac
    fi
    echo hardware
}

if [ -z "$PROFILE" ]; then
    PROFILE="$(detect_profile)"
    if [ "$ASSUME_YES" -eq 0 ] && [ -t 0 ]; then
        echo "Среда определена как: $PROFILE"
        echo "Enter — подтвердить, либо введите: container / vm / wsl / hardware"
        read -r answer
        [ -n "$answer" ] && PROFILE="$answer"
    fi
fi
case "$PROFILE" in
    container|vm|wsl|hardware) ;;
    *) echo "Неверный профиль: $PROFILE" >&2; exit 1 ;;
esac
echo ">>> Профиль: $PROFILE"

# ---------- Привилегии ----------
SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    SUDO="sudo"
    command -v sudo >/dev/null || { echo "Нужен root или sudo" >&2; exit 1; }
fi

# ---------- apt ----------
echo ">>> Установка apt-пакетов"
$SUDO apt update
mapfile -t PKGS < <(grep -hE '^[a-zA-Z0-9]' "$DIR/packages.txt")
case "$PROFILE" in
    vm)       mapfile -t EXTRA < <(grep -hE '^[a-zA-Z0-9]' "$DIR/packages.vm.txt"); PKGS+=("${EXTRA[@]}") ;;
    hardware) mapfile -t EXTRA < <(grep -hE '^[a-zA-Z0-9]' "$DIR/packages.hardware.txt"); PKGS+=("${EXTRA[@]}") ;;
esac
DEBIAN_FRONTEND=noninteractive $SUDO apt install -y --no-install-recommends "${PKGS[@]}"

# ---------- pipx ----------
echo ">>> Установка Python-инструментов через pipx"
while IFS= read -r line; do
    pkg="${line%% *}"
    [ -z "$pkg" ] && continue
    if $SUDO env PIPX_HOME="$PIPX_HOME" PIPX_BIN_DIR="$PIPX_BIN_DIR" \
            pipx list --short 2>/dev/null | grep -q "^${pkg} "; then
        echo "    $pkg — уже установлен"
    else
        $SUDO env PIPX_HOME="$PIPX_HOME" PIPX_BIN_DIR="$PIPX_BIN_DIR" \
            pipx install "$pkg"
    fi
done < <(grep -E '^[a-zA-Z0-9]' "$DIR/pipx-tools.txt")

# ---------- evil-winrm (gem) ----------
echo ">>> evil-winrm"
if ! gem list -i evil-winrm >/dev/null 2>&1; then
    $SUDO gem install evil-winrm
fi

# ---------- git-проекты ----------
echo ">>> Установка git-проектов в $TOOLS_DIR"
$SUDO mkdir -p "$TOOLS_DIR" "$WORDLISTS_DIR"

clone_or_pull() { # $1 — url, $2 — каталог
    if [ -d "$2/.git" ]; then
        $SUDO git -C "$2" pull --ff-only || true
    else
        $SUDO git clone --depth 1 "$1" "$2"
    fi
}

while IFS='|' read -r name url kind entry; do
    case "$name" in ''|'#'*) continue ;; esac
    target="$TOOLS_DIR/$name"
    clone_or_pull "$url" "$target"
    case "$kind" in
        venv)
            if [ ! -d "$target/.venv" ]; then
                $SUDO python3 -m venv "$target/.venv"
            fi
            if [ -f "$target/requirements.txt" ]; then
                $SUDO "$target/.venv/bin/pip" install -q -r "$target/requirements.txt"
            fi
            printf '#!/bin/sh\nexec %s/.venv/bin/python3 %s/%s "$@"\n' \
                "$target" "$target" "$entry" | $SUDO tee "/usr/local/bin/$name" >/dev/null
            $SUDO chmod +x "/usr/local/bin/$name"
            ;;
        script)
            printf '#!/bin/sh\nexec python3 %s/%s "$@"\n' \
                "$target" "$entry" | $SUDO tee "/usr/local/bin/$name" >/dev/null
            $SUDO chmod +x "/usr/local/bin/$name"
            ;;
        bash)
            $SUDO chmod +x "$target/$entry"
            $SUDO ln -sf "$target/$entry" "/usr/local/bin/$entry"
            ;;
        plain) ;; # только клон
    esac
done < "$DIR/git-tools.txt"

# ---------- rockyou ----------
if [ ! -f "$WORDLISTS_DIR/rockyou.txt" ]; then
    echo ">>> Скачивание rockyou.txt (~133 МБ)"
    $SUDO curl -fL --retry 2 -o "$WORDLISTS_DIR/rockyou.txt" \
        https://github.com/brannondorsey/naive-hashcat/releases/download/data/rockyou.txt \
        || echo "    Не удалось скачать rockyou, можно повторить позже"
fi

# ---------- dotfiles ----------
TARGET_USER="${SUDO_USER:-$USER}"
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
echo ">>> Dotfiles для $TARGET_USER"
for f in .zshrc .tmux.conf .vimrc; do
    ln -sf "$DIR/dotfiles/$f" "$TARGET_HOME/$f"
done

# ---------- Профильные действия ----------
case "$PROFILE" in
    vm)
        command -v systemctl >/dev/null && $SUDO systemctl enable --now ssh || true
        ;;
    hardware)
        command -v systemctl >/dev/null && $SUDO systemctl enable --now NetworkManager || true
        ;;
    wsl)
        echo ">>> Напоминание: .wslconfig на стороне Windows — см. TOOLS.txt"
        ;;
esac

# ---------- zsh по умолчанию (кроме контейнера) ----------
if [ "$PROFILE" != container ] && [ "$(getent passwd "$TARGET_USER" | cut -d: -f7)" != /usr/bin/zsh ]; then
    $SUDO chsh -s /usr/bin/zsh "$TARGET_USER"
fi

cat <<EOF

>>> Готово.
    Профиль:          $PROFILE
    Python-утилиты:   $PIPX_HOME (бинарники в $PIPX_BIN_DIR)
    Git-проекты:      $TOOLS_DIR
    Словари:          $TOOLS_DIR/seclists, $WORDLISTS_DIR/rockyou.txt
    Состав и описание: $DIR/TOOLS.txt

    Дальше: перелогиньтесь (или выполните zsh), затем инициализируйте pass:
      gpg --full-generate-key
      pass init "<ваш-gpg-id>"
EOF
