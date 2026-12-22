# --- История ---
HISTFILE=~/.zsh_history
HISTSIZE=100000
SAVEHIST=100000
setopt SHARE_HISTORY HIST_IGNORE_DUPS HIST_IGNORE_SPACE

# --- Автодополнение ---
autoload -Uz compinit && compinit
zstyle ':completion:*' menu select

# Fall back when the SSH client terminal is unknown to this minimal system.
if command -v infocmp >/dev/null 2>&1 && ! infocmp "$TERM" >/dev/null 2>&1; then
    export TERM=xterm-256color
fi

# --- Plugins (Debian packages, no oh-my-zsh) ---
# Rich editing features require a capable terminal; avoid display corruption on dumb tty.
if [[ "$TERM" != dumb && "$TERM" != unknown && -n "$TERM" ]]; then
    source /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
fi

# --- fzf: Ctrl+R по истории, Ctrl+T по файлам ---
[ -f /usr/share/fzf/key-bindings.zsh ] && source /usr/share/fzf/key-bindings.zsh
[ -f /usr/share/doc/fzf/examples/key-bindings.zsh ] && source /usr/share/doc/fzf/examples/key-bindings.zsh

# --- Prompt ---
if [[ "$TERM" == dumb || "$TERM" == unknown || -z "$TERM" ]]; then
    PROMPT='%n@%m:%~ %# '
else
    PROMPT='%F{green}%n@%m%f:%F{blue}%~%f %# '
fi

# --- Алиасы ---
alias ls='ls --color=auto'
alias ll='ls -alF'
alias grep='grep --color=auto'
alias batf='batcat'
alias fd='fdfind'

# --- Пути набора ---
export PATH="$HOME/.local/bin:$PATH"
export SECLISTS=/opt/pentest-tools/seclists
export ROCKYOU=/opt/pentest-tools/wordlists/rockyou.txt

# --- Lab network ---
# Default CIDR for explicit, manual UFW commands documented by redkit -h.
export LAB_NET=192.168.56.0/24

# --- Optional interactive session logging ---
# Enable with: redkit log on. The outer session records Tmux without nested logs.
if [[ -o interactive && -t 0 && -t 1 && -z "$TMUX" && -z "$REDKIT_SESSION_LOG_ACTIVE" && -f "$HOME/.config/redkit/logging.enabled" && -x /usr/bin/script ]]; then
    export REDKIT_SESSION_LOG_ACTIVE=1
    umask 077
    install -d -m 0700 "$HOME/redkit-workspace/logs"
    exec /usr/bin/script -q -f -c "exec zsh" "$HOME/redkit-workspace/logs/session-$(date +%Y%m%d-%H%M%S)-$$.log"
fi
