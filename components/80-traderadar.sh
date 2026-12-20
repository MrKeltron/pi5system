# shellcheck shell=bash
comp_register traderadar "Trade Radar" "Runs an existing Trade Radar folder (trade_radar.py) as a container" off "docker"

traderadar_install() {
  if [[ -z $PI5_TRADE_RADAR_DIR ]]; then
    local guess=$PI5_USER_HOME/trade-radar
    PI5_TRADE_RADAR_DIR=$(ask_value "Folder that holds trade_radar.py:" "$guess")
  fi
  [[ -f $PI5_TRADE_RADAR_DIR/trade_radar.py ]] || { warn "No trade_radar.py in '$PI5_TRADE_RADAR_DIR'; skipped"; PI5_TRADE_RADAR_DIR=""; return 1; }
  save_settings
  # Only one copy may run: stop an old system service version if it exists.
  if systemctl list-unit-files trade-radar.service >/dev/null 2>&1 && systemctl is-enabled --quiet trade-radar.service 2>/dev/null; then
    unit_off trade-radar.service
    info "Stopped the old trade-radar system service (kept on disk as a fallback)"
  fi
  local f=$PI5_DIR/stacks/trade-radar.yml
  render "$REPO_DIR/files/stacks/trade-radar.yml" "$f" 600 "$PI5_UID:$PI5_GID"
  pull_images "$f" || return 1
  stack_deploy trade-radar "$f" || return 1
  sleep 8
  [[ $(container_state trade-radar) == running ]] || { warn "Trade Radar stopped: docker logs trade-radar"; return 1; }
  ok "Trade Radar running from $PI5_TRADE_RADAR_DIR (logs: docker logs -f trade-radar)"
}

traderadar_uninstall() {
  stack_remove trade-radar "$PI5_DIR/stacks/trade-radar.yml"
  ok "Trade Radar container removed (your folder $PI5_TRADE_RADAR_DIR is untouched)"
}

traderadar_status() {
  local s; s=$(container_state trade-radar)
  [[ $s == running ]] && echo "running|$PI5_TRADE_RADAR_DIR" || echo "$s|"
}
