# shellcheck shell=bash
comp_register docker "Docker" "Runs every app in its own container (official Docker CE)" on "base"

docker_install() {
  if snap list docker >/dev/null 2>&1; then
    warn "The snap version of Docker is installed. Its security profile can stop Portainer from"
    warn "stopping or restarting apps, and two Dockers fighting causes errors."
    local rm_snap=0
    if [[ ${PI5_REMOVE_SNAP_DOCKER:-} == 1 ]]; then rm_snap=1
    elif [[ ${ASSUME_YES:-0} == 1 || ! -t 0 ]]; then
      warn "Not removing it without asking. Re-run with PI5_REMOVE_SNAP_DOCKER=1 to remove it."
    elif ask "Remove the snap Docker? (its containers are deleted; your files are not)" y; then rm_snap=1
    fi
    if ((rm_snap)); then
      run snap remove --purge docker || return 1
      ok "Removed snap Docker"
    else
      warn "Keeping snap Docker. Some app controls may fail."
    fi
  fi
  if ! have docker || ! docker compose version >/dev/null 2>&1; then
    # shellcheck source=/dev/null
    . /etc/os-release
    local distro=$ID; [[ $distro == raspbian ]] && distro=debian
    [[ $distro == ubuntu || $distro == debian ]] || { warn "Unsupported OS '$ID' for the Docker repo"; return 1; }
    install -m 0755 -d /etc/apt/keyrings
    run curl -fsSL "https://download.docker.com/linux/$distro/gpg" -o /etc/apt/keyrings/docker.asc || return 1
    chmod a+r /etc/apt/keyrings/docker.asc
    cat >/etc/apt/sources.list.d/docker.sources <<SRC
Types: deb
URIs: https://download.docker.com/linux/$distro
Suites: ${UBUNTU_CODENAME:-$VERSION_CODENAME}
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
SRC
    APT_UPDATED=0
    apt_install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin || return 1
  fi
  # Keep container logs small so they can't fill the SD card.
  local dj=/etc/docker/daemon.json
  backup_once "$dj"
  mkdir -p /etc/docker
  if [[ -s $dj ]]; then
    jq '. + {"log-driver":"json-file","log-opts":{"max-size":"10m","max-file":"3"}}' "$dj" >"$dj.new" && mv "$dj.new" "$dj"
  else
    printf '{\n  "log-driver": "json-file",\n  "log-opts": { "max-size": "10m", "max-file": "3" }\n}\n' >"$dj"
  fi
  unit_on docker.service containerd.service
  if ! id -nG "$PI5_USER" | grep -qw docker; then usermod -aG docker "$PI5_USER"; info "$PI5_USER added to the docker group (log out and in to use docker without sudo)"; fi
  docker_ok || { warn "Docker is not answering: systemctl status docker"; return 1; }
  ok "Docker $(docker version -f '{{.Server.Version}}' 2>/dev/null) ready"
}

docker_uninstall() {
  restore_backup /etc/docker/daemon.json
  warn "Docker itself is left installed (other software may use it). To remove it completely:"
  info "sudo apt purge docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin"
}

docker_status() {
  if docker_ok; then echo "running|Docker $(docker version -f '{{.Server.Version}}' 2>/dev/null), $(docker ps -q | wc -l) containers up"
  elif have docker; then echo "stopped|"; else echo "missing|"; fi
}
