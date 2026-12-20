# shellcheck shell=bash
comp_register widget "Clock & power widget" "Desktop clock with live watts and temperature, plus a top-bar power menu (GNOME)" on "base"

WIDGET_UUID=pi-clock-power@pi5system

widget_install() {
  install_file "$REPO_DIR/files/host/pi-power-monitor" /usr/local/bin/pi-power-monitor 755
  install_file "$REPO_DIR/files/host/pi-power-monitor.service" /etc/systemd/system/pi-power-monitor.service
  unit_on pi-power-monitor.service && systemctl restart pi-power-monitor.service
  sleep 3
  if [[ -s /run/pi-power/power.json ]]; then ok "Power sensor: $(jq -r .watts /run/pi-power/power.json) W right now"
  else warn "Power sensor not readable (only the Pi 5 has one); the widget shows -- for watts"; fi

  if ! have gnome-shell; then
    info "GNOME is not installed, so only the power reader was set up (the dashboard shows watts)"
    return 0
  fi
  local ext=$PI5_USER_HOME/.local/share/gnome-shell/extensions
  as_user mkdir -p "$ext"
  rm -rf "${ext:?}/$WIDGET_UUID"
  cp -r "$REPO_DIR/files/desktop/$WIDGET_UUID" "$ext/"
  chown -R "$PI5_UID:$PI5_GID" "$ext/$WIDGET_UUID"
  # remove older builds of this widget that used a different id
  find "$ext" -maxdepth 1 -name 'pi-clock-power@*' ! -name "$WIDGET_UUID" -exec rm -rf {} +
  widget_gsettings enable
  ok "Widget installed. It appears after you log out and back in (GNOME loads new extensions at login)."
}

# widget_gsettings enable|disable  -> edits the user's enabled-extensions list
widget_gsettings() {
  local bus="unix:path=/run/user/$PI5_UID/bus" cur new
  [[ -S /run/user/$PI5_UID/bus ]] || { info "Log in once on the desktop, then re-run to switch the widget on"; return 0; }
  cur=$(as_user env DBUS_SESSION_BUS_ADDRESS="$bus" gsettings get org.gnome.shell enabled-extensions 2>/dev/null) || return 0
  [[ $cur == "@as []" ]] && cur="[]"
  new=$(python3 - "$cur" "$1" "$WIDGET_UUID" <<'PY'
import ast, sys
cur, action, uuid = ast.literal_eval(sys.argv[1]), sys.argv[2], sys.argv[3]
cur = [u for u in cur if u != uuid and not u.startswith("pi-clock-power@")]
if action == "enable":
    cur.append(uuid)
print(str(cur))
PY
)
  as_user env DBUS_SESSION_BUS_ADDRESS="$bus" gsettings set org.gnome.shell enabled-extensions "$new"
}

widget_uninstall() {
  widget_gsettings disable
  rm -rf "$PI5_USER_HOME/.local/share/gnome-shell/extensions/$WIDGET_UUID"
  unit_off pi-power-monitor.service
  rm -f /etc/systemd/system/pi-power-monitor.service /usr/local/bin/pi-power-monitor
  rm -f /run/pi-power/power.json
  systemctl daemon-reload
  ok "Widget and power reader removed (the widget disappears at your next login)"
}

widget_status() {
  local w="--"; [[ -s /run/pi-power/power.json ]] && w="$(jq -r .watts /run/pi-power/power.json) W"
  if unit_active pi-power-monitor; then
    if [[ -d $PI5_USER_HOME/.local/share/gnome-shell/extensions/$WIDGET_UUID ]]; then echo "running|power $w"; else echo "partial|power reader only, $w"; fi
  else echo "missing|"; fi
}
