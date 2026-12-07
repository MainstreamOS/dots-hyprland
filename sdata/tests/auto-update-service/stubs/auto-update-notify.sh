#!/usr/bin/env bash
# Test stand-in for scripts/update/auto-update-notify.sh. Records
#   <notice file or -> <slot> <urgency> <expire> <title> <body> [key=Label ...]
# and, given a notice file, leaves it in place as an open notice would; --close <notice file>
# is recorded and takes the file away. Nothing is shown.
ctl="${AU_CTL:?}"
{ printf '%s\x1f' "$@"; echo; } >> "$ctl/notify.log"
if [[ "${1:-}" == --close ]]; then
    [[ $# -eq 2 ]] || echo "auto-update-notify --close: $# arguments" >> "$ctl/misuse.log"
    rm -f -- "${2:-}"
    exit 0
fi
[[ $# -ge 6 ]] || { echo "auto-update-notify: $# arguments" >> "$ctl/misuse.log"; exit 2; }
case "$3" in normal|critical) ;; *) echo "auto-update-notify: urgency '$3'" >> "$ctl/misuse.log" ;; esac
case "$4" in default|0) ;; *) echo "auto-update-notify: expire '$4'" >> "$ctl/misuse.log" ;; esac
[[ "$1" == - ]] || echo "4343 1 $2" > "$1"
exit 0
