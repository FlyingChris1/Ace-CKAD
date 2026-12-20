case $- in *i*) ;; *) return ;; esac
HISTCONTROL=ignoreboth
HISTSIZE=10000
HISTFILESIZE=20000
shopt -s histappend checkwinsize globstar
PS1='\[\e[32m\]\h\[\e[0m\]:\[\e[34m\]\w\[\e[0m\]\$ '
stty -ixon 2>/dev/null   # Ctrl+S sucht vorwärts in der History statt das Terminal anzuhalten
export EDITOR=vim LESS=-R
alias ls='ls --color=auto' ll='ls -alF' la='ls -A' grep='grep --color=auto' k=kubectl
. /usr/share/bash-completion/bash_completion
[ -f /etc/bash_completion.d/kubectl ] && . /etc/bash_completion.d/kubectl && complete -o default -F __start_kubectl k
