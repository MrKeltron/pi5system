#!/usr/bin/env bash
# pi5system uninstaller: removes what install.sh set up, one part or everything.
#
# Usage:  sudo ./uninstall.sh                 pick what to remove from a menu
#         sudo ./uninstall.sh plex widget     remove just these
#         sudo ./uninstall.sh --all           remove everything pi5system installed
#         sudo ./uninstall.sh --all --purge   ...and delete app data (chats, models, settings)
#
# Never deletes the files on your NAS drive. Original system files are put back from backups.

set -uo pipefail

REPO_DIR=$(dirname "$(readlink -f "$0")")
VERSION=$(cat "$REPO_DIR/VERSION" 2>/dev/null || echo dev)

if [[ $EUID -ne 0 ]]; then
  echo "This needs admin rights. Re-running with sudo (it may ask for your password)..."
  exec sudo -E bash "$0" "$@"
fi

# shellcheck source=lib/ui.sh
source "$REPO_DIR/lib/ui.sh"
# shellcheck source=lib/core.sh
source "$REPO_DIR/lib/core.sh"

usage() {
  cat <<USAGE
pi5system $VERSION uninstaller

  sudo ./uninstall.sh [options] [component ...]

Options
  (none)        menu: choose what to remove
  --all         remove everything pi5system installed
  --purge       with --all: also delete app data in the pi-server folder (asks you to type DELETE)
  -y, --yes     no questions (keeps data, keeps the NAS drive mounted)
  --dry-run     show what would be removed, change nothing
  -h, --help    this help

Your NAS files are never deleted. Docker and Tailscale programs stay installed (see the notes printed).
USAGE
}

ASSUME_YES=0; ALL=0; PURGE=0; DRY_RUN=0; WANT=()
load_components
while (($#)); do
  case $1 in
    --all) ALL=1 ;;
    --purge) PURGE=1 ;;
    -y|--yes) ASSUME_YES=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "Unknown option $1 (see --help)"; exit 2 ;;
    *) [[ -n ${C_TITLE[$1]:-} ]] || { echo "Unknown component '$1'. Components: ${COMPONENTS[*]}"; exit 2; }
       WANT+=("$1") ;;
  esac
  shift
done
export ASSUME_YES
if ((PURGE && !ALL)); then echo "--purge only works together with --all"; exit 2; fi

mkdir -p "$LOG_DIR"
LOG_FILE=$LOG_DIR/uninstall-$(date +%Y%m%d-%H%M%S).log
[[ -f $STATE_FILE ]] || die "Nothing to remove: pi5system is not installed here."
load_settings
load_secrets

exec 9>/run/pi5system.lock
flock -n 9 || die "Another pi5system install/uninstall is running."

banner "$VERSION"

declare -A SEL
if ((ALL)); then
  for c in "${COMPONENTS[@]}"; do is_installed "$c" && SEL[$c]=1; done
elif ((${#WANT[@]})); then
  for c in "${WANT[@]}"; do
    if is_installed "$c"; then SEL[$c]=1; else warn "$c is not installed"; fi
  done
elif [[ -t 0 && $ASSUME_YES == 0 ]]; then
  INST=(); for c in "${COMPONENTS[@]}"; do is_installed "$c" && INST+=("$c"); done
  while :; do
    say "Choose what to remove"
    i=1
    for c in "${INST[@]}"; do
      mark="[ ]"; [[ -n ${SEL[$c]:-} ]] && mark="[${C_RED}x${C_OFF}]"
      printf '    %2d %s %-22s %s\n' "$i" "$mark" "${C_TITLE[$c]}" "${C_DIM}${C_DESC[$c]}${C_OFF}"
      i=$((i + 1))
    done
    echo
    read -r -p "    Numbers to select (e.g. 2 5), a = all, Enter to continue, q to quit: " ans
    [[ $ans == q ]] && exit 0
    [[ -z $ans ]] && break
    if [[ $ans == a ]]; then for c in "${INST[@]}"; do SEL[$c]=1; done; continue; fi
    for n in $ans; do
      [[ $n =~ ^[0-9]+$ ]] && (( n >= 1 && n <= ${#INST[@]} )) || continue
      c=${INST[$((n - 1))]}
      if [[ -n ${SEL[$c]:-} ]]; then unset "SEL[$c]"; else SEL[$c]=1; fi
    done
  done
else
  usage; exit 2
fi
((${#SEL[@]})) || { info "Nothing selected."; exit 0; }

# Removing something also removes what depends on it (e.g. docker -> every app).
changed=1
while ((changed)); do
  changed=0
  for c in "${COMPONENTS[@]}"; do
    is_installed "$c" || continue
    [[ -n ${SEL[$c]:-} ]] && continue
    for d in ${C_DEPS[$c]}; do
      if [[ -n ${SEL[$d]:-} ]]; then
        SEL[$c]=1; changed=1
        info "${C_TITLE[$c]} needs ${C_TITLE[$d]}, so it is removed too"
        break
      fi
    done
  done
done

ORDER=()
for ((i = ${#COMPONENTS[@]} - 1; i >= 0; i--)); do
  c=${COMPONENTS[$i]}; [[ -n ${SEL[$c]:-} ]] && ORDER+=("$c")
done

say "Plan"
for c in "${ORDER[@]}"; do status_line "$c" remove "${C_TITLE[$c]}"; done
((PURGE)) && warn "App data in $PI5_DIR (chats, models, Plex library info, settings, passwords) will be DELETED."
info "Your NAS files in $PI5_NAS are never deleted."
if ((DRY_RUN)); then info "Dry run: nothing was changed."; exit 0; fi
if ((!ASSUME_YES)); then
  [[ -t 0 ]] || die "Run with --yes to remove without questions."
  ask "Go ahead?" n || exit 0
fi
if ((PURGE)); then
  confirm_word "Delete all app data in $PI5_DIR?" DELETE || { warn "Not purging. Data is kept."; PURGE=0; }
fi

for c in "${ORDER[@]}"; do
  say "Removing ${C_TITLE[$c]}"
  if "${c}_uninstall"; then mark_removed "$c"; else warn "${C_TITLE[$c]} was not fully removed (see $LOG_FILE)"; fi
done

if is_installed base; then
  is_installed dashboard && dashboard_apps
  write_login_sheet
else
  if ((PURGE)); then
    docker image rm local/hailo-ollama:5.1.1 >/dev/null 2>&1
    rm -rf "${PI5_DIR:?}"
    rm -f "$PI5_USER_HOME/PI-SERVER-PASSWORDS.txt"
    ok "Deleted $PI5_DIR and the logins file"
  else
    info "Kept your app data and passwords in $PI5_DIR (delete it yourself if you don't need it)"
  fi
  rm -rf "$ETC_DIR"
  rm -rf /opt/pi5system
  ok "pi5system is fully removed"
fi
((NEED_REBOOT)) && warn "Restart the Pi to finish (sudo reboot)."
say "Done"
