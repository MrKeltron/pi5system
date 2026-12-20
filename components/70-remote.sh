# shellcheck shell=bash
comp_register remote "Remote desktop" "Use the Pi's desktop or terminal from any browser (Guacamole, port 8085) or an RDP app" on "docker"

GRD_SYS_DIR=/var/lib/gnome-remote-desktop/.local/share/gnome-remote-desktop

remote_cert() {  # remote_cert DIR OWNER
  install -d "$1"
  [[ -s $1/rdp-tls.crt ]] || run openssl req -new -newkey rsa:4096 -days 3650 -nodes -x509 \
    -subj "/CN=$PI5_HOSTNAME" -keyout "$1/rdp-tls.key" -out "$1/rdp-tls.crt" || return 1
  chown -R "$2" "$1"; chmod 600 "$1/rdp-tls.key"
}

remote_user_bus() { echo "unix:path=/run/user/$PI5_UID/bus"; }

remote_gnome() {
  if ! have grdctl; then
    apt_install gnome-remote-desktop || { warn "GNOME Remote Desktop is not available; only the browser terminal will work"; return 1; }
  fi
  # 1) "Pi Desktop (log in)": the login screen over RDP, works even when nobody is logged in (port 3389)
  if id gnome-remote-desktop >/dev/null 2>&1; then
    remote_cert "$GRD_SYS_DIR" gnome-remote-desktop:gnome-remote-desktop || return 1
    run grdctl --system rdp set-tls-key "$GRD_SYS_DIR/rdp-tls.key"
    run grdctl --system rdp set-tls-cert "$GRD_SYS_DIR/rdp-tls.crt"
    run grdctl --system rdp set-port 3389
    grdctl --system rdp set-credentials "$PI5_USER" "$RDP_PASS" >>"$LOG_FILE" 2>&1
    run grdctl --system rdp enable
    unit_on gnome-remote-desktop.service && systemctl restart gnome-remote-desktop.service
    ok "Desktop login over RDP on port 3389"
  else
    warn "This GNOME has no system remote login; skipped port 3389"
  fi
  # 2) "Pi Screen (shared live screen)": your running desktop session (port 3390). Needs you logged in.
  if [[ -S /run/user/$PI5_UID/bus ]]; then
    local ud=$PI5_USER_HOME/.local/share/gnome-remote-desktop b; b=$(remote_user_bus)
    remote_cert "$ud" "$PI5_UID:$PI5_GID" || return 1
    local g=(as_user env DBUS_SESSION_BUS_ADDRESS="$b" XDG_RUNTIME_DIR="/run/user/$PI5_UID")
    "${g[@]}" grdctl rdp set-tls-key "$ud/rdp-tls.key" >>"$LOG_FILE" 2>&1
    "${g[@]}" grdctl rdp set-tls-cert "$ud/rdp-tls.crt" >>"$LOG_FILE" 2>&1
    "${g[@]}" gsettings set org.gnome.desktop.remote-desktop.rdp negotiate-port false
    "${g[@]}" grdctl rdp set-port 3390 >>"$LOG_FILE" 2>&1
    "${g[@]}" grdctl rdp disable-view-only >>"$LOG_FILE" 2>&1
    "${g[@]}" grdctl rdp set-credentials "$PI5_USER" "$RDP_PASS" >>"$LOG_FILE" 2>&1
    "${g[@]}" grdctl rdp enable >>"$LOG_FILE" 2>&1
    "${g[@]}" systemctl --user enable --now gnome-remote-desktop.service >>"$LOG_FILE" 2>&1
    ok "Live screen sharing over RDP on port 3390"
  else
    info "Live screen sharing (port 3390) is set up the next time you run this while logged in to the desktop"
  fi
}

