# shellcheck shell=bash
comp_register base "Base" "Needed tools, settings file, the pi5system command and backups" on ""

base_install() {
  apt_install curl jq ca-certificates gettext-base openssl pciutils python3 stress-ng git || return 1
  install -d -o "$PI5_UID" -g "$PI5_GID" "$PI5_DIR" "$PI5_DIR/data" "$PI5_DIR/stacks" "$PI5_DIR/tools"
  install -m 755 -o "$PI5_UID" -g "$PI5_GID" "$REPO_DIR"/tools/*.sh "$PI5_DIR/tools/"
  ensure_secrets
  save_settings
  # Keep a copy of pi5system itself so 'pi5system' and the uninstaller work even if this folder is deleted.
  if [[ $REPO_DIR != /opt/pi5system ]]; then
    rm -rf /opt/pi5system.new && cp -a "$REPO_DIR" /opt/pi5system.new && rm -rf /opt/pi5system.new/.git
    rm -rf /opt/pi5system && mv /opt/pi5system.new /opt/pi5system
  fi
  ln -sfn /opt/pi5system/pi5system /usr/local/bin/pi5system
  ok "Settings in $SETTINGS_FILE, passwords in $PI5_DIR/secrets/passwords.env"
  ok "'pi5system' command installed (try: pi5system status)"
}

base_uninstall() {
  rm -f /usr/local/bin/pi5system
  ok "Removed the pi5system command (the copy in /opt/pi5system is removed at the end)"
}

base_status() {
  if [[ -L /usr/local/bin/pi5system && -f $SETTINGS_FILE ]]; then echo "installed|$PI5_DIR"; else echo "missing|"; fi
}
