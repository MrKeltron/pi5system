# shellcheck shell=bash
comp_register plex "Plex" "Streams the movies, shows and music on the NAS to any TV, phone or browser (port 32400)" on "nas"

plex_install() {
  local f=$PI5_DIR/stacks/plex.yml
  install -d -o "$PI5_UID" -g "$PI5_GID" "$PI5_DIR/data/plex" "$PI5_NAS/Media"
  render "$REPO_DIR/files/stacks/plex.yml" "$f" 600 "$PI5_UID:$PI5_GID"
  pull_images "$f" || return 1
  stack_deploy plex "$f" || return 1
  wait_http http://127.0.0.1:32400/identity 180 || { warn "Plex did not answer on port 32400"; return 1; }
  ok "Plex: http://$PI5_HOSTNAME:32400/web"
  if curl -fs http://127.0.0.1:32400/identity | grep -q 'claimed="0"'; then
    warn "One-time step: open http://$(lan_ip):32400/web from a device on your home Wi-Fi and sign in"
    warn "to your Plex account to claim this server. Add libraries from /media (= $PI5_NAS/Media)."
  fi
}

plex_uninstall() {
  stack_remove plex "$PI5_DIR/stacks/plex.yml"
  ok "Plex removed (its settings stay in $PI5_DIR/data/plex, your media is untouched)"
}

plex_status() {
  local s; s=$(container_state plex)
  if [[ $s == running ]]; then
    curl -fs -m 3 http://127.0.0.1:32400/identity | grep -q 'claimed="1"' && echo "running|claimed" || echo "running|not claimed yet: open :32400/web at home"
  else echo "$s|"; fi
}
