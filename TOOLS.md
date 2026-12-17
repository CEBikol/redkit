# Pentest Kit — состав и эксплуатация набора

Консольный стартовый набор для пентест-лабораторий на базе Debian (trixie).
Без графики, ~60 позиций, каждая с понятной задачей. Один репозиторий
разворачивается в VM, контейнер, WSL или на голое железо.

## Структура репозитория

| Файл | Назначение |
|---|---|
| `packages.txt` | apt-пакеты для всех профилей |
| `packages.vm.txt` | добавка для VM (openssh-server) |
| `packages.hardware.txt` | добавка для железа (firmware, network-manager) |
| `pipx-tools.txt` | Python-инструменты, каждый в своём venv |
| `git-tools.txt` | проекты из git (клон + venv/wrapper по типу) |
| `setup.sh` | установка всего выше, автоопределение среды |
| `redkit.sh` | команда `redkit`: справка, read-only статус, обновление |
| `hardening.sh` | установка пакетов защиты без применения настроек |
| `Dockerfile` | контейнерный вариант (тот же setup.sh) |
| `dotfiles/` | .zshrc, .tmux.conf, .vimrc |

## Установка

```bash
# VM / WSL / железо — из свежей минимальной Debian:
git clone <url-репозитория> my-setup && cd my-setup
./setup.sh                 # среда определяется сама, спросит подтверждение
./setup.sh --yes           # без вопросов
./setup.sh --profile=vm    # принудительно: container | vm | wsl | hardware

# Контейнер:
docker build -t pentest-kit .
docker run -it --rm pentest-kit
# для L2-инструментов (arp-scan, Responder, mitm6):
docker run -it --rm --network host --cap-add NET_RAW --cap-add NET_ADMIN pentest-kit
```

Скрипт идемпотентен: повторный запуск доустановит недостающее и обновит
git-клоны, уже установленное не ломает. После успешного запуска выводится
краткий отчёт об изменениях.

## Команда redkit

`setup.sh` устанавливает `/usr/local/bin/redkit` как ссылку на `redkit.sh`;
отдельный alias не требуется.

| Команда | Назначение |
|---|---|
| `redkit -h` | английская справка и штатные команды |
| `redkit -s` | read-only состояние среды и UFW |
| `redkit -T` | пользовательские и встроенные бинды Tmux |
| `redkit -u [--profile=vm]` | повторно запустить `setup.sh --yes` |

`redkit` не меняет правила UFW, не включает службы и не запускает hardening.
Временный lab-доступ настраивается напрямую:

```bash
sudo ufw status verbose
sudo ufw allow from 10.0.0.0/24 comment 'lab session'
sudo ufw delete allow from 10.0.0.0/24
```

При добавлении и удалении использовать одинаковый CIDR; для одной машины
предпочтителен `/32`. `hardening.sh` только устанавливает пакеты защиты,
а все настройки остаются ручными.

Если CLI ещё не установлен, первый переход выполняется через
`./setup.sh --yes`. Для дальнейших обновлений: `redkit -u`, затем
`exec zsh` или повторный вход.

## Tmux

Префикс остаётся `Ctrl+b`, для прямых WM-подобных сочетаний используется `Alt`:

- `Alt+h/j/k/l` — фокус панелей, `Alt+Shift+h/j/k/l` — размер;
- `Alt+1...9` — окна, `Alt+t` или `Alt+Enter` — новое окно, `Alt+z` — zoom;
- `Alt+q` — закрытие текущего окна с подтверждением;
- `Alt+r` / `Ctrl+b r` — перечитать конфигурацию без перезапуска;
- `Ctrl+b v` / `Ctrl+b s` — split с сохранением текущего каталога;
- copy mode: `Ctrl+b [`, затем `v`, `Ctrl+v`, `y`, `q`.

Полная памятка: `redkit -T`; действующая таблица сервера: `tmux list-keys`.

## Состав: база и комфорт терминала

| Инструмент | Зачем |
|---|---|
| tmux | параллельные сканы, сессии переживают обрыв SSH |
| zsh + autosuggestions + syntax-highlighting | шелл с подсказками и подсветкой (без oh-my-zsh) |
| fzf | Ctrl+R — нечёткий поиск по истории |
| mc | двухпанельный файловый менеджер, разбор лута |
| vim / mcedit | редакторы |
| bat (бинарь `batcat`) | cat с подсветкой, алиас `cat` |
| fd-find (бинарь `fdfind`) | быстрый поиск файлов, алиас `fd` |
| ripgrep | быстрый поиск по содержимому |
| btop | мониторинг ресурсов |
| ncdu | интерактивный анализ занятого места |
| jq | разбор JSON (вывод nxc, BloodHound и т.д.) |
| git, curl, wget, rsync, unzip, p7zip | база |
| file, psmisc, man-db, command-not-found | мелочи минимальной системы |
| build-essential, python3-dev | сборка Python-зависимостей (NetExec/netifaces) |
| pandoc | отчёты из markdown |

