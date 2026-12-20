#!/usr/bin/env bash
# pi5system password changer: pick an app, type a new password (hidden), and it is applied
# to the app and saved in the passwords file and the logins sheet.
#
# Usage:  sudo pi5system passwd            menu
#         sudo pi5system passwd files plex ...   (see the names in the menu)

set -uo pipefail
REPO_DIR=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)

if [[ $EUID -ne 0 ]]; then
  echo "This needs admin rights. Re-running with sudo (it may ask for your Pi password)..."
  exec sudo -E bash "$0" "$@"
fi

# shellcheck source=../lib/ui.sh
source "$REPO_DIR/lib/ui.sh"
# shellcheck source=../lib/core.sh
source "$REPO_DIR/lib/core.sh"

[[ -f $STATE_FILE ]] || die "pi5system is not installed here."
load_components
load_settings
load_secrets
mkdir -p "$LOG_DIR"
LOG_FILE=$LOG_DIR/passwd-$(date +%Y%m%d-%H%M%S).log
export ASSUME_YES=1 NO_COLOR=${NO_COLOR:-}

SECRETS=$PI5_DIR/secrets/passwords.env

# key  secret-variable  component  title
APPS=(
  "home       DASH_PASS         dashboard  Pi Home dashboard"
  "containers PORTAINER_PASS    portainer  Containers (Portainer, user admin)"
  "ai         WEBUI_PASS        ai         Pi AI chat site"
  "files      FILEBROWSER_PASS  nas        Files (File Browser)"
  "nas        SMB_PASS          nas        NAS network drive"
  "remote     GUAC_PASS         remote     Remote Desktop in the browser (Guacamole)"
  "rdp        RDP_PASS          remote     RDP apps (Windows App, Remote Desktop)"
)
field() { awk -v n="$2" '{print $n}' <<<"$1"; }
title() { cut -d' ' -f4- <<<"$(tr -s ' ' <<<"$1")"; }

