export HEM=$HOME/.hem

export PATH=$HEM/bin:$PATH
export PATH=$HOME/.local/bin:$PATH

export XDG_CONFIG_HOME=$HOME/.config
export ORG_DIR=$HEM-.org
export PASSWORD_STORE_DIR=$HEM.crypt/päss
export GDK_BACKEND=wayland

if [ $(id -u) = 0 ]; then
    export CREDENTIALS_DIRECTORY=/etc/credstore.encrypted
else
    export CREDENTIALS_DIRECTORY=$HOME/.secrets
fi

export MANPATH=$MANPATH:$HOME/.local/share/man
export PIPEWIRE_LATENCY=128/44100

export PIPEWIRE_LATENCY=128/44100

if [ -f /home/linuxbrew/.linuxbrew/bin/brew ]; then
    eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv bash)"
fi

# This file is explicitly sourced in .bashrc if launched in Termux, must prevent
# recursive loop
[ -f ~/.bashrc ] && [ -z "$TERMUX_VERSION" ] && . ~/.bashrc
