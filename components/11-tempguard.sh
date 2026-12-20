# shellcheck shell=bash
comp_register tempguard "Temperature guard" "Slows the CPU a step at a time before it gets too hot, speeds it back up when cool" on "base"

tempguard_install() {
  install_file "$REPO_DIR/files/host/pi-temp-guard" /usr/local/bin/pi-temp-guard 755
  render "$REPO_DIR/files/host/pi-temp-guard.default" /etc/default/pi-temp-guard
  install_file "$REPO_DIR/files/host/pi-temp-guard.service" /etc/systemd/system/pi-temp-guard.service
  rm -f /etc/default/pi-temp-guard-max   # old single-value settings file
  unit_on pi-temp-guard.service && systemctl restart pi-temp-guard.service
  sleep 1
  unit_active pi-temp-guard || { warn "pi-temp-guard did not start: journalctl -u pi-temp-guard"; return 1; }
  ok "Guard running: slows down at ${PI5_TEMP_HOT}°C, speeds up below ${PI5_TEMP_COOL}°C${PI5_CPU_MAX:+, max $((PI5_CPU_MAX / 1000)) MHz}"
}

tempguard_uninstall() {
  unit_off pi-temp-guard.service
  rm -f /etc/systemd/system/pi-temp-guard.service /usr/local/bin/pi-temp-guard /etc/default/pi-temp-guard
  systemctl daemon-reload
  local c max
  for c in /sys/devices/system/cpu/cpu[0-9]*/cpufreq; do
    max=$(cat "$c/cpuinfo_max_freq"); echo "$max" >"$c/scaling_max_freq" 2>/dev/null
  done
  ok "Guard removed; CPU speed limit back to the chip maximum"
}

tempguard_status() {
  local t; t=$(($(cat /sys/class/thermal/thermal_zone0/temp) / 1000))
  if unit_active pi-temp-guard; then
    echo "running|${t}°C now, limit $(($(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq) / 1000)) MHz"
  elif [[ -f /etc/systemd/system/pi-temp-guard.service ]]; then echo "stopped|"; else echo "missing|${t}°C now"; fi
}
