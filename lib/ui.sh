# shellcheck shell=bash
# Terminal look shared by install.sh and uninstall.sh (same style as the Pi's OLED/setup scripts).

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  C_CYAN=$'\033[1;36m'; C_GREEN=$'\033[32m'; C_AMBER=$'\033[33m'; C_RED=$'\033[31m'
  C_DIM=$'\033[2m'; C_BOLD=$'\033[1m'; C_OFF=$'\033[0m'
else
  C_CYAN=""; C_GREEN=""; C_AMBER=""; C_RED=""; C_DIM=""; C_BOLD=""; C_OFF=""
fi

say()  { printf '\n%s==> %s%s\n' "$C_CYAN" "$*" "$C_OFF"; log "==> $*"; }
ok()   { printf '    %sOK%s  %s\n' "$C_GREEN" "$C_OFF" "$*"; log "OK  $*"; }
warn() { printf '    %s!!%s  %s\n' "$C_AMBER" "$C_OFF" "$*"; log "!!  $*"; }
info() { printf '    %s..%s  %s\n' "$C_DIM" "$C_OFF" "$*"; log "..  $*"; }
die()  { printf '\n%sERROR:%s %s\n' "$C_RED" "$C_OFF" "$*" >&2; log "ERROR $*"; exit 1; }

# ask "question" [default y|n]  -> returns 0 for yes. --yes answers every question with its default.
ask() {
  local q=$1 def=${2:-n} a hint="[y/N]"
  [[ $def == y ]] && hint="[Y/n]"
  if [[ ${ASSUME_YES:-0} == 1 || ! -t 0 ]]; then
    [[ $def == y ]]; return
  fi
  read -r -p "    $q $hint " a
  [[ -z $a ]] && a=$def
  [[ $a =~ ^[Yy] ]]
}

# ask_value "question" default  -> prints the answer
ask_value() {
  local q=$1 def=$2 a
  if [[ ${ASSUME_YES:-0} == 1 || ! -t 0 ]]; then printf '%s' "$def"; return; fi
  read -r -p "    $q [$def] " a
  printf '%s' "${a:-$def}"
}

# confirm_word "question" WORD  -> the user has to type WORD exactly (for anything that wipes data)
confirm_word() {
  local q=$1 word=$2 a
  [[ -t 0 ]] || return 1
  read -r -p "    $q Type $word to confirm: " a
  [[ $a == "$word" ]]
}

banner() {
  local title="pi5system $1" sub="Raspberry Pi 5 home server: AI, NAS, Plex, remote desktop"
  local w=$(( ${#sub} + 4 ))
  printf '\n%s+%s+%s\n' "$C_CYAN" "$(printf '%*s' "$w" '' | tr ' ' '-')" "$C_OFF"
  printf '%s|%s  %s%-*s%s  %s|%s\n' "$C_CYAN" "$C_OFF" "$C_BOLD" "${#sub}" "$title" "$C_OFF" "$C_CYAN" "$C_OFF"
  printf '%s|%s  %s%s%s  %s|%s\n' "$C_CYAN" "$C_OFF" "$C_DIM" "$sub" "$C_OFF" "$C_CYAN" "$C_OFF"
  printf '%s+%s+%s\n' "$C_CYAN" "$(printf '%*s' "$w" '' | tr ' ' '-')" "$C_OFF"
}

# Line in the summary table: status_line name state detail
status_line() {
  local color=$C_DIM
  case $2 in installed|running|on) color=$C_GREEN ;; partial|stopped|"needs reboot") color=$C_AMBER ;; failed|missing) color=$C_RED ;; esac
  printf '    %-14s %s%-13s%s %s\n' "$1" "$color" "$2" "$C_OFF" "${3:-}"
}

# Run a command quietly; show its output only if it fails.
run() {
  local out rc
  log "\$ $*"
  out=$("$@" 2>&1); rc=$?
  printf '%s\n' "$out" >>"$LOG_FILE"
  if (( rc != 0 )); then
    printf '%s\n' "$out" | tail -15 | sed 's/^/        /' >&2
  fi
  return $rc
}

log() { [[ -n ${LOG_FILE:-} ]] && printf '%s %s\n' "$(date '+%F %T')" "$*" >>"$LOG_FILE"; return 0; }
