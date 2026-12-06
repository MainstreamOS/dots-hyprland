#!/usr/bin/env bash
# Joins a home network (WPA2 or WPA3 Personal) with a password typed for it.
#   wifi-password.sh SSID [HIDDEN]
#     HIDDEN is yes for a network that doesn't broadcast its name. The password
#     comes on stdin as an nmcli passwd-file line and reaches nmcli through a
#     pipe, so it's never on a command line or in the environment. It's saved
#     in the profile first, and the join then runs without it, so nmcli's
#     messages and exit code are those of a join with a saved password.
set -u

ssid=${1:-}
hidden=${2:-no}
[ -n "$ssid" ] || exit 2
IFS= read -r secret
exec 0</dev/null
value=${secret#*:}

pid=""
log=""
trap '[ -n "$pid" ] && kill "$pid" 2>/dev/null; [ -n "$log" ] && rm -f "$log"; exit 143' TERM

# The join itself, once the password is saved. A hidden network is looked for by name.
join=(connection up "$ssid")
[ "$hidden" = yes ] && join=(dev wifi connect "$ssid" hidden yes)
if nmcli connection show "$ssid" >/dev/null 2>&1; then
    # A WPA2 Personal password has 8 to 63 characters or 64 hex digits, and a
    # saved network refuses any other before trying, keeping the one it has.
    escapes=${value//[^\\]/}
    bytes=$(LC_ALL=C; echo $((${#value} - 3 * ${#escapes})))
    if [ "$hidden" != yes ] && [ "$bytes" -gt 0 ] \
        && { [ "$bytes" -lt 8 ] || [ "$bytes" -gt 64 ] || { [ "$bytes" -eq 64 ] && [[ $value == *[!0-9A-Fa-f]* ]]; }; } \
        && [ "$(nmcli -g 802-11-wireless-security.key-mgmt connection show "$ssid" 2>/dev/null)" = wpa-psk ]; then
        echo "Error: Failed to modify connection '$ssid': 802-11-wireless-security.psk: property is invalid" >&2
        exit 1
    fi
else
    # nmcli works out the network's security as it makes the profile, and
    # without a password that first join fails at once.
    [ "$hidden" = yes ] || join=(dev wifi connect "$ssid")
    log=$(mktemp) || exit
    # In the background, so a cancel is handled while nmcli waits.
    nmcli "${join[@]}" >/dev/null 2>"$log" &
    pid=$!
    wait "$pid"
    code=$?
    pid=""
    [ "$code" -eq 0 ] && { rm -f "$log"; exit 0; }
    if ! nmcli connection show "$ssid" >/dev/null 2>&1; then
        cat "$log" >&2
        rm -f "$log"
        exit "$code"
    fi
    rm -f "$log"
    log=""
fi

saved() {
    nmcli -s -g 802-11-wireless-security.psk connection show "$ssid" 2>/dev/null | grep -q .
}

# Marking the password not saved (2) drops the old one, so NetworkManager asks
# nmcli for it and saves the answer. nmcli would answer every later request
# too, so a wrong password would keep it trying until nmcli gives up after
# 90 seconds: it's stopped once the password is saved.
nmcli connection modify "$ssid" 802-11-wireless-security.psk-flags 2 || exit
nmcli connection modify "$ssid" 802-11-wireless-security.psk-flags 0 || exit
[ -n "$value" ] || { nmcli "${join[@]}" & pid=$!; wait "$pid"; exit; }
log=$(mktemp) || exit
nmcli connection up "$ssid" passwd-file /dev/fd/3 3< <(printf '%s\n' "$secret") >/dev/null 2>"$log" &
pid=$!
until saved || ! kill -0 "$pid" 2>/dev/null; do
    sleep 0.05
done
kill "$pid" 2>/dev/null
wait "$pid"
code=$?
pid=""
if [ "$code" -eq 0 ] || ! saved; then
    cat "$log" >&2
    rm -f "$log"
    exit "$code"
fi
rm -f "$log"

# In the background, so a cancel is handled while nmcli waits.
nmcli "${join[@]}" &
pid=$!
wait "$pid"
