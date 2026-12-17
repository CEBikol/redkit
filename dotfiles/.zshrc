# --- История ---
HISTFILE=~/.zsh_history
HISTSIZE=100000
SAVEHIST=100000
setopt SHARE_HISTORY HIST_IGNORE_DUPS HIST_IGNORE_SPACE

# --- Автодополнение ---
autoload -Uz compinit && compinit
zstyle ':completion:*' menu select

# --- Плагины (пакеты Debian, не oh-my-zsh) ---
source /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh
source /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh

# --- fzf: Ctrl+R по истории, Ctrl+T по файлам ---
[ -f /usr/share/fzf/key-bindings.zsh ] && source /usr/share/fzf/key-bindings.zsh
[ -f /usr/share/doc/fzf/examples/key-bindings.zsh ] && source /usr/share/doc/fzf/examples/key-bindings.zsh

# --- Prompt ---
PROMPT='%F{green}%n@%m%f:%F{blue}%~%f %# '

# --- Алиасы ---
alias ls='ls --color=auto'
alias ll='ls -alF'
alias grep='grep --color=auto'
alias cat='batcat'
alias fd='fdfind'

# --- Пути набора ---
export PATH="$HOME/.local/bin:$PATH"
export SECLISTS=/opt/pentest-tools/seclists
export ROCKYOU=/opt/pentest-tools/wordlists/rockyou.txt

# --- Боевой режим: временно открыть сегмент лабы в ufw ---
# Для Responder, mitm6, reverse-shell listener'ов.
# LAB_NET поменяй под свою сеть; можно передать CIDR аргументом.
export LAB_NET=192.168.56.0/24
lab-open()  { sudo ufw allow from "${1:-$LAB_NET}" comment 'lab session'; }
lab-close() { sudo ufw delete allow from "${1:-$LAB_NET}"; }
