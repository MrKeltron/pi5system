# shellcheck shell=bash
comp_register tailscale "Tailscale" "Private network so you can reach the Pi from anywhere, without opening router ports" on "base"

tailscale_install() {
  if ! have tailscale; then
    info "installing Tailscale from tailscale.com"
    run sh -c 'curl -fsSL https://tailscale.com/install.sh | sh' || return 1
  fi
  unit_on tailscaled.service
  if tailscale status >/dev/null 2>&1; then
    ok "Tailscale connected: $(ts_ip)"
    return 0
  fi
  say "Sign this Pi in to Tailscale"
  info "A link appears below. Open it on your phone or PC and log in (free account)."
  info "Then install Tailscale on the devices you want to reach the Pi from, with the same account."
  if [[ -t 0 ]]; then
    tailscale up --accept-dns=false --timeout=10m || { warn "Tailscale sign-in did not finish. Run later: sudo tailscale up --accept-dns=false"; return 1; }
    ok "Tailscale connected: $(ts_ip)"
  else
    warn "No keyboard here: run 'sudo tailscale up --accept-dns=false' yourself to sign in"
  fi
}

tailscale_uninstall() {
  if ask "Log this Pi out of Tailscale too? (you lose remote access until you sign in again)" n; then
    tailscale logout 2>/dev/null; ok "Logged out of Tailscale"
  fi
  warn "Tailscale itself is left installed. Remove it with: sudo apt purge tailscale"
}

tailscale_status() {
  if ! have tailscale; then echo "missing|"; return; fi
  if tailscale status >/dev/null 2>&1; then echo "running|$(ts_ip)"; else echo "stopped|not signed in"; fi
}
