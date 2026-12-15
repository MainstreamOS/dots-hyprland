# Translations for the scripts the shell drives, the update helper first of
# all. They print into the same panes the shell translates, so their words
# have to come from the same place: the language the shell is set to and the
# same JSON files, keyed by the English text, with the English text as the
# fallback. A script that says t "Some message" reaches translators once the
# message is in translations/en_US.json, which is what tr-keys.py checks.
#
# Sourced, never executed. tr_init [user] picks the language the way
# Translation.qml does: the shell's language.ui setting when it names one,
# the environment's locale otherwise. Called before a script forces its own
# locale for tool output, since that is not the user's language.
#
#   t  "English text"            prints the translation, or the text
#   tf "Installed %s files" 12   the same through printf
#
# The files are read for the user the script runs for: under sudo that is
# the caller, whose home holds the shell's copy and the generated ones. Run
# as root, they are read as that person, with a time and size limit, and
# kept in memory: a link to a file only root can read gives nothing, and a
# pipe in their place can't hold the script up.

MAINSTREAM_TR_LANG="en_US"
MAINSTREAM_TR_DATA=()

_tr_read() {  # $1 = the person, $2 = a file of theirs
    if [ "$(id -u)" = 0 ] && [ -n "$1" ] && [ "$1" != root ]; then
        runuser -u "$1" -- timeout 5 head -c 8388608 -- "$2" 2>/dev/null
    else
        timeout 5 head -c 8388608 -- "$2" 2>/dev/null
    fi
}

tr_init() {
    local user="${1:-${SUDO_USER:-${USER:-}}}" home lang f data
    home="$( { getent passwd "$user" 2>/dev/null || true; } | cut -d: -f6)"
    [ -n "$home" ] || home="${HOME:-/root}"
    # A script run as root for nobody in particular still speaks to the one
    # person whose home holds the shell, so that home is the one read, for
    # the language as much as for the files.
    if [ "$(id -u)" = 0 ] && [ ! -d "$home/.config/quickshell/ii/translations" ]; then
        for f in /home/*/.config/quickshell/ii/translations; do
            [ -d "$f" ] && { home="${f%/.config/quickshell/ii/translations}"; user="$(stat -c %U "$home" 2>/dev/null)"; break; }
        done
    fi

    lang="$(_tr_read "$user" "$home/.config/illogical-impulse/config.json" | jq -r '.language.ui // "auto"' 2>/dev/null || true)"
    # Only a language name: it becomes part of a path below.
    [[ $lang =~ ^[A-Za-z]{2,3}(_[A-Za-z0-9]{2,4})?$ ]] || lang=""
    if [ -z "$lang" ] || [ "$lang" = auto ] || [ "$lang" = null ]; then
        # A parent that already settled the language hands it down here,
        # since it may have forced its own locale for tool output since.
        lang="${MAINSTREAM_UI_LANG:-${LC_ALL:-${LC_MESSAGES:-${LANG:-en_US}}}}"
        lang="${lang%%.*}"
        lang="${lang%%@*}"
    fi
    case "$lang" in C|POSIX|"") lang=en_US ;; esac
    MAINSTREAM_TR_LANG="$lang"

    MAINSTREAM_TR_DATA=()
    for f in "$home/.config/quickshell/ii/translations/$lang.json" \
             "$home/.config/illogical-impulse/translations/$lang.json"; do
        data="$(_tr_read "$user" "$f")"
        [ -n "$data" ] && MAINSTREAM_TR_DATA+=("$data")
    done
    return 0
}

t() {
    local key="$1" data v
    for data in "${MAINSTREAM_TR_DATA[@]}"; do
        # Only a string is a translation; the shell falls back on anything else too.
        v="$(printf '%s' "$data" | jq -r --arg k "$key" 'if has($k) and (.[$k] | type == "string") then .[$k] else empty end' 2>/dev/null)" || v=""
        if [ -n "$v" ]; then
            # A translation ending in /*keep*/ is one the translator marked as final.
            v="${v%/\*keep\*/}"
            printf '%s' "${v%"${v##*[![:space:]]}"}"
            return 0
        fi
    done
    printf '%s' "$key"
}

tf() {
    local key="$1" fmt
    fmt="$(t "$key")"
    shift
    # A translation is only a format if it kept the key's %s and gained no
    # other %: a stray percent sign or a %1 from the shell's own style would
    # otherwise garble the line, so such a translation is set aside and the
    # English speaks.
    local stripped="${fmt//%s/}" keystripped="${key//%s/}"
    if [ "${stripped//%/}" != "$stripped" ] \
        || [ $(( ${#fmt} - ${#stripped} )) -ne $(( ${#key} - ${#keystripped} )) ]; then
        fmt="$key"
    fi
    # shellcheck disable=SC2059
    printf -- "$fmt" "$@"
}
