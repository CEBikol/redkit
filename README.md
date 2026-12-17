# redkit

Консольный набор инструментов для пентеста на базе Debian 13 (trixie).
Предназначен для авторизованных аудитов и лабораторных исследований.

Один репозиторий поддерживает пять сред: VM, Docker, WSL, Live USB и
голое железо, включая Raspberry Pi.

## Состав

- Около 65 инструментов: разведка, AD/Windows, веб, пароли, pivot,
  оценка контейнеров и виртуализации.
- APT-пакеты из общих и профильных списков.
- Python-инструменты в изолированных окружениях pipx или venv.
- Git-проекты в `/opt/pentest-tools`.
- Zsh, Tmux и Vim с общей конфигурацией из `dotfiles/`.
- Команда `redkit` со справкой, статусом системы и обновлением набора.
- Установка пакетов UFW, Fail2ban и unattended-upgrades без автоматического
  применения их настроек.
- Сборка Live ISO с LUKS-persistence из тех же списков пакетов.

## Развёртывание

Требования: минимальная Debian 13, root или sudo, сеть.

VM, WSL и голое железо:

```bash
git clone https://github.com/CEBikol/redkit.git redkit
cd redkit
./setup.sh
```

Повторный запуск `./setup.sh --yes` или `redkit -u` доустанавливает
недостающие компоненты и обновляет существующую установку.

Docker:

```bash
docker build -t pentest-kit .
docker run -it --rm pentest-kit
```

Live ISO:

```bash
cd live
sudo ./build-live.sh
```

## Структура репозитория

| Файл | Назначение |
|---|---|
| `packages*.txt` | APT-пакеты и профильные добавки |
| `pipx-tools.txt` | Python-инструменты |
| `git-tools.txt` | Git-проекты |
| `setup.sh` | Установка и обновление набора |
| `redkit.sh` | Справка, статус и обновление |
| `hardening.sh` | Установка пакетов защиты |
| `Dockerfile` | Контейнерный вариант |
| `live/` | Сборка Live ISO |
| `dotfiles/` | Конфигурация Zsh, Tmux и Vim |
| `TOOLS.txt` | Полная документация и команды |

Полный состав инструментов, команды, рекомендации по средам и сетевые
нюансы находятся в `TOOLS.txt`.
