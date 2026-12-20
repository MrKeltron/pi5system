# shellcheck shell=bash
comp_register tuning "System tuning" "Faster memory/swap behaviour, compressed RAM swap (zram), snappier CPU ramp-up" on "base"

tuning_install() {
  backup_once /etc/sysctl.d/90-pi5system.conf
  install_file "$REPO_DIR/files/host/90-pi5system.conf" /etc/sysctl.d/90-pi5system.conf
  run sysctl -p /etc/sysctl.d/90-pi5system.conf || warn "Some kernel settings could not be applied"
  install_file "$REPO_DIR/files/host/pi-cpufreq.conf" /etc/tmpfiles.d/pi-cpufreq.conf
  systemd-tmpfiles --create /etc/tmpfiles.d/pi-cpufreq.conf 2>/dev/null || true
  ok "Kernel memory/network settings and CPU ramp-up applied"

  if apt_install systemd-zram-generator; then
    backup_once /etc/systemd/zram-generator.conf
    install_file "$REPO_DIR/files/host/zram-generator.conf" /etc/systemd/zram-generator.conf
    systemctl daemon-reload
    systemctl restart systemd-zram-setup@zram0.service 2>/dev/null || systemctl start systemd-zram-setup@zram0.service 2>/dev/null
    if swapon --show=NAME --noheadings | grep -q zram0; then
      ok "Compressed RAM swap on: $(swapon --show=SIZE --noheadings /dev/zram0 | tr -d ' ') (a memory spike can't freeze the Pi)"
    else
      warn "zram swap will start after the next restart"; NEED_REBOOT=1
    fi
  else
    warn "systemd-zram-generator is not available on this system; skipped compressed swap"
  fi
}

tuning_uninstall() {
  restore_backup /etc/sysctl.d/90-pi5system.conf
  rm -f /etc/tmpfiles.d/pi-cpufreq.conf
  restore_backup /etc/systemd/zram-generator.conf
  systemctl daemon-reload
  swapoff /dev/zram0 2>/dev/null
  systemctl stop systemd-zram-setup@zram0.service 2>/dev/null
  sysctl --system >/dev/null 2>&1
  ok "Tuning removed (kernel defaults are back after a restart)"
}

tuning_status() {
  local z=""
  swapon --show=NAME --noheadings 2>/dev/null | grep -q zram0 && z="zram $(swapon --show=SIZE --noheadings /dev/zram0 | tr -d ' ')"
  if [[ -f /etc/sysctl.d/90-pi5system.conf ]]; then echo "installed|swappiness $(cat /proc/sys/vm/swappiness) ${z}"; else echo "missing|"; fi
}
