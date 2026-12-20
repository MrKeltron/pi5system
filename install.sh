#!/usr/bin/env bash
# pi5system installer: turns a Raspberry Pi 5 into a home server (AI, NAS, Plex, remote desktop).
#
# Usage:  sudo ./install.sh                  pick what to install from a menu
#         sudo ./install.sh --all            install everything that fits this Pi
#         sudo ./install.sh ai nas plex      install just these (plus what they need)
#         sudo ./install.sh --status         show what is installed and running
# More:   sudo ./install.sh --help
#
# Safe to run again at any time: it keeps your passwords and data and only fixes or updates.

set -uo pipefail

VERSION=$(cat "$(dirname "$(readlink -f "$0")")/VERSION" 2>/dev/null || echo dev)
REPO_DIR=$(dirname "$(readlink -f "$0")")

if [[ $EUID -ne 0 ]]; then
  echo "This needs admin rights. Re-running with sudo (it may ask for your password)..."
  exec sudo -E bash "$0" "$@"
fi

# shellcheck source=lib/ui.sh
source "$REPO_DIR/lib/ui.sh"
# shellcheck source=lib/core.sh
source "$REPO_DIR/lib/core.sh"

usage() {
  cat <<EOF
pi5system $VERSION installer

  sudo ./install.sh [options] [component ...]

Options
  (none)          menu: choose components (recommended ones are pre-selected)
  --all           everything that fits this Pi
  -y, --yes       no questions: use the defaults
  --list          list the components
  --status        show what is installed and running
  --passwords     show the logins file
  --dry-run       show what would be installed, change nothing
  -h, --help      this help

Settings (optional, as environment variables or in $SETTINGS_FILE)
  PI5_USER=name           whose desktop/home to use (default: the user running sudo)
  PI5_NAS=/path           where the NAS keeps files (default: ~/NAS)
  PI5_ARM_FREQ=2600       CPU speed for the overclock component, MHz
  PI5_TRADE_RADAR_DIR=..  folder with trade_radar.py for the traderadar component

Components
EOF
  local c; for c in "${COMPONENTS[@]}"; do printf '  %-12s %s\n' "$c" "${C_DESC[$c]}"; done
}

# ---------------- options ----------------
ASSUME_YES=0; DRY_RUN=0; MODE=menu; WANT=()
load_components
while (($#)); do
  case $1 in
    --all) MODE=all ;;
    -y|--yes) ASSUME_YES=1 ;;
    --list) MODE=list ;;
    --status) MODE=status ;;
    --passwords) MODE=passwords ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "Unknown option $1 (see --help)"; exit 2 ;;
    *) [[ -n ${C_TITLE[$1]:-} ]] || { echo "Unknown component '$1'. Components: ${COMPONENTS[*]}"; exit 2; }
       WANT+=("$1"); MODE=pick ;;
  esac
  shift
done
export ASSUME_YES

mkdir -p "$LOG_DIR"
LOG_FILE=$LOG_DIR/install-$(date +%Y%m%d-%H%M%S).log
load_settings
load_secrets

# ---------------- read-only modes ----------------
show_status() {
  say "pi5system $VERSION on $PI5_HOSTNAME ($(pi_model))"
  local c line
  for c in "${COMPONENTS[@]}"; do
    line=$("${c}_status" 2>/dev/null) || line="missing|"
    if ! is_installed "$c" && [[ ${line%%|*} != missing ]]; then line="${line%%|*}|${line#*|} (not installed by pi5system)"; fi
    is_installed "$c" || [[ ${line%%|*} != missing ]] || line="not installed|"
    status_line "$c" "${line%%|*}" "${line#*|}"
  done
  echo
  info "LAN $(lan_ip)${C_OFF}   Tailscale $(ts_ip || true)"
  [[ -f $PI5_USER_HOME/PI-SERVER-PASSWORDS.txt ]] && info "Logins: $PI5_USER_HOME/PI-SERVER-PASSWORDS.txt"
}

case $MODE in
  list) for c in "${COMPONENTS[@]}"; do printf '  %-12s %-22s %s\n' "$c" "${C_TITLE[$c]}" "${C_DESC[$c]}"; done; exit 0 ;;
  status) show_status; exit 0 ;;
  passwords) cat "$PI5_USER_HOME/PI-SERVER-PASSWORDS.txt" 2>/dev/null || echo "No logins file yet. Run the installer first."; exit 0 ;;
esac

exec 9>/run/pi5system.lock
flock -n 9 || die "Another pi5system install/uninstall is running."

banner "$VERSION"

# ---------------- pre-run checks ----------------
say "Checking this machine"
MODEL=$(pi_model)
if [[ $MODEL == *"Raspberry Pi 5"* ]]; then ok "$MODEL"
else warn "This is not a Raspberry Pi 5 ($MODEL). Pi 5 parts (overclock, power sensor, AI Hat) will be skipped."; fi
# shellcheck source=/dev/null
. /etc/os-release
case $ID in ubuntu|debian|raspbian) ok "$PRETTY_NAME, $(uname -m)" ;; *) warn "Untested OS: $PRETTY_NAME" ;; esac
[[ $(uname -m) == aarch64 ]] || warn "Expected a 64-bit system (aarch64)"
ok "Setting things up for user $PI5_USER (home $PI5_USER_HOME)"
FREE_GB=$(df -BG --output=avail / | tail -1 | tr -dc 0-9)
(( FREE_GB >= 15 )) && ok "${FREE_GB} GB free on the system disk" || warn "Only ${FREE_GB} GB free; the AI models alone need ~6 GB"
curl -fs -m 10 -o /dev/null https://download.docker.com && ok "Internet works" || die "No internet connection (needed to download apps)."
hailo10h_present && ok "AI HAT+ 2 (Hailo-10H) detected" || info "No AI Hat detected"
have gnome-shell && ok "GNOME desktop found" || info "No GNOME desktop (remote desktop and widget parts limited)"

