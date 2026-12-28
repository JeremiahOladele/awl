# Startup for the shell inside Awl's terminal. Your own ~/.bashrc still applies.
[[ -f ~/.bashrc ]] && . ~/.bashrc
unset HISTFILE # the terminal keeps its own history
# Invisible markers that tell the terminal when a command starts and ends.
__awl_ready() { local code=$?; printf '\e]777;ready;%s;%s\a' "$code" "$PWD"; }
PROMPT_COMMAND=__awl_ready
PS0=$'\e]777;start\a'
PS1=
PS2=$'\e]777;more\a'
