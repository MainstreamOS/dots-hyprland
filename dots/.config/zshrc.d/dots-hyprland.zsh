# Use the generated color scheme

if [[ -o interactive && $TERM != linux && -f ~/.local/state/quickshell/user/generated/terminal/sequences.txt ]]; then
    print -rn -- "$(<~/.local/state/quickshell/user/generated/terminal/sequences.txt)"
fi