remote_mapping() {
  local home=$PI5_DIR/data/guacamole/home key=$PI5_DIR/secrets/guac_ssh pass_hash
  install -d -m 755 "$PI5_DIR/data/guacamole" "$home"
  install -d -o "$PI5_UID" -g "$PI5_GID" "$PI5_DIR/data/guacamole/transfer"
  # SSH key that only the Guacamole container can use (limited to Docker's private networks)
  if [[ ! -s $key ]]; then
    ssh-keygen -q -t rsa -b 4096 -m PEM -N "" -C "guacamole@$PI5_HOSTNAME" -f "$key" || return 1
    chown "$PI5_UID:$PI5_GID" "$key" "$key.pub"; chmod 600 "$key"
  fi
  local ak=$PI5_USER_HOME/.ssh/authorized_keys line
  line="from=\"172.16.0.0/12,127.0.0.1\" $(cat "$key.pub")"
  as_user mkdir -p "$PI5_USER_HOME/.ssh"; chmod 700 "$PI5_USER_HOME/.ssh"
  touch "$ak"; sed -i "/guacamole@$PI5_HOSTNAME\$/d; /guacamole-web-terminal\$/d" "$ak"; echo "$line" >>"$ak"
  chown "$PI5_UID:$PI5_GID" "$ak"; chmod 600 "$ak"
  pass_hash=$(printf '%s' "$GUAC_PASS" | sha256sum | cut -d' ' -f1)
  local rdp_params='      <param name="security">nla</param>
      <param name="ignore-cert">true</param>
      <param name="resize-method">display-update</param>
      <param name="enable-wallpaper">true</param>
      <param name="enable-font-smoothing">true</param>
      <param name="enable-drive">true</param>
      <param name="drive-path">/transfer</param>
      <param name="drive-name">Transfer</param>
      <param name="create-drive-path">true</param>
      <param name="normalize-clipboard">unix</param>'
  cat >"$home/user-mapping.xml.new" <<XML
<user-mapping>
  <!-- pi5system: Guacamole login and connections. Password is SHA-256 of GUAC_PASS. -->
  <authorize username="$PI5_USER" password="$pass_hash" encoding="sha256">
    <connection name="1. Pi Desktop (log in)">
      <protocol>rdp</protocol>
      <param name="hostname">host.docker.internal</param>
      <param name="port">3389</param>
      <param name="username">$PI5_USER</param>
      <param name="password">$RDP_PASS</param>
$rdp_params
    </connection>
    <connection name="2. Pi Screen (shared live screen)">
      <protocol>rdp</protocol>
      <param name="hostname">host.docker.internal</param>
      <param name="port">3390</param>
      <param name="username">$PI5_USER</param>
      <param name="password">$RDP_PASS</param>
$rdp_params
    </connection>
    <connection name="3. Pi Terminal">
      <protocol>ssh</protocol>
      <param name="hostname">host.docker.internal</param>
      <param name="port">22</param>
      <param name="username">$PI5_USER</param>
      <param name="private-key">$(cat "$key")</param>
      <param name="font-name">monospace</param>
      <param name="color-scheme">gray-black</param>
    </connection>
  </authorize>
</user-mapping>
XML
  # the guacamole container runs as uid 1001
  chown 1001:1001 "$home/user-mapping.xml.new"; chmod 600 "$home/user-mapping.xml.new"
  mv "$home/user-mapping.xml.new" "$home/user-mapping.xml"
}

remote_install() {
  apt_install openssh-server openssl || return 1
  unit_on ssh.service 2>/dev/null || unit_on sshd.service
  remote_gnome
  remote_mapping || return 1
  local f=$PI5_DIR/stacks/remote-desktop.yml
  render "$REPO_DIR/files/stacks/remote-desktop.yml" "$f" 600 "$PI5_UID:$PI5_GID"
  pull_images "$f" || return 1
  stack_deploy remote-desktop "$f" || return 1
  docker restart guacamole >/dev/null 2>&1   # reload user-mapping.xml
  wait_http http://127.0.0.1:8085/guacamole/ 120 || { warn "Guacamole did not answer on port 8085"; return 1; }
  ok "Remote desktop: http://$PI5_HOSTNAME:8085/guacamole/  (user $PI5_USER, password GUAC_PASS)"
  ok "Or any RDP app: $PI5_HOSTNAME:3389 (login screen) / :3390 (your live screen), user $PI5_USER, password RDP_PASS"
}

remote_uninstall() {
  stack_remove remote-desktop "$PI5_DIR/stacks/remote-desktop.yml"
  sed -i "/guacamole@$PI5_HOSTNAME\$/d" "$PI5_USER_HOME/.ssh/authorized_keys" 2>/dev/null
  if have grdctl; then
    grdctl --system rdp disable >/dev/null 2>&1
    [[ -S /run/user/$PI5_UID/bus ]] && as_user env DBUS_SESSION_BUS_ADDRESS="$(remote_user_bus)" grdctl rdp disable >/dev/null 2>&1
  fi
  ok "Remote desktop removed and RDP switched off (SSH itself is left on)"
}

remote_status() {
  local s; s=$(container_state guacamole)
  local ports=""
  ss -ltn 2>/dev/null | grep -q ':3389 ' && ports="rdp 3389"
  ss -ltn 2>/dev/null | grep -q ':3390 ' && ports="$ports 3390"
  [[ $s == running ]] && echo "running|${ports:-no RDP ports open}" || echo "$s|$ports"
}
