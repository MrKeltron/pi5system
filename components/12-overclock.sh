# shellcheck shell=bash
comp_register overclock "Overclock" "Raises the CPU (and optionally GPU) speed limit in config.txt; the temperature guard keeps it safe" off "tempguard"

OC_BEGIN="# >>> pi5system overclock (managed by pi5system; remove with uninstall.sh overclock)"
OC_END="# <<< pi5system overclock"
OC_OFF="#pi5system-off# "

overclock_choose() {
  [[ -n $PI5_ARM_FREQ ]] && return 0
  say "Choose a CPU speed"
  info "Stock is 2400 MHz. Every Pi and cooler is different: start low, run tools/stress-check.sh,"
  info "and only go higher if it stays under ~73°C. 3000+ MHz froze or crashed in testing."
  echo "      1) 2400 MHz  stock (no overclock)"
  echo "      2) 2600 MHz  small boost, stable with a good cooler (recommended)"
  echo "      3) 2800 MHz  needs very good cooling"
  echo "      4) custom"
  local c; c=$(ask_value "Pick 1-4:" 2)
  case $c in
    1) PI5_ARM_FREQ=2400 ;; 3) PI5_ARM_FREQ=2800 ;;
    4) PI5_ARM_FREQ=$(ask_value "CPU MHz (1500-3000):" 2600) ;;
    *) PI5_ARM_FREQ=2600 ;;
  esac
  if [[ -z $PI5_GPU_FREQ ]] && ask "Also raise the GPU from 960 to 1000 MHz?" n; then PI5_GPU_FREQ=1000; fi
}

overclock_install() {
  local cfg; cfg=$(boot_config) || true
  [[ -n $cfg ]] || { warn "config.txt not found; skipped"; return 1; }
  [[ $(pi_model) == *"Raspberry Pi 5"* ]] || { warn "Overclock settings here are for the Pi 5 only; skipped"; return 1; }
  overclock_choose
  [[ $PI5_ARM_FREQ =~ ^[0-9]+$ ]] && (( PI5_ARM_FREQ >= 1500 && PI5_ARM_FREQ <= 3000 )) || { warn "CPU speed must be 1500-3000 MHz"; return 1; }
  [[ -z $PI5_GPU_FREQ || $PI5_GPU_FREQ =~ ^[0-9]+$ ]] || { warn "GPU speed must be a number"; return 1; }
  backup_once "$cfg"
  cp -a "$cfg" "$cfg.before-pi5system-$(date +%Y%m%d-%H%M%S)"
  overclock_strip "$cfg"
  # Turn off speed lines set elsewhere (they are restored on uninstall) so ours is the only one.
  sed -i -E "s/^([[:space:]]*(arm_freq|gpu_freq|over_voltage|over_voltage_delta)=)/${OC_OFF}\1/" "$cfg"
  {
    echo "$OC_BEGIN"
    echo "[pi5]"
    echo "arm_freq=$PI5_ARM_FREQ"
    [[ -n $PI5_GPU_FREQ ]] && echo "gpu_freq=$PI5_GPU_FREQ"
    echo "[all]"
    echo "$OC_END"
  } >>"$cfg"
  # Let the temperature guard use the new ceiling.
  PI5_CPU_MAX=$((PI5_ARM_FREQ * 1000)); save_settings
  is_installed tempguard && { render "$REPO_DIR/files/host/pi-temp-guard.default" /etc/default/pi-temp-guard; systemctl restart pi-temp-guard; }
  NEED_REBOOT=1
  ok "CPU limit ${PI5_ARM_FREQ} MHz${PI5_GPU_FREQ:+, GPU ${PI5_GPU_FREQ} MHz} (takes effect after a restart)"
}

overclock_strip() { sed -i "/^${OC_BEGIN//\//\\/}\$/,/^${OC_END//\//\\/}\$/d" "$1"; }

overclock_uninstall() {
  local cfg; cfg=$(boot_config) || true
  [[ -n $cfg ]] || return 0
  cp -a "$cfg" "$cfg.before-pi5system-uninstall-$(date +%Y%m%d-%H%M%S)"
  overclock_strip "$cfg"
  sed -i "s/^${OC_OFF}//" "$cfg"
  PI5_ARM_FREQ=""; PI5_GPU_FREQ=""; PI5_CPU_MAX=""; save_settings
  is_installed tempguard && { render "$REPO_DIR/files/host/pi-temp-guard.default" /etc/default/pi-temp-guard; systemctl restart pi-temp-guard; }
  NEED_REBOOT=1
  ok "Overclock removed from $(basename "$cfg") (your earlier speed lines are back; restart to apply)"
}

overclock_status() {
  local cfg; cfg=$(boot_config) || true
  local now=$(( $(cat /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq) / 1000 ))
  if [[ -n $cfg ]] && grep -qF "$OC_BEGIN" "$cfg"; then
    local want; want=$(sed -n "/^${OC_BEGIN//\//\\/}\$/,/^${OC_END//\//\\/}\$/p" "$cfg" | sed -n 's/^arm_freq=//p')
    if [[ $want == "$now" ]]; then echo "on|CPU ${now} MHz"; else echo "needs reboot|set ${want} MHz, running ${now} MHz"; fi
  else
    echo "missing|CPU ${now} MHz"
  fi
}
