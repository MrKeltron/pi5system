# shellcheck shell=bash
comp_register dashboard "Pi Home dashboard" "One page with live stats and a button for every app (port 80)" on "docker"

dashboard_install() {
  local d=$PI5_DIR/dashboard f=$PI5_DIR/stacks/dashboard.yml
  install -d -o "$PI5_UID" -g "$PI5_GID" "$d" "$d/static"
  install -m 644 -o "$PI5_UID" -g "$PI5_GID" "$REPO_DIR/files/dashboard/server.py" "$d/"
  install -m 644 -o "$PI5_UID" -g "$PI5_GID" "$REPO_DIR"/files/dashboard/static/* "$d/static/"
  dashboard_apps
  install -d /run/pi-power
  render "$REPO_DIR/files/stacks/dashboard.yml" "$f" 600 "$PI5_UID:$PI5_GID"
  pull_images "$f" || return 1
  stack_deploy dashboard "$f" || return 1
  wait_http http://127.0.0.1/health 60 || { warn "Dashboard did not answer on port 80"; return 1; }
  ok "Pi Home: http://$PI5_HOSTNAME  (password DASH_PASS)"
}

# Rebuilds the app tiles from what is installed. Called after every install/uninstall run.
dashboard_apps() {
  local d=$PI5_DIR/dashboard list
  [[ -d $d ]] || return 0
  list=$(for c in "${COMPONENTS[@]}"; do is_installed "$c" && echo "$c"; done; echo "${INSTALLING:-}" | tr ' ' '\n')
  jq --arg l "$list" '($l | split("\n") | map(select(length > 0))) as $on | map(select(.component as $c | $on | index($c)))' \
    "$REPO_DIR/files/dashboard/apps.all.json" >"$d/apps.json"
  chown "$PI5_UID:$PI5_GID" "$d/apps.json"
}

dashboard_uninstall() {
  stack_remove dashboard "$PI5_DIR/stacks/dashboard.yml"
  ok "Dashboard removed (files stay in $PI5_DIR/dashboard)"
}

dashboard_status() {
  local s; s=$(container_state dashboard)
  [[ $s == running ]] && echo "running|http://$PI5_HOSTNAME" || echo "$s|"
}
