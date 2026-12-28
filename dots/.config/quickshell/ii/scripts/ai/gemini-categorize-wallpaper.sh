#!/usr/bin/env bash

if [[ -z "$1" ]]; then
    echo "Usage: $0 <image_path> [model] [prompt]"
    echo "Tip: set GEMINI_WALLPAPER_MODEL and/or GEMINI_WALLPAPER_PROMPT to provide defaults."
    exit 1
fi

# Variables
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE_IMG_PATH="$1"
WALLPAPER_NAME="$(basename "$SOURCE_IMG_PATH")"
PROMPT="${3:-${GEMINI_WALLPAPER_PROMPT:-Categorize the wallpaper. Its file name is $WALLPAPER_NAME}}"
RESIZED_IMG_PATH="${XDG_RUNTIME_DIR:-/run/user/$UID}/quickshell/ai/wallpaper.jpg"
SHELL_CONFIG_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/illogical-impulse/config.json"

# Only the Yes policy allows online models. No, Local only and a missing value send nothing.
[[ "$(jq -r '.policies.ai? // 0' "$SHELL_CONFIG_FILE" 2>/dev/null)" == "1" ]] || exit 0

# Without a key nothing is sent; nothing is cached either, so it asks again once one is set.
API_KEY=$(secret-tool lookup 'application' 'illogical-impulse' | jq -r '.apiKeys.gemini // empty')
[[ -n "$API_KEY" ]] || exit 0

# The model catalog names the model, unless one was passed in.
catalog_model() {
    python3 "${SCRIPT_DIR}/catalog_loader.py" get scripts.wallpaperCategorize.model gemini-3.5-flash-lite 2>/dev/null \
        || echo gemini-3.5-flash-lite
}
MODEL="${2:-${GEMINI_WALLPAPER_MODEL:-$(catalog_model)}}"

# Resize image for speed
mkdir -p "$(dirname "$RESIZED_IMG_PATH")"
# A video wallpaper is judged by its first frame, read by ffmpeg alone:
# magick would decode every frame into memory first.
case "${SOURCE_IMG_PATH,,}" in
    *.mp4|*.webm|*.mkv|*.avi|*.mov|*.m4v|*.ogv)
        ffmpeg -nostdin -v error -y -i "$SOURCE_IMG_PATH" -frames:v 1 -vf scale=200:-2 -q:v 10 "$RESIZED_IMG_PATH"
        ;;
    *)
        magick "$SOURCE_IMG_PATH" -resize 200x -quality 50 "$RESIZED_IMG_PATH"
        ;;
esac

# Encode image to base64
if [[ "$(base64 --version 2>&1)" = *"FreeBSD"* ]]; then
    B64FLAGS="--input"
else
    B64FLAGS="-w0"
fi
B64DATA="$(base64 $B64FLAGS $RESIZED_IMG_PATH)"
# echo $B64DATA

# Prepare request data
payload='{
    "contents": [{
        "parts":[
            {
                "inline_data": {
                "mime_type":"image/jpeg",
                "data": "'"$B64DATA"'"
                }
            },
            {"text": "'"$PROMPT"'"}
        ]
    }],
    "generationConfig": {
        "responseMimeType": "application/json",
        "responseSchema": {
            "type": "string",
            "enum": [ "abstract", "anime", "city", "minimalist", "landscape", "plants", "person", "space" ]
        }
    }
}'
# echo "$payload" | jq

# Make the request
response=$(curl "https://generativelanguage.googleapis.com/v1beta/models/${MODEL}:generateContent" \
-H "x-goog-api-key: $API_KEY" \
-H 'Content-Type: application/json' \
-X POST \
-d "$payload" 2> /dev/null)
# echo "$response" | jq

# Prints nothing on an error, so switchwall.sh does not cache a bad category.
echo "$response" | jq -r '.candidates[0].content.parts[0].text // empty | (fromjson? // .)
    | select(IN("abstract", "anime", "city", "minimalist", "landscape", "plants", "person", "space"))'