## Состав: сетевая база

| Инструмент | Зачем |
|---|---|
| nmap | ядро набора: сканирование, NSE-скрипты |
| arp-scan | обнаружение хостов в L2-сегменте |
| tcpdump, tshark | захват и разбор трафика без GUI |
| netcat-openbsd, socat | ручные подключения, баннеры, пробросы |
| dnsutils, whois, traceroute | DNS и диагностика |
| ike-scan | IPsec/VPN-шлюпы |
| snmp + onesixtyone | SNMP-перечисление |
| sslscan, testssl.sh (git) | аудит TLS-конфигураций |
| openvpn, wireguard-tools | подключение к контурам |
| proxychains-ng | прогон инструментов через туннели |
| sshuttle (pipx) | VPN через SSH-доступ (pivot) |

## Состав: Windows / Active Directory

| Инструмент | Зачем |
|---|---|
| netexec (pipx, git) → `nxc` | проверки доступов, выполнение команд, SMB/WinRM/LDAP массово |
| evil-winrm (gem) | интерактивный PowerShell-шелл по WinRM, upload/download |
| ruby + ruby-dev | runtime и заголовки для сборки зависимостей evil-winrm |
| libreadline-dev | заголовки Readline для сборки readline-ext |
| impacket (pipx) | secretsdump, GetUserSPNs, psexec/wmiexec и др. |
| certipy-ad (pipx) | аудит AD CS |
| bloodhound-ce (pipx) | коллектор BloodHound CE (граф строится на хосте) |
| ldapdomaindump (pipx) | выгрузка LDAP в читаемые файлы |
| enum4linux-ng (pipx, git) | быстрое SMB/RPC-перечисление |
| smbclient, ldap-utils, krb5-user | ручная работа с SMB/LDAP/Kerberos |
| responder (git) | LLMNR/NBT-NS-отравление |
| mitm6 (pipx) | DHCPv6-атаки |

## Состав: веб

| Инструмент | Зачем |
|---|---|
| ffuf | директории, vhost, фаззинг параметров |
| whatweb | fingerprint технологий |
| nikto | базовый веб-скан, готовый чек-лист находок |
| sqlmap (git) | подтверждение и эксплуатация SQLi |
| mitmproxy (pipx) | консольный перехват HTTP(S), замена Burp/ZAP |

## Состав: пароли и словари

| Инструмент | Зачем |
|---|---|
| john | офлайн-подбор (без GPU правильный выбор) |
| hydra | онлайн-подбор по протоколам |
| SecLists (git) → `/opt/pentest-tools/seclists` | словари для ffuf/john/hydra |
| rockyou.txt → `/opt/pentest-tools/wordlists/` | базовый парольный словарь |

## Состав: локальные секреты

| Инструмент | Зачем |
|---|---|
| pass + pass-otp + gnupg | менеджер паролей: GPG-шифрование, git, TOTP |

Первая настройка: `gpg --full-generate-key`, затем `pass init "<gpg-id>"`,
`pass git init`. Помни: pass шифрует содержимое записей, но имена записей —
это имена файлов, видны в дереве каталогов.

## Обновление

```bash
# система и apt-инструменты
sudo apt update && sudo apt upgrade

# весь Python-инструментарий одной командой
sudo env PIPX_HOME=/opt/pipx PIPX_BIN_DIR=/usr/local/bin pipx upgrade-all

# git-проекты, новые пакеты из списков, CLI и dotfiles
redkit -u
```

## Как пополнять набор

- **apt-пакет** → строка в `packages.txt` (или профильном файле), затем `./setup.sh --yes`.
- **Python-инструмент** → строка в `pipx-tools.txt`: `имя` для PyPI или
  `имя|git+https://...` для установки из git-репозитория.
- **Git-проект** → строка в `git-tools.txt`: `имя|url|тип|точка-входа`,
  типы: `venv` (свой venv + wrapper), `script` (системный python3),
  `bash` (симлинк), `plain` (только клон).
- После добавления — короткая строка «зачем» в этот файл, чтобы состав
  оставался самодокументируемым.

## Сетевые нюансы сред

- **VM**: адаптер в bridge — тогда arp-scan/Responder/mitm6 работают как на железе.
- **Контейнер**: для L2-инструментов `--network host` + `NET_RAW`/`NET_ADMIN`.
- **WSL2**: по умолчанию NAT, L2-инструменты ограничены; включается mirrored-режим
  в `.wslconfig` на стороне Windows:

  ```ini
  [wsl2]
  memory=2GB
  processors=2
  networkingMode=mirrored

  [experimental]
  autoMemoryReclaim=gradual
  sparseVhd=true
  ```

## Осознанно не входит

Metasploit (тяжёлый, базовый цикл покрывается nxc+impacket), hashcat (нет GPU),
Burp/ZAP (GUI, есть mitmproxy), Nessus/GVM (отдельная VM), nuclei/wpscan/masscan
(второй эшелон — добавятся под конкретную задачу), C2-фреймворки.
