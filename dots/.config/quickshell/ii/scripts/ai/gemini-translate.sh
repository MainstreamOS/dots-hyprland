#!/usr/bin/env bash

if [[ -z "$1" ]]; then
    echo "Usage: $0 <target_locale> [model]"
    exit 1
fi

# Variables
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
SHELL_CONFIG_DIR="$XDG_CONFIG_HOME/illogical-impulse"
SHELL_CONFIG_FILE="${SHELL_CONFIG_DIR}/config.json"
TRANSLATIONS_DIR="${SCRIPT_DIR}/../../translations"
TRANSLATIONS_TARGET_DIR="${SHELL_CONFIG_DIR}/translations"
SOURCE_LOCALE="en_US"
NOTIFICATION_APP_NAME="Shell"
TARGET_LOCALE="$1"

# A value from the model catalog, or the default given last when it cannot be read.
catalog_value() {
    python3 "${SCRIPT_DIR}/catalog_loader.py" get "$@" 2>/dev/null || printf '%s\n' "${@: -1}"
}
CATALOG_MODEL="$(catalog_value scripts.translate.model gemini-3.8-flash)"
MODEL="${2:-${GEMINI_MODEL:-$CATALOG_MODEL}}"
# Gemini 3 and 4 cannot turn thinking off; low leaves room in their output cap for a whole part.
# The catalog names the level for its own model.
if [[ "$MODEL" == "$CATALOG_MODEL" ]]; then
    THINKING_LEVEL="$(catalog_value --allow-empty scripts.translate.thinkingLevel low)"
elif [[ "$MODEL" == gemini-3* || "$MODEL" == gemini-4* ]]; then
    THINKING_LEVEL="low"
else
    THINKING_LEVEL=""
fi

# Check source coverage without rewriting shipped catalogs. Stop before any API
# request if new source strings still need to be added to en_US.json.
"${TRANSLATIONS_DIR}/tools/manage-translations.sh" status -l "$SOURCE_LOCALE" || exit $?
mkdir -p "$TRANSLATIONS_TARGET_DIR"

fail() {
    notify-send "Translation failed" "Nothing was changed. ${1:-The answer was not a complete translation.}" -a "$NOTIFICATION_APP_NAME"
    exit 1
}

SOURCE_FILE="${TRANSLATIONS_DIR}/${SOURCE_LOCALE}.json"
WORK_DIR="$(mktemp -d)" || fail
trap 'rm -rf "$WORK_DIR"' EXIT

# The whole file is more than one answer can hold, and more than one argument can.
PART_SIZE=250
# Numbers stand in for the keys, since a long key rarely comes back unchanged.
instruction='You are to translate the user interface of a **desktop shell**. Given a JSON object of numbered texts, return a JSON with the same structure, with numbers unchanged and values translated to '"$TARGET_LOCALE"'. Be as **concise** as possible to save screen space, and make sure terminology is relevant (e.g. "discharging" refers to the battery status).'

# Get API key
API_KEY=$(secret-tool lookup 'application' 'illogical-impulse' | jq -r '.apiKeys.gemini')

# Notify start
notify-send "Translation started" "It'll take several minutes. A notification will pop up when it's done, so feel free to do something else in the meantime." -a "$NOTIFICATION_APP_NAME"

# Asks for the part in part.json and adds the answer to done.json, only if it has every text.
translate_part() {
    jq -n \
        --arg instruction "$instruction" \
        --rawfile texts "$WORK_DIR/part.json" \
        --arg thinking_level "$THINKING_LEVEL" \
        '{
            contents: [{
                parts: [
                    {text: ($instruction + "\n```\n" + $texts + "```\n")}
                ]
            }],
            generationConfig: ({ responseMimeType: "application/json" }
                + (if $thinking_level != "" then { thinkingConfig: { thinkingLevel: $thinking_level } } else {} end))
        }' > "$WORK_DIR/payload.json" || return 1
    curl "https://generativelanguage.googleapis.com/v1beta/models/${MODEL}:generateContent" \
        -H "x-goog-api-key: $API_KEY" \
        -H 'Content-Type: application/json' \
        -X POST \
        --data-binary "@$WORK_DIR/payload.json" > "$WORK_DIR/response.json" 2> /dev/null
    jq -e --slurpfile asked "$WORK_DIR/part.json" '.candidates[0].content.parts[0].text | fromjson
        | select(type == "object" and keys == ($asked[0] | keys) and all(.[]; type == "string" and length > 0))' \
        "$WORK_DIR/response.json" >> "$WORK_DIR/done.json" 2> /dev/null
}

count=$(jq 'length' "$SOURCE_FILE")
for ((from = 0; from < count; from += PART_SIZE)); do
    jq -c --argjson from "$from" --argjson size "$PART_SIZE" \
        '[.[]] | to_entries[$from:$from + $size] | map({key: (.key | tostring), value}) | from_entries' \
        "$SOURCE_FILE" > "$WORK_DIR/part.json" || fail
    for pause in 20 60 0; do
        translate_part && break
        # An error such as a wrong key stays; a limit, an outage or an incomplete answer can pass.
        if ((pause == 0)) || jq -e '.error.code // 500 | . < 500 and . != 429' "$WORK_DIR/response.json" > /dev/null 2>&1; then
            fail "$(jq -r '.error.message // (.candidates[0].finishReason | select(. != null and . != "STOP")) // empty' "$WORK_DIR/response.json" 2> /dev/null)"
        fi
        sleep "$pause"
    done
done

# Only a translation with every text replaces the language file and switches the language.
target="${TRANSLATIONS_TARGET_DIR}/${TARGET_LOCALE}.json"
jq --slurpfile done "$WORK_DIR/done.json" '($done | add) as $texts
    | keys_unsorted | to_entries | map({key: .value, value: $texts[.key | tostring]}) | from_entries' \
    "$SOURCE_FILE" > "$target.tmp" && mv "$target.tmp" "$target" || { rm -f "$target.tmp"; fail; }
jq --arg locale "$TARGET_LOCALE" '.language.ui = $locale' "$SHELL_CONFIG_FILE" > "${SHELL_CONFIG_FILE}.tmp" && mv "${SHELL_CONFIG_FILE}.tmp" "$SHELL_CONFIG_FILE"
notify-send "Translation complete" "Enjoy! In case you wanna refine it, the file is in ${TRANSLATIONS_TARGET_DIR}/${TARGET_LOCALE}.json" -a "$NOTIFICATION_APP_NAME"
