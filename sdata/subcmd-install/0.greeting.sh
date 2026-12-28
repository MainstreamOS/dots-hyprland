# This script is meant to be sourced.
# It's not for directly running.

# shellcheck shell=bash

#####################################################################################

clear 2>/dev/null || true
ms_logo
ms_section "Mainstream installer${MS_MODE_SUFFIX:-}"
ms_hint "Arch, approachable. Hyprland, at home."
printf "\n"
ms_step_raw "step 1 — install dependencies"
ms_step_raw "step 2 — set up permissions / services"
ms_step_raw "step 3 — copy config files"
printf "\n"
ms_hint "idempotent · safe to re-run · use --help for options"
printf "\n"

# Asked before anything else, since visual mode asks nothing once it is under way.
# Not answered, ufw stays on and the end of setup says what that means.
if [[ "$ask" != false && -t 0 && "$OS_GROUP_ID" == "arch" ]] && ufw_is_on; then
  ms_section "Turn ufw off?"
  ms_hint "Mainstream uses firewalld. Leaving ufw on alongside it keeps blocking your"
  ms_hint "phone, LocalSend, and shared folders. Turning ufw off lets firewalld take"
  ms_hint "over at the next restart. Any rules added to ufw will stop working, including"
  ms_hint "Docker rules set up with ufw-docker."
  ms_hint "y = yes, turn it off once firewalld is set up"
  ms_hint "n = no, leave it on (default)"
  ms_ask "===> [y/N]: " p
  case $p in
    [yY]) MS_UFW_OFF=true ;;
  esac
  printf "\n"
fi

# Visual mode is non-interactive — no per-command confirm prompt and no
# blocking pause. Visual is the default for ./setup install; pass
# --verbose to fall back to the legacy interactive prompts.
if [[ "${MS_VISUAL:-0}" == "1" ]]; then
  ask=false
else
  pause
  case $ask in
    false) true ;;
    *)
      ms_section "Confirm every command before it runs?"
      ms_hint "y = yes, ask before each (default)"
      ms_hint "n = no, just run them"
      ms_hint "a = abort"
      ms_ask "===> [Y/n/a]: " p
      case $p in
        n) ask=false ;;
        a) exit 1 ;;
        *) ask=true ;;
      esac
      ;;
  esac
fi

# Drop a start marker so cleanup_install_caches purges only the pacman packages
# THIS run downloads, leaving any pre-existing cache (e.g. a setup over an
# existing install) untouched.
mkdir -p "$(dirname "$PACMAN_CACHE_MARKER")" 2>/dev/null || true
: > "$PACMAN_CACHE_MARKER" 2>/dev/null || true
