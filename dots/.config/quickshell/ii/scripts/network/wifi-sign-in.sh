#!/usr/bin/env bash
# Joins a Wi-Fi network that signs in with a user name (WPA-Enterprise, 802.1X).
#   wifi-sign-in.sh details SSID
#     The saved profile's 802.1X settings as nmcli prints them, secrets left out.
#   wifi-sign-in.sh connect SSID HIDDEN MODE EAP PHASE2 IDENTITY ANON DOMAIN CA CA_FILE IFNAME CLIENT_CERT KEY_MGMT
#     HIDDEN is yes or no, MODE full or credentials (user name and password only,
#     for a network with a sign-in saved), EAP peap, ttls or tls (CLIENT_CERT is
#     then a .p12 or .pfx file), CA system, file or none, KEY_MGMT wpa-eap or
#     wpa-eap-suite-b-192. The secrets come on stdin as nmcli passwd-file lines
#     and reach nmcli through fd 3, so they're never on a command line or in a file.
#     Exits 0 signed in, 3 profile refused (nmcli's reason on stderr), 4 sign-in
#     failed (eap=cert, eap=key or eap=credentials on stdout when the journal says
#     why), 5 no sign-in saved for credentials alone, 143 canceled. The password
#     that signs in is saved, unless the profile asks for it each time, and the
#     other method's secret is dropped. A saved sign-in that fails is put back as
#     it was, with no password saved. A home (WPA2 or WPA3 Personal) profile for
#     the same network is left as it is: the sign-in gets a profile of its own
#     with the home one's network settings, and the home one is deleted only
#     once that signs in.
set -u

action=${1:-}
ssid=${2:-}

# Profiles are matched by the network name they store, not their own name,
# and one already set up for 802.1X wins.
find_profile() {
    local uuid type stored first=""
    while IFS=: read -r uuid type; do
        [ "$type" = 802-11-wireless ] || continue
        stored=$(nmcli -e no -g 802-11-wireless.ssid connection show uuid "$uuid" 2>/dev/null)
        [ "$stored" = "$ssid" ] || continue
        case $(nmcli -g 802-11-wireless-security.key-mgmt connection show uuid "$uuid" 2>/dev/null) in
            wpa-eap*) echo "$uuid"; return ;;
        esac
        [ -n "$first" ] || first=$uuid
    done < <(nmcli -t -f UUID,TYPE connection show 2>/dev/null)
    [ -n "$first" ] && echo "$first"
}

if [ "$action" = details ]; then
    uuid=$(find_profile)
    [ -n "$uuid" ] || exit 1
    exec nmcli -e no -t -f 802-11-wireless.ssid,802-11-wireless-security.key-mgmt,802-1x connection show uuid "$uuid"
fi
[ "$action" = connect ] || exit 2

hidden=$3 mode=$4 eap=$5 phase2=$6 identity=$7 anon=$8 domain=$9 ca=${10} ca_file=${11} ifname=${12:-} client_cert=${13:-} key_mgmt=${14:-wpa-eap}
exec 3<&0 0</dev/null

uuid=$(find_profile)
saved_key_mgmt=""
[ -n "$uuid" ] && saved_key_mgmt=$(nmcli -g 802-11-wireless-security.key-mgmt connection show uuid "$uuid" 2>/dev/null)
home=""
created=0
modified=0
pid=""

# nmcli reads a private key as "path [password]", split at spaces a backslash doesn't escape.
escape_key() {
    local s=${1//\\/\\\\}
    s=${s//$'\t'/\\$'\t'}
    printf '%s' "${s// /\\ }"
}

# A saved sign-in keeps its method, which says which secret to clear. Without
# one, credentials alone can't sign in safely: the server domain or a
# certificate has to come from the full form.
if [ "$mode" = credentials ]; then
    saved_eap=""
    [ -n "$uuid" ] && saved_eap=$(nmcli -g 802-1x.eap connection show uuid "$uuid" 2>/dev/null)
    [ -n "$saved_eap" ] || exit 5
    eap=${saved_eap%%,*}
fi
# A home profile isn't changed: the sign-in is set up on a new one beside it.
if [ -n "$uuid" ] && [ "$mode" = full ]; then
    case $saved_key_mgmt in
        wpa-eap*) ;;
        *) home=$uuid uuid="" ;;
    esac
fi

settings=(802-1x.identity "$identity")
if [ "$mode" = full ]; then
    settings+=(wifi-sec.key-mgmt "$key_mgmt" 802-1x.eap "$eap" 802-1x.anonymous-identity "$anon"
        802-1x.domain-suffix-match "$domain" 802-1x.phase2-autheap "")
    # nmcli takes the certificate out of the same .p12 or .pfx file.
    if [ "$eap" = tls ]; then
        # Named too, though nmcli fills it in, so a failed try puts the old one back.
        settings+=(802-1x.phase2-auth "" 802-1x.client-cert "$client_cert" 802-1x.private-key "$(escape_key "$client_cert")")
    else
        settings+=(802-1x.phase2-auth "$phase2" 802-1x.private-key "" 802-1x.client-cert "")
    fi
    case $ca in
        system) settings+=(802-1x.system-ca-certs yes 802-1x.ca-cert "") ;;
        file) settings+=(802-1x.system-ca-certs no 802-1x.ca-cert "$ca_file") ;;
        *) settings+=(802-1x.system-ca-certs no 802-1x.ca-cert "") ;;
    esac
