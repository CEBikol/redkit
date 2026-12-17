# redkit

Консольный набор инструментов для пентеста на базе Debian. Один репозиторий —
пять сред развёртывания: VM, Docker, WSL, live-флешка, голое железо
(включая Raspberry Pi). Предназначен для авторизованных аудитов
и лабораторных исследований.

## Особенности

- ~65 инструментов вместо 500+: разведка, AD/Windows, веб, пароли,
  pivot, оценка контейнеров и виртуализации
- Python-инструменты изолированы через pipx (обновления системы их не ломают)
- Автоопределение среды при установке, профильное поведение
- Идемпотентный установщик: повторный запуск = обновление
- Опциональный харденинг (ufw, fail2ban, автообновления)
- Live ISO с LUKS-persistence собирается из тех же списков
- Документация — plain text (`TOOLS.txt`)

## Быстрый старт

Требования: Debian 13 (trixie) минимальная, root или sudo, сеть.

```bash
# VM / WSL / железо
git clone https://github.com/CEBikol/redkit.git redkit && cd redkit
chmod +x setup.sh hardening.sh
./setup.sh                # среда определяется автоматически
sudo ./hardening.sh       # опционально

# Docker
docker build -t pentest-kit .
docker run -it --rm pentest-kit

# Live ISO (на Debian-машине, root, ~10 ГБ)
cd live && sudo ./build-live.sh
```

## Структура

| Файл | Назначение |
|---|---|
| `packages*.txt` | apt-пакеты: база и профильные добавки |
| `pipx-tools.txt` | Python-инструменты (pipx, `/opt/pipx`) |
| `git-tools.txt` | git-проекты (`/opt/pentest-tools`) |
| `setup.sh` | установка и обновление набора |
| `hardening.sh` | базовая защита машины |
| `Dockerfile` | контейнерный вариант |
| `live/` | сборка live ISO |
| `dotfiles/` | zsh, tmux, vim |
| `TOOLS.txt` | полный состав, описания, сценарии, инструкции |

## Эксплуатация

Пополнение набора — одна строка в соответствующем списке и `./setup.sh --yes`.
Подробности, применимость инструментов по типам целей и сетевые нюансы
сред — в `TOOLS.txt`.
