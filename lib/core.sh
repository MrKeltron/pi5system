# shellcheck shell=bash
# Shared plumbing: settings, install state, secrets, templates, backups, Portainer API.

ETC_DIR=/etc/pi5system
STATE_FILE=$ETC_DIR/installed
SETTINGS_FILE=$ETC_DIR/settings.env
BACKUP_DIR=$ETC_DIR/backups
LOG_DIR=/var/log/pi5system
NEED_REBOOT=0

COMPONENTS=()                 # in install order
declare -A C_TITLE C_DESC C_DEFAULT C_DEPS

# comp_register NAME "Title" "What it does" on|off "deps"
comp_register() {
  COMPONENTS+=("$1"); C_TITLE[$1]=$2; C_DESC[$1]=$3; C_DEFAULT[$1]=$4; C_DEPS[$1]=${5:-}
}

load_components() {
  local f
  for f in "$REPO_DIR"/components/[0-9][0-9]-*.sh; do
    # shellcheck source=/dev/null
    source "$f"
  done
}

# ---------------- install state ----------------
is_installed() { [[ -f $STATE_FILE ]] && grep -qx "$1" "$STATE_FILE"; }
mark_installed() { mkdir -p "$ETC_DIR"; is_installed "$1" || echo "$1" >>"$STATE_FILE"; }
mark_removed() { [[ -f $STATE_FILE ]] && sed -i "/^$1\$/d" "$STATE_FILE"; return 0; }

# ---------------- settings ----------------
# Everything the templates need. Saved to /etc/pi5system/settings.env so re-runs and the
# uninstaller use the same answers.
load_settings() {
  # shellcheck source=/dev/null
  [[ -f $SETTINGS_FILE ]] && source "$SETTINGS_FILE"
  PI5_USER=${PI5_USER:-${SUDO_USER:-$(logname 2>/dev/null || echo pi)}}
  id "$PI5_USER" >/dev/null 2>&1 || die "User '$PI5_USER' does not exist. Run with: sudo PI5_USER=yourname ./install.sh"
  PI5_UID=$(id -u "$PI5_USER"); PI5_GID=$(id -g "$PI5_USER")
  PI5_USER_HOME=$(getent passwd "$PI5_USER" | cut -d: -f6)
  PI5_DIR=${PI5_DIR:-$PI5_USER_HOME/pi-server}
  PI5_NAS=${PI5_NAS:-$PI5_USER_HOME/NAS}
  PI5_HOSTNAME=${PI5_HOSTNAME:-$(hostname)}
  PI5_TZ=${PI5_TZ:-$(timedatectl show -p Timezone --value 2>/dev/null || cat /etc/timezone 2>/dev/null || echo UTC)}
  PI5_CPU_MAX=${PI5_CPU_MAX:-}            # temp guard ceiling in kHz (empty = chip maximum)
  PI5_TEMP_HOT=${PI5_TEMP_HOT:-73}        # temp guard slows the CPU at this many °C
  PI5_TEMP_COOL=${PI5_TEMP_COOL:-66}      # ...and speeds it back up below this
  PI5_ARM_FREQ=${PI5_ARM_FREQ:-}          # overclock in MHz (empty = stock)
  PI5_GPU_FREQ=${PI5_GPU_FREQ:-}
  PI5_AI_MODEL=${PI5_AI_MODEL:-qwen3.5:2b}
  PI5_HAILO_MODEL=${PI5_HAILO_MODEL:-qwen2.5-instruct:1.5b}
  PI5_TRADE_RADAR_DIR=${PI5_TRADE_RADAR_DIR:-}
  export PI5_USER PI5_UID PI5_GID PI5_USER_HOME PI5_DIR PI5_NAS PI5_HOSTNAME PI5_TZ \
         PI5_CPU_MAX PI5_TEMP_HOT PI5_TEMP_COOL PI5_ARM_FREQ PI5_GPU_FREQ PI5_AI_MODEL \
         PI5_HAILO_MODEL PI5_TRADE_RADAR_DIR
}

