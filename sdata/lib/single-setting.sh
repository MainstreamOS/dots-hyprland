# Sourced by functions.sh, and by migrations.sh for an older exp-update.

# shellcheck shell=bash

# Prints the setting's name when a release file holds only one: a flag for an app, or a variable
# for a Flatpak app.
single_setting_name() {
  local lines
  case "$1" in *-flags.conf | */flatpak/overrides/*) ;; *) return 1 ;; esac
  mapfile -t lines < <(grep -vE '^[[:space:]]*(#|\[|$)' "$1" 2>/dev/null)
  [[ ${#lines[@]} -eq 1 && "${lines[0]}" == ?*=* && "${lines[0]}" != *[[:space:]]* ]] || return 1
  printf '%s' "${lines[0]%%=*}"
}

# Adds that setting to a home copy, since the rest of the copy is the user's own. One that already
# names the setting stays as it is. Returns 1 for a release file with more in it.
add_single_setting() {
  local repo_file="$1" home_file="$2" name
  name=$(single_setting_name "$repo_file") || return 1
  grep -qF -- "$name" "$home_file" 2>/dev/null && return 0
  if [[ "${DRY_RUN:-false}" == true ]]; then
    echo "[DRY-RUN] Would add $name to $home_file"
  elif { [[ -z "$(tail -c 1 "$home_file")" ]] || echo; cat "$repo_file"; } 2>/dev/null >>"$home_file"; then
    echo "Added $name to $home_file"
  else
    echo "Could not add $name to $home_file; it is left as it was"
  fi
  return 0
}

# For an exp-update from before this file, which settles every difference through this function.
single_setting_wrap_older_runner() {
  eval "_single_setting_prior_$(declare -f handle_file_conflict)"
  handle_file_conflict() {
    add_single_setting "$1" "$2" || _single_setting_prior_handle_file_conflict "$@"
  }
}