# ---------------- what to install ----------------
fits() {  # can this component work on this machine?
  case $1 in
    hailo) hailo10h_present ;;
    overclock) [[ $MODEL == *"Raspberry Pi 5"* ]] ;;
    traderadar) [[ -n $PI5_TRADE_RADAR_DIR || -f $PI5_USER_HOME/trade-radar/trade_radar.py ]] ;;
    *) return 0 ;;
  esac
}

declare -A SEL
case $MODE in
  all) for c in "${COMPONENTS[@]}"; do fits "$c" && [[ $c != overclock ]] && SEL[$c]=1; done ;;
  pick) for c in "${WANT[@]}"; do SEL[$c]=1; done ;;
  menu)
    for c in "${COMPONENTS[@]}"; do
      if is_installed "$c"; then SEL[$c]=1
      elif [[ ${C_DEFAULT[$c]} == on ]] && fits "$c"; then SEL[$c]=1; fi
    done
    if [[ $ASSUME_YES == 0 && -t 0 ]]; then
      while :; do
        say "Choose what to install"
        i=1
        for c in "${COMPONENTS[@]}"; do
          mark="[ ]"; [[ -n ${SEL[$c]:-} ]] && mark="[${C_GREEN}x${C_OFF}]"
          note=""; fits "$c" || note=" ${C_DIM}(not available on this Pi)${C_OFF}"
          is_installed "$c" && note=" ${C_DIM}(installed)${C_OFF}"
          printf '    %2d %s %-22s %s%s\n' "$i" "$mark" "${C_TITLE[$c]}" "${C_DIM}${C_DESC[$c]}${C_OFF}" "$note"
          i=$((i + 1))
        done
        echo
        read -r -p "    Numbers to switch on/off (e.g. 3 12), Enter to start, q to quit: " ans
        [[ $ans == q ]] && exit 0
        [[ -z $ans ]] && break
        for n in $ans; do
          [[ $n =~ ^[0-9]+$ ]] && (( n >= 1 && n <= ${#COMPONENTS[@]} )) || continue
          c=${COMPONENTS[$((n - 1))]}
          if [[ -n ${SEL[$c]:-} ]]; then unset "SEL[$c]"; else SEL[$c]=1; fi
        done
      done
    fi ;;
esac

# add what the chosen parts need
changed=1
while ((changed)); do
  changed=0
  for c in "${!SEL[@]}"; do
    for d in ${C_DEPS[$c]}; do
      [[ -n ${SEL[$d]:-} ]] || { SEL[$d]=1; changed=1; }
    done
  done
done
SEL[base]=1
ORDER=(); for c in "${COMPONENTS[@]}"; do [[ -n ${SEL[$c]:-} ]] && ORDER+=("$c"); done
INSTALLING="${ORDER[*]}"; export INSTALLING

say "Plan"
for c in "${ORDER[@]}"; do
  st="install"; is_installed "$c" && st="update"
  status_line "$c" "$st" "${C_TITLE[$c]}"
done
if ((DRY_RUN)); then info "Dry run: nothing was changed."; exit 0; fi
ask "Start?" y || exit 0

# ---------------- install ----------------
declare -A RESULT
for c in "${ORDER[@]}"; do
  for d in ${C_DEPS[$c]}; do
    if [[ ${RESULT[$d]:-} == failed || ${RESULT[$d]:-} == skipped ]]; then RESULT[$c]=skipped; fi
  done
  if [[ ${RESULT[$c]:-} == skipped ]]; then warn "Skipping ${C_TITLE[$c]} (something it needs failed)"; continue; fi
  say "${C_TITLE[$c]}"
  if "${c}_install"; then
    mark_installed "$c"; RESULT[$c]=ok
  else
    RESULT[$c]=failed; warn "${C_TITLE[$c]} did not finish. Details: $LOG_FILE"
  fi
done

save_settings
is_installed dashboard && dashboard_apps
write_login_sheet

# ---------------- summary ----------------
say "Done"
fail=0
for c in "${ORDER[@]}"; do
  case ${RESULT[$c]:-} in
    ok) status_line "$c" installed "${C_TITLE[$c]}" ;;
    failed) status_line "$c" failed "${C_TITLE[$c]}  (re-run: sudo pi5system install $c)"; fail=1 ;;
    skipped) status_line "$c" skipped "${C_TITLE[$c]}"; fail=1 ;;
  esac
done
echo
ok "All logins and addresses: $PI5_USER_HOME/PI-SERVER-PASSWORDS.txt"
is_installed dashboard && ok "Start here: http://$PI5_HOSTNAME  (or http://$(lan_ip))"
info "Log of this run: $LOG_FILE"
((NEED_REBOOT)) && warn "Restart the Pi to finish (sudo reboot)."
exit $fail