save_settings() {
  mkdir -p "$ETC_DIR"
  local v
  {
    echo "# pi5system settings (written by install.sh; edit and re-run install.sh to apply)"
    for v in PI5_USER PI5_DIR PI5_NAS PI5_HOSTNAME PI5_TZ PI5_CPU_MAX PI5_TEMP_HOT PI5_TEMP_COOL \
             PI5_ARM_FREQ PI5_GPU_FREQ PI5_AI_MODEL PI5_HAILO_MODEL PI5_TRADE_RADAR_DIR; do
      printf '%s=%q\n' "$v" "${!v}"
    done
  } >"$SETTINGS_FILE"
  chmod 644 "$SETTINGS_FILE"
}

# ---------------- secrets ----------------
SECRET_NAMES=(PORTAINER_PASS WEBUI_PASS SMB_PASS FILEBROWSER_PASS GUAC_PASS RDP_PASS DASH_PASS)

# Easy to read and type: no 0/O, 1/l/I look-alikes, in dash-separated groups of 5 (e.g. 4 groups).
gen_pass() {
  local raw; raw=$(LC_ALL=C tr -dc 'abcdefghijkmnpqrstuvwxyzACDEFGHJKLMNPQRTUVWXY23456789' </dev/urandom | head -c 20)
  printf '%s-%s-%s-%s' "${raw:0:5}" "${raw:5:5}" "${raw:10:5}" "${raw:15:5}"
}

# Creates any missing password (existing ones are kept, so re-running never changes your logins).
ensure_secrets() {
  local f=$PI5_DIR/secrets/passwords.env n
  as_user mkdir -p "$PI5_DIR/secrets"
  chmod 700 "$PI5_DIR/secrets"
  [[ -f $f ]] || { install -m 600 -o "$PI5_UID" -g "$PI5_GID" /dev/null "$f"; echo "# pi5system passwords. Keep this file private." >"$f"; }
  for n in "${SECRET_NAMES[@]}"; do
    grep -q "^$n=" "$f" || echo "$n=$(gen_pass)" >>"$f"
  done
  chown "$PI5_UID:$PI5_GID" "$f"; chmod 600 "$f"
  load_secrets
}

load_secrets() {
  local f=$PI5_DIR/secrets/passwords.env
  [[ -f $f ]] || return 0
  set -a
  # shellcheck source=/dev/null
  source "$f"
  set +a
}

# ---------------- files ----------------
as_user() { sudo -u "$PI5_USER" -H "$@"; }

# backup_once /etc/some/file  -> keeps the original the first time we touch it (uninstall restores it)
backup_once() {
  local f=$1 b
  b=$BACKUP_DIR/$(echo "$f" | sed 's#^/##; s#/#__#g')
  mkdir -p "$BACKUP_DIR"
  if [[ ! -e $b && ! -e $b.absent ]]; then
    if [[ -e $f ]]; then cp -a "$f" "$b"; else touch "$b.absent"; fi
  fi
}

# restore_backup /etc/some/file  -> puts the original back (or deletes the file if there was none)
restore_backup() {
  local f=$1 b
  b=$BACKUP_DIR/$(echo "$f" | sed 's#^/##; s#/#__#g')
  if [[ -e $b ]]; then cp -a "$b" "$f" && rm -f "$b"
  elif [[ -e $b.absent ]]; then rm -f "$f" "$b.absent"
  fi
}

# render TEMPLATE DEST [mode] [owner]  -> fills in ${PI5_*} and ${*_PASS} placeholders
render() {
  local src=$1 dst=$2 mode=${3:-644} owner=${4:-root:root} vars
  vars=$(grep -oE '\$\{(PI5_[A-Z0-9_]+|[A-Z]+_PASS)\}' "$src" | sort -u | tr '\n' ' ')
  install -d "$(dirname "$dst")"
  envsubst "$vars" <"$src" >"$dst.tmp" && install -m "$mode" -o "${owner%%:*}" -g "${owner##*:}" "$dst.tmp" "$dst"
  rm -f "$dst.tmp"
}

# install_file SRC DEST [mode]  -> copy a file from files/ unchanged
install_file() { install -D -m "${3:-644}" "$1" "$2"; }

# ---------------- systemd / docker helpers ----------------
unit_on()  { systemctl daemon-reload; systemctl enable --now "$@" >/dev/null 2>&1; }
unit_off() { systemctl disable --now "$@" >/dev/null 2>&1; return 0; }
unit_active() { systemctl is-active --quiet "$1"; }
have() { command -v "$1" >/dev/null 2>&1; }
docker_ok() { have docker && docker info >/dev/null 2>&1; }
container_state() { docker inspect -f '{{.State.Status}}' "$1" 2>/dev/null || echo missing; }

