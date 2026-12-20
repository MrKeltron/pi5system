# shellcheck shell=bash
comp_register portainer "Portainer" "The app manager: start, stop, edit, add and remove apps from a web page (port 9000)" on "docker"

portainer_install() {
  local f=$PI5_DIR/stacks/portainer.yml res
  render "$REPO_DIR/files/stacks/portainer.yml" "$f" 600 "$PI5_UID:$PI5_GID"
  install -d "$PI5_DIR/data/portainer"
  pull_images "$f" || return 1
  # A Portainer started by hand (not by compose) would block the name; its data is in the bind mount.
  if [[ $(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' portainer 2>/dev/null) == "" ]] &&
     [[ $(container_state portainer) != missing ]]; then
    run docker rm -f portainer
  fi
  run docker compose -p portainer -f "$f" up -d || return 1
  wait_http "$PORTAINER_URL/api/system/status" 120 || { warn "Portainer did not start"; return 1; }
  res=$(curl -s -X POST "$PORTAINER_URL/api/users/admin/init" -H 'Content-Type: application/json' \
    -d "$(jq -n --arg p "$PORTAINER_PASS" '{Username:"admin",Password:$p}')")
  if jq -e '.Id' >/dev/null 2>&1 <<<"$res"; then
    ok "Portainer admin account created"
  elif [[ $(portainer_token) == null || -z $(portainer_token) ]]; then
    warn "Portainer already has an admin password that is not the one in passwords.env."
    warn "If you set it yourself, put it in $PI5_DIR/secrets/passwords.env as PORTAINER_PASS and re-run."
    return 1
  fi
  [[ -n $(portainer_endpoint "$(portainer_token)") ]] || { warn "Portainer could not attach to Docker"; return 1; }
  ok "Portainer ready: http://$PI5_HOSTNAME:9000  (user admin)"
}

portainer_uninstall() {
  local f=$PI5_DIR/stacks/portainer.yml
  [[ -f $f ]] && run docker compose -p portainer -f "$f" down
  docker rm -f portainer >/dev/null 2>&1
  ok "Portainer removed (apps it started keep running; its data stays in $PI5_DIR/data/portainer)"
}

portainer_status() {
  local s; s=$(container_state portainer)
  [[ $s == running ]] && echo "running|http://$PI5_HOSTNAME:9000" || echo "$s|"
}