fi
[ -n "$uuid" ] && [ "$hidden" = yes ] && settings+=(802-11-wireless.hidden yes)
# With no saved password NetworkManager asks nmcli for the new one and saves
# it, and one try fails a wrong password in about 30 s instead of 90. A profile
# that asks each time (2) tries as agent-owned (1): nothing is saved, and a wrong
# password fails as fast, where 2 retries it for a minute. Its flags go back after.
secret=802-1x.password
[ "$eap" = tls ] && secret=802-1x.private-key-password
flags=0
keep=""
if [ -n "$uuid" ]; then
    saved_flags=$(nmcli -g "$secret-flags" connection show uuid "$uuid" 2>/dev/null)
    [[ $saved_flags =~ ^[0-9]+$ ]] && (( saved_flags & 2 )) && flags=1 keep=$saved_flags
fi
settings+=("$secret-flags" "$flags" connection.auth-retries 1)

# One "setting.property:value" line each for the fields in $2, in nmcli's order;
# a value with line breaks, such as a proxy script, goes on over the lines after it.
read_settings() {
    local -n keys_out=$3 values_out=$4
    local line key="" field names=""
    for field in ${2//,/ }; do names+="|${field%%.*}"; done
    while IFS= read -r line; do
        if [[ $line =~ ^(${names#|})\.[a-z0-9-]+: ]]; then
            key=${line%%:*}
            keys_out+=("$key")
            values_out[$key]=${line#*:}
        elif [ -n "$key" ]; then
            values_out[$key]+=$'\n'$line
        fi
    done < <(nmcli -e no -t -f "$2" connection show uuid "$1" 2>/dev/null)
}

# What this try changes on a saved sign-in, to put back if it fails. The
# password isn't: NetworkManager saves the one just tried as soon as it has it.
restore=()
retries=-1
if [ -n "$uuid" ]; then
    retries=$(nmcli -g connection.auth-retries connection show uuid "$uuid" 2>/dev/null)
    retries=${retries:--1}
    case $saved_key_mgmt in
        wpa-eap*)
            # nmcli reads settings by their full names only.
            fields=""
            for ((i = 0; i < ${#settings[@]}; i += 2)); do
                [ "${settings[i]}" = connection.auth-retries ] || fields+=,${settings[i]/#wifi-sec./802-11-wireless-security.}
            done
            saved_keys=()
            declare -A saved=()
            read_settings "$uuid" "${fields#,}" saved_keys saved
            for ((i = 0; i < ${#settings[@]}; i += 2)); do
                key=${settings[i]}
                [ "$key" = connection.auth-retries ] && continue
                full=${key/#wifi-sec./802-11-wireless-security.}
                [[ -v saved[$full] ]] || continue
                value=${saved[$full]}
                case $key in
                    802-1x.private-key | 802-1x.client-cert | 802-1x.ca-cert)
                        # A file or a smart card can be named again; a key stored in the profile can't.
                        case $value in "" | /* | file://* | pkcs11:*) ;; *) continue ;; esac
                        [ "$key" = 802-1x.private-key ] && value=$(escape_key "$value") ;;
                esac
                restore+=("$key" "$value")
            done ;;
    esac
fi

# An empty password in a modify keeps the saved one, which would be sent instead
# of the one on fd 3. Marking it not saved (2) drops it.
forget_secret() {
    nmcli connection modify uuid "$uuid" "${1:-$secret}-flags" 2 >/dev/null 2>&1
}

finish() {
    if [ "$created" = 1 ]; then
        nmcli connection delete uuid "$uuid" >/dev/null 2>&1
    elif [ "$modified" = 1 ]; then
        forget_secret
        nmcli connection modify uuid "$uuid" "$secret-flags" "${keep:-0}" "${restore[@]}" connection.auth-retries "$retries" >/dev/null 2>&1
    fi
}
# The form copies each picked certificate to its own file, named after the
# network. Once a sign-in works, copies that no saved profile names are removed.
remove_old_copies() {
    local f used
    used=$(nmcli -t -f UUID connection show 2>/dev/null | while IFS= read -r u; do
        nmcli -e no -g 802-1x.ca-cert,802-1x.client-cert,802-1x.private-key connection show uuid "$u" 2>/dev/null
    done)
    for f in "${XDG_DATA_HOME:-$HOME/.local/share}/mainstream/wifi-certificates/${ssid//[^A-Za-z0-9._-]/_}"-*; do
        [ -f "$f" ] || continue
        case $used in *"$f"*) continue ;; esac
        rm -f -- "$f"
    done
}

# What a sign-in beside a home profile keeps from it: addresses, DNS, routes,
# metered, firewall zone, proxy, MAC address and band. Never its security.
copy_fields=ipv4,ipv6,proxy,connection.metered,connection.autoconnect-priority,connection.zone
copy_fields+=,802-11-wireless.cloned-mac-address,802-11-wireless.mac-address-randomization
copy_fields+=,802-11-wireless.band,802-11-wireless.channel,802-11-wireless.bssid

copy_home_settings() {
    local -a home_keys=() new_keys=() changes=() methods=()
    local -A home_values=() new_values=()
    local key i
    read_settings "$home" "$copy_fields" home_keys home_values
    read_settings "$uuid" "$copy_fields" new_keys new_values
    for key in "${home_keys[@]}"; do
        [ "${new_values[$key]-}" = "${home_values[$key]}" ] && continue
        # A manual method is refused until its addresses are in.
        case $key in
            ipv4.method | ipv6.method) methods+=("$key" "${home_values[$key]}") ;;
            *) changes+=("$key" "${home_values[$key]}") ;;
        esac
    done
    changes+=("${methods[@]}")
    [ ${#changes[@]} -gt 0 ] || return 0
    nmcli connection modify uuid "$uuid" "${changes[@]}" >/dev/null 2>&1 && return 0
    # A value nmcli can't take back as it printed it costs only that setting.
    for ((i = 0; i < ${#changes[@]}; i += 2)); do
        nmcli connection modify uuid "$uuid" "${changes[i]}" "${changes[i + 1]}" >/dev/null 2>&1
    done
}

# NetworkManager keeps trying after nmcli is stopped, and could still connect.
trap '[ -n "$pid" ] && { kill "$pid" 2>/dev/null; nmcli connection down uuid "$uuid" >/dev/null 2>&1; }; finish; exit 143' TERM

if [ -z "$uuid" ]; then
    uuid=$(cat /proc/sys/kernel/random/uuid)
    # Set first: a cancel that lands during the add still removes it.
    created=1
    # Off until signed in, so NetworkManager doesn't try it before nmcli can answer.
    nmcli connection add type wifi con-name "$ssid" ssid "$ssid" connection.uuid "$uuid" \
        connection.autoconnect no 802-11-wireless.hidden "$hidden" "${settings[@]}" >/dev/null \
        || { created=0; exit 3; }
    [ -n "$home" ] && copy_home_settings
else
    # Set first, as with created: a cancel during the modify still puts it back.
    modified=1
    nmcli connection modify uuid "$uuid" "${settings[@]}" >/dev/null || { modified=0; exit 3; }
    forget_secret && nmcli connection modify uuid "$uuid" "$secret-flags" "$flags" >/dev/null 2>&1 || { finish; exit 3; }
fi

up=(-w 60 connection up uuid "$uuid")
[ -n "$ifname" ] && up+=(ifname "$ifname")
start=$(date +%s)
# In the background, so a cancel is handled while nmcli waits.
nmcli "${up[@]}" passwd-file /dev/fd/3 &
pid=$!
wait "$pid"
code=$?
pid=""
exec 3<&-

if [ "$code" -eq 0 ]; then
    after=(connection.auth-retries "$retries")
    [ "$created" = 1 ] && after+=(connection.autoconnect yes)
    [ -n "$keep" ] && after+=("$secret-flags" "$keep")
    nmcli connection modify uuid "$uuid" "${after[@]}" >/dev/null 2>&1
    if [ "$mode" = full ] && [ "$created" = 0 ]; then
        other=802-1x.private-key-password
        [ "$eap" = tls ] && other=802-1x.password
        other_flags=$(nmcli -g "$other-flags" connection show uuid "$uuid" 2>/dev/null)
        forget_secret "$other" && nmcli connection modify uuid "$uuid" "$other-flags" "${other_flags:-0}" >/dev/null 2>&1
    fi
    [ "$mode" = full ] && remove_old_copies
    # Last: a cancel up to here deletes the new profile and keeps the home one.
    created=0
    [ -n "$home" ] && nmcli connection delete uuid "$home" >/dev/null 2>&1
    exit 0
fi

# nmcli says "Secrets were required" for a wrong password and a refused
# certificate alike; wpa_supplicant's own lines tell them apart.
case $(journalctl -b -q -o cat --no-pager --since "@$start" _COMM=wpa_supplicant 2>/dev/null) in
    *CTRL-EVENT-EAP-TLS-CERT-ERROR*) echo eap=cert ;;
    *"Failed to load private key"* | *PKCS12* | *PKCS#12*) [ "$eap" = tls ] && echo eap=key ;;
    *CTRL-EVENT-EAP-FAILURE*) echo eap=credentials ;;
esac
finish
exit 4