# wait_http URL [seconds]
wait_http() {
  local i
  for ((i = 0; i < ${2:-120}; i += 3)); do curl -fs -o /dev/null "$1" && return 0; sleep 3; done
  return 1
}

apt_install() {
  local missing=() p
  for p in "$@"; do dpkg -s "$p" >/dev/null 2>&1 || missing+=("$p"); done
  ((${#missing[@]})) || return 0
  info "apt install ${missing[*]}"
  [[ ${APT_UPDATED:-0} == 1 ]] || { run apt-get update && APT_UPDATED=1; }
  run env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${missing[@]}"
}

# ---------------- Portainer API (stacks stay editable in the Portainer UI) ----------------
PORTAINER_URL=http://127.0.0.1:9000

portainer_token() {
  curl -fs -X POST "$PORTAINER_URL/api/auth" -H 'Content-Type: application/json' \
    -d "$(jq -n --arg p "$PORTAINER_PASS" '{username:"admin",password:$p}')" | jq -r .jwt
}

portainer_endpoint() {
  local tok=$1 ep
  ep=$(curl -fs -H "Authorization: Bearer $tok" "$PORTAINER_URL/api/endpoints" | jq -r '.[0].Id // empty')
  if [[ -z $ep ]]; then
    curl -fs -X POST -H "Authorization: Bearer $tok" "$PORTAINER_URL/api/endpoints" \
      -F Name=local -F EndpointCreationType=1 >/dev/null
    ep=$(curl -fs -H "Authorization: Bearer $tok" "$PORTAINER_URL/api/endpoints" | jq -r '.[0].Id // empty')
  fi
  echo "$ep"
}

# stack_deploy NAME COMPOSE_FILE  -> create or update the stack through Portainer
# (falls back to plain docker compose if Portainer is not installed)
stack_deploy() {
  local name=$1 file=$2 tok ep id body res
  if ! is_installed portainer && [[ $(container_state portainer) != running ]]; then
    run docker compose -p "$name" -f "$file" up -d --remove-orphans; return
  fi
  tok=$(portainer_token) || { warn "Could not log in to Portainer"; return 1; }
  ep=$(portainer_endpoint "$tok")
  id=$(curl -fs -H "Authorization: Bearer $tok" "$PORTAINER_URL/api/stacks" | jq -r --arg n "$name" '.[] | select(.Name==$n) | .Id')
  if [[ -n $id ]]; then
    body=$(jq -n --rawfile f "$file" '{stackFileContent:$f, env:[], prune:true, pullImage:false}')
    res=$(curl -s -m 1800 -X PUT -H "Authorization: Bearer $tok" -H 'Content-Type: application/json' \
      "$PORTAINER_URL/api/stacks/$id?endpointId=$ep" -d "$body")
  else
    body=$(jq -n --arg n "$name" --rawfile f "$file" '{name:$n, stackFileContent:$f, env:[]}')
    res=$(curl -s -m 1800 -X POST -H "Authorization: Bearer $tok" -H 'Content-Type: application/json' \
      "$PORTAINER_URL/api/stacks/create/standalone/string?endpointId=$ep" -d "$body")
  fi
  log "portainer $name: $res"
  if [[ $(jq -r '.Id // empty' <<<"$res" 2>/dev/null) == "" ]]; then
    warn "Portainer said: $(jq -r '.message // .details // .' <<<"$res" 2>/dev/null | head -c 300)"
    return 1
  fi
}

# stack_remove NAME COMPOSE_FILE
stack_remove() {
  local name=$1 file=$2 tok ep id
  if [[ $(container_state portainer) == running && -n ${PORTAINER_PASS:-} ]] && tok=$(portainer_token) && [[ $tok != null ]]; then
    ep=$(portainer_endpoint "$tok")
    id=$(curl -fs -H "Authorization: Bearer $tok" "$PORTAINER_URL/api/stacks" | jq -r --arg n "$name" '.[] | select(.Name==$n) | .Id')
    if [[ -n $id ]]; then
      curl -fs -X DELETE -H "Authorization: Bearer $tok" "$PORTAINER_URL/api/stacks/$id?endpointId=$ep" >/dev/null && return 0
    fi
  fi
  [[ -f $file ]] && run docker compose -p "$name" -f "$file" down --remove-orphans
  return 0
}

# pull images first with plain docker so slow downloads show progress and don't time out Portainer
pull_images() {
  local img
  for img in $(grep -E '^\s*image:' "$1" | awk '{print $2}' | tr -d '"'); do
    [[ $img == local/* ]] && continue
    docker image inspect "$img" >/dev/null 2>&1 && continue
    info "downloading $img"
    run docker pull "$img" || return 1
  done
}

# ---------------- hardware ----------------
pi_model() { tr -d '\0' </proc/device-tree/model 2>/dev/null; }
boot_config() { local c; for c in /boot/firmware/config.txt /boot/config.txt; do [[ -f $c ]] && { echo "$c"; return; }; done; }
lan_ip() { ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}'; }
ts_ip() { have tailscale && tailscale ip -4 2>/dev/null | head -1; }
hailo10h_present() { lspci -n 2>/dev/null | grep -qi '1e60:45c4'; }

# ---------------- login sheet ----------------
# ~/PI-SERVER-PASSWORDS.txt: every address and login in one readable file (only you can read it).
write_login_sheet() {
  local f=$PI5_USER_HOME/PI-SERVER-PASSWORDS.txt lan ts
  lan=$(lan_ip); ts=$(ts_ip)
  load_secrets
  {
    echo "PI SERVER LOGINS  (pi5system, updated $(date '+%F %H:%M'))"
    echo "Keep this file private. Change a password: edit $PI5_DIR/secrets/passwords.env, then run: sudo pi5system install"
    echo
    echo "ADDRESSES"
    echo "  At home:        http://$PI5_HOSTNAME   or   http://${lan:-<lan ip>}"
    [[ -n $ts ]] && echo "  Anywhere:       http://$ts   (Tailscale on, on your phone/PC)"
    echo
    is_installed dashboard && printf '  %-16s http://%s            password: %s\n' "Pi Home" "$PI5_HOSTNAME" "$DASH_PASS"
    is_installed portainer && printf '  %-16s http://%s:9000       user: admin   password: %s\n' "Containers" "$PI5_HOSTNAME" "$PORTAINER_PASS"
    is_installed ai && printf '  %-16s http://%s:3000       email: %s@%s.local   password: %s\n' "Pi AI" "$PI5_HOSTNAME" "$PI5_USER" "$PI5_HOSTNAME" "$WEBUI_PASS"
    is_installed ai && [[ -s $PI5_DIR/secrets/webui_api_key ]] && printf '  %-16s %s   (base URL http://%s:3000/api)\n' "Pi AI API key" "$(cat "$PI5_DIR/secrets/webui_api_key")" "$PI5_HOSTNAME"
    is_installed nas && printf '  %-16s http://%s:8082       user: %s   password: %s\n' "Files" "$PI5_HOSTNAME" "$PI5_USER" "$FILEBROWSER_PASS"
    is_installed nas && printf '  %-16s \\\\%s\\NAS  or  smb://%s/NAS   user: %s   password: %s\n' "NAS share" "${lan:-$PI5_HOSTNAME}" "$PI5_HOSTNAME" "$PI5_USER" "$SMB_PASS"
    is_installed plex && printf '  %-16s http://%s:32400/web  (sign in with your own Plex account)\n' "Plex" "$PI5_HOSTNAME"
    is_installed remote && printf '  %-16s http://%s:8085/guacamole/   user: %s   password: %s\n' "Remote Desktop" "$PI5_HOSTNAME" "$PI5_USER" "$GUAC_PASS"
    is_installed remote && printf '  %-16s %s:3389 (login screen) / %s:3390 (live screen)   user: %s   password: %s\n' "RDP apps" "$PI5_HOSTNAME" "$PI5_HOSTNAME" "$PI5_USER" "$RDP_PASS"
    echo
    echo "Status of everything:  pi5system status"
  } >"$f.new"
  install -m 600 -o "$PI5_UID" -g "$PI5_GID" "$f.new" "$f"; rm -f "$f.new"
}
