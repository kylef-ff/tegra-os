# Appended to /etc/bash.bashrc in the builder image for a friendlier
# `make docker-shell`. Sourced by every interactive bash regardless of UID.
PS1='\[\033[01;32m\]tegra-builder\[\033[00m\]:\[\033[01;34m\]\w\[\033[00m\]\$ '
alias ls='ls --color=auto'
alias ll='ls -alF'
alias grep='grep --color=auto'
