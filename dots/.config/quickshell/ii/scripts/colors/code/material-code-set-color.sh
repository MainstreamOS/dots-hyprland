#!/usr/bin/env bash
COLOR_FILE_PATH="${XDG_STATE_HOME:-$HOME/.local/state}/quickshell/user/generated/color.txt"

# Define an array of possible VSCode settings file paths for various forks
settings_paths=(
    "${XDG_CONFIG_HOME:-$HOME/.config}/Code/User/settings.json"
    "${XDG_CONFIG_HOME:-$HOME/.config}/VSCodium/User/settings.json"
    "${XDG_CONFIG_HOME:-$HOME/.config}/Code - OSS/User/settings.json"
    "${XDG_CONFIG_HOME:-$HOME/.config}/Code - Insiders/User/settings.json"
    "${XDG_CONFIG_HOME:-$HOME/.config}/Cursor/User/settings.json"
    "${XDG_CONFIG_HOME:-$HOME/.config}/Antigravity/User/settings.json"
    "${XDG_CONFIG_HOME:-$HOME/.config}/Windsurf/User/settings.json"
    
    # Add more paths as needed for other forks
)

new_color=$(cat "$COLOR_FILE_PATH")

# Loop through each settings file path
for CODE_SETTINGS_PATH in "${settings_paths[@]}"; do
    # Only a file that already has the key is touched: these files allow comments and
    # trailing commas, so adding one by hand could leave a file the editor won't save to.
    if [[ -f "$CODE_SETTINGS_PATH" ]] && grep -q '"material-code.primaryColor"' "$CODE_SETTINGS_PATH"; then
        # The second expression takes out a stray comma before the key, which the editor can't read.
        sed -i -z -E \
            -e "s/(\"material-code.primaryColor\"\s*:\s*\")[^\"]*(\")/\1${new_color}\2/g" \
            -e 's/(^|\n)(([^/\n]|\/[^/\n])*[{,])[ \t\r]*\n?,\n(  "material-code\.primaryColor")/\1\2\n\4/' \
            "$CODE_SETTINGS_PATH"
    fi
done