AVAIL=()
for a in "${APPS[@]}"; do is_installed "$(field "$a" 3)" && AVAIL+=("$a"); done
((${#AVAIL[@]})) || die "No apps with passwords are installed."

# read_new_password MIN  -> prints the password (asks twice, hidden), or a generated one for "g"
read_new_password() {
  local min=$1 p1 p2
  while :; do
    read -r -s -p "    New password (at least $min characters, or g to make a strong one): " p1; echo >&2
    if [[ $p1 == g ]]; then gen_pass 20; return; fi
    if ((${#p1} < min)); then warn "Too short: use at least $min characters." >&2; continue; fi
    if [[ ! $p1 =~ ^[A-Za-z0-9._@%+=:,!-]+$ ]]; then
      warn "Use only letters, numbers and these symbols: . _ - @ % + = : , !" >&2; continue
    fi
    read -r -s -p "    Type it again: " p2; echo >&2
    [[ $p1 == "$p2" ]] && { printf '%s' "$p1"; return; }
    warn "They didn't match, try again." >&2
  done
}

save_secret() {  # save_secret VAR VALUE
  sed -i "s/^$1=.*/$1=$2/" "$SECRETS"
  export "$1=$2"
}

apply() {  # apply KEY VAR NEW  -> returns 0 when the app accepted the new password
  local key=$1 var=$2 new=$3 old=${!2} tok
  case $key in
    containers)
      tok=$(portainer_token) && [[ $tok != null && -n $tok ]] || { warn "Couldn't log in to Portainer with the saved password."; return 1; }
      curl -fs -X PUT "http://127.0.0.1:9000/api/users/1/passwd" -H "Authorization: Bearer $tok" \
        -d "$(jq -n --arg o "$old" --arg n "$new" '{password:$o,newPassword:$n}')" >/dev/null \
        || { warn "Portainer refused the change (it needs at least 12 characters)."; return 1; }
      save_secret "$var" "$new" ;;
    ai)
      tok=$(curl -fs -X POST http://127.0.0.1:3000/api/v1/auths/signin -H 'Content-Type: application/json' \
        -d "$(jq -n --arg e "$PI5_USER@$PI5_HOSTNAME.local" --arg p "$old" '{email:$e,password:$p}')" | jq -r '.token // empty')
      [[ -n $tok ]] || { warn "Couldn't log in to Pi AI with the saved password."; return 1; }
      curl -fs -X POST http://127.0.0.1:3000/api/v1/auths/update/password -H "Authorization: Bearer $tok" \
        -H 'Content-Type: application/json' \
        -d "$(jq -n --arg o "$old" --arg n "$new" '{password:$o,new_password:$n}')" >/dev/null \
        || { warn "Pi AI refused the change."; return 1; }
      save_secret "$var" "$new" ;;
    *)
      save_secret "$var" "$new"
      NEED[$(field "$(printf '%s\n' "${AVAIL[@]}" | grep "^$key ")" 3)]=1 ;;
  esac
}

declare -A PICK NEED
if (($#)); then
  for k in "$@"; do
    printf '%s\n' "${AVAIL[@]}" | grep -q "^$k " || die "Unknown or not installed: $k"
    PICK[$k]=1
  done
else
  [[ -t 0 ]] || die "Run this in a terminal, or name the apps: pi5system passwd home files ..."
  banner "$(cat "$REPO_DIR/VERSION")"
  while :; do
    say "Which passwords do you want to change?"
    i=1
    for a in "${AVAIL[@]}"; do
      k=$(field "$a" 1); mark="[ ]"; [[ -n ${PICK[$k]:-} ]] && mark="[${C_GREEN}x${C_OFF}]"
      printf '    %2d %s %s\n' "$i" "$mark" "$(title "$a")"; i=$((i + 1))
    done
    echo
    read -r -p "    Numbers to select (e.g. 1 4), a = all, Enter to continue, q to quit: " ans
    [[ $ans == q ]] && exit 0
    [[ -z $ans ]] && break
    if [[ $ans == a ]]; then for a in "${AVAIL[@]}"; do PICK[$(field "$a" 1)]=1; done; continue; fi
    for n in $ans; do
      [[ $n =~ ^[0-9]+$ ]] && ((n >= 1 && n <= ${#AVAIL[@]})) || continue
      k=$(field "${AVAIL[$((n - 1))]}" 1)
      if [[ -n ${PICK[$k]:-} ]]; then unset "PICK[$k]"; else PICK[$k]=1; fi
    done
  done
fi
((${#PICK[@]})) || { info "Nothing selected."; exit 0; }

CHANGED=()
for a in "${AVAIL[@]}"; do
  k=$(field "$a" 1); [[ -n ${PICK[$k]:-} ]] || continue
  var=$(field "$a" 2)
  say "$(title "$a")"
  min=8; [[ $k == containers ]] && min=12
  new=$(read_new_password "$min")
  if apply "$k" "$var" "$new"; then CHANGED+=("$(title "$a")"); ok "Saved"; fi
done

# Re-apply the parts whose apps read the password at start-up.
for c in dashboard nas remote; do
  [[ -n ${NEED[$c]:-} ]] || continue
  say "Applying to ${C_TITLE[$c]}"
  if NO_COLOR=1 "$REPO_DIR/install.sh" --yes "$c" >>"$LOG_FILE" 2>&1; then ok "Done"
  else warn "Something went wrong applying it. Details: $LOG_FILE"; fi
done

write_login_sheet
say "Finished"
for t in "${CHANGED[@]}"; do ok "Changed: $t"; done
info "Your logins sheet is updated: $PI5_USER_HOME/PI-SERVER-PASSWORDS.txt"
info "Apps take up to 30 seconds to restart with the new password."
info "Devices that remembered the old password (for example the mapped NAS drive) will ask for the new one."
