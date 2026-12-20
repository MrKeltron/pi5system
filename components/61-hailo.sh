# shellcheck shell=bash
comp_register hailo "AI Hat (Hailo-10H)" "Driver for the Raspberry Pi AI HAT+ 2 and a chat server that runs models on it" on "ai"

HAILO_VER=5.1.1
HAILO_URL=https://dev-public.hailo.ai/2025_12/Hailo10
# file  sha256 (checked after download)
HAILO_DEBS=(
  "hailort-pcie-driver_${HAILO_VER}_all.deb 097260d21b9093d03dc47b3eda06b990901b6b401fc29dde2d6bc884b0808262"
  "hailort_${HAILO_VER}_arm64.deb 3145077ac610a89228fcb5a1aebeb713522762f05a1db5ca75f3feaa19debf3d"
  "hailo_gen_ai_model_zoo_${HAILO_VER}_arm64.deb 17d5b476320b72ec199032e7a7b87ba72cb51311d56a9f0604213b7a9056deb9"
)

hailo_download() {
  local dir=$PI5_DIR/hailo/debs e file sum
  install -d -o "$PI5_UID" -g "$PI5_GID" "$dir"
  for e in "${HAILO_DEBS[@]}"; do
    file=${e%% *}; sum=${e##* }
    if [[ ! -f $dir/$file ]] || ! echo "$sum  $dir/$file" | sha256sum -c --quiet 2>/dev/null; then
      info "downloading $file from Hailo"
      run curl -fL --retry 3 -o "$dir/$file.part" "$HAILO_URL/$file" || return 1
      echo "$sum  $dir/$file.part" | sha256sum -c --quiet || { warn "$file failed its checksum"; rm -f "$dir/$file.part"; return 1; }
      mv "$dir/$file.part" "$dir/$file"
    fi
  done
  chown -R "$PI5_UID:$PI5_GID" "$dir"
}

hailo_driver() {
  local src=/usr/src/hailo1x_pci-$HAILO_VER tmp kver; kver=$(uname -r)
  apt_install dkms build-essential "linux-headers-$kver" || { warn "Kernel headers for $kver are needed to build the driver"; return 1; }
  if ! dkms status "hailo1x_pci/$HAILO_VER" -k "$kver" 2>/dev/null | grep -q installed; then
    tmp=$(mktemp -d)
    dpkg-deb -x "$PI5_DIR/hailo/debs/hailort-pcie-driver_${HAILO_VER}_all.deb" "$tmp"
    rm -rf "$src"; install -d "$src"
    cp -r "$tmp/share/opt/hailo/common" "$tmp/share/opt/hailo/linux" "$src/"
    cat >"$src/dkms.conf" <<DKMS
PACKAGE_NAME=hailo1x_pci
PACKAGE_VERSION=$HAILO_VER
KBUILD_PATH=linux/pcie
BUILD_DIRECTORY=\${dkms_tree}/\${PACKAGE_NAME}/\${PACKAGE_VERSION}/build
MAKE="make -C \${kernel_source_dir} M=\${BUILD_DIRECTORY}/\${KBUILD_PATH} modules"
CLEAN="make -C \${kernel_source_dir} M=\${BUILD_DIRECTORY}/\${KBUILD_PATH} clean"
BUILT_MODULE_NAME=hailo1x_pci
BUILT_MODULE_LOCATION=./\${KBUILD_PATH}
DEST_MODULE_LOCATION=/updates/dkms
AUTOINSTALL=yes
DKMS
    install -d /lib/firmware/hailo
    cp -r "$tmp/lib/firmware/hailo/." /lib/firmware/hailo/
    install -m 644 "$tmp/lib/udev/rules.d/51-hailo-udev.rules" /lib/udev/rules.d/51-hailo-udev.rules
    rm -rf "$tmp"
    dkms remove "hailo1x_pci/$HAILO_VER" --all >/dev/null 2>&1
    info "building the driver for kernel $kver (a few minutes)"
    run dkms install "hailo1x_pci/$HAILO_VER" -k "$kver" || { warn "Driver build failed (see $LOG_FILE)"; return 1; }
  fi
  install_file "$REPO_DIR/files/host/hailo1x_pci.conf" /etc/modprobe.d/hailo1x_pci.conf
  install_file "$REPO_DIR/files/host/hailo-blacklist.conf" /etc/modprobe.d/hailo-blacklist.conf
  # The driver must not load from the early-boot image: its firmware is not in there and boot can hang.
  if [[ -d /etc/dracut.conf.d ]] || have dracut; then
    install_file "$REPO_DIR/files/host/90-hailo-dracut.conf" /etc/dracut.conf.d/90-hailo.conf
  fi
  run update-initramfs -u || warn "Could not rebuild the boot image"
  udevadm control --reload
  install_file "$REPO_DIR/files/host/hailo-ollama-kick" /usr/local/bin/hailo-ollama-kick 755
  install_file "$REPO_DIR/files/host/hailo-ollama-kick.service" /etc/systemd/system/hailo-ollama-kick.service
  systemctl daemon-reload; systemctl enable hailo-ollama-kick.service >/dev/null 2>&1
  if [[ ! -e /dev/hailo0 ]]; then
    lsmod | grep -q '^hailo1x_pci' && rmmod hailo1x_pci
    modprobe hailo1x_pci; sleep 4
  fi
  [[ -e /dev/hailo0 ]] || { warn "The AI Hat did not come up (dmesg | grep hailo)"; return 1; }
  ok "Driver loaded, firmware on the Hat started"
}

hailo_install() {
  hailo10h_present || { warn "No Hailo-10H found on PCIe. Is the AI HAT+ 2 fitted and its ribbon cable seated?"; return 1; }
  hailo_download || return 1
  hailo_driver || return 1
  # hailortcli on the host, for checks like: hailortcli fw-control identify
  if ! dpkg -s hailort >/dev/null 2>&1; then
    run apt-get install -y "$PI5_DIR/hailo/debs/hailort_${HAILO_VER}_arm64.deb" || warn "hailort tools not installed on the host"
  fi
  apt-mark hold hailort >/dev/null 2>&1
  local fw; fw=$(hailortcli fw-control identify 2>/dev/null | sed -n 's/^Firmware Version: *//p')
  [[ -n $fw ]] && ok "Hat firmware $fw"

  install -d -o "$PI5_UID" -g "$PI5_GID" "$PI5_DIR/data/hailo-ollama/blob"
  install -m 644 "$REPO_DIR/files/hailo/Dockerfile" "$PI5_DIR/hailo/Dockerfile"
  if ! docker image inspect "local/hailo-ollama:$HAILO_VER" >/dev/null 2>&1; then
    info "building the Hat chat server image (downloads Ubuntu packages, takes a while)"
    run docker build -t "local/hailo-ollama:$HAILO_VER" "$PI5_DIR/hailo" || { warn "Image build failed"; return 1; }
  fi
  if is_installed ai || [[ " ${INSTALLING:-} " == *" ai "* ]]; then
    ai_render
    stack_deploy ai "$PI5_DIR/stacks/ai.yml" || return 1
    wait_http http://127.0.0.1:8000/api/version 120 || { warn "Hat chat server did not start: docker logs hailo-ollama"; return 1; }
    if ! curl -fs http://127.0.0.1:8000/api/tags | grep -q "\"$PI5_HAILO_MODEL\""; then
      if ask "Download the Hat model $PI5_HAILO_MODEL (about 2.4 GB)?" y; then
        info "downloading $PI5_HAILO_MODEL"
        curl -fs -m 7200 http://127.0.0.1:8000/api/pull -d "$(jq -n --arg m "$PI5_HAILO_MODEL" '{model:$m,stream:false}')" >/dev/null \
          && ok "$PI5_HAILO_MODEL ready on the Hat" || warn "Hat model download failed"
      fi
    fi
  fi
  ok "AI Hat ready. In the chat site, pick $PI5_HAILO_MODEL to run on the Hat."
}

hailo_uninstall() {
  if is_installed ai; then
    mark_removed hailo
    ai_render; stack_deploy ai "$PI5_DIR/stacks/ai.yml"
  fi
  docker rm -f hailo-ollama >/dev/null 2>&1
  unit_off hailo-ollama-kick.service
  rm -f /etc/systemd/system/hailo-ollama-kick.service /usr/local/bin/hailo-ollama-kick
  rmmod hailo1x_pci 2>/dev/null
  dkms remove "hailo1x_pci/$HAILO_VER" --all >/dev/null 2>&1
  rm -rf "/usr/src/hailo1x_pci-$HAILO_VER" /lib/firmware/hailo /lib/udev/rules.d/51-hailo-udev.rules
  rm -f /etc/modprobe.d/hailo1x_pci.conf /etc/modprobe.d/hailo-blacklist.conf /etc/dracut.conf.d/90-hailo.conf
  apt-mark unhold hailort >/dev/null 2>&1; run apt-get remove -y hailort
  run update-initramfs -u
  systemctl daemon-reload
  ok "AI Hat driver and chat server removed (models stay in $PI5_DIR/data/hailo-ollama)"
}

hailo_status() {
  if ! hailo10h_present; then echo "missing|no Hat detected"; return; fi
  if [[ -e /dev/hailo0 ]]; then
    local s; s=$(container_state hailo-ollama)
    [[ $s == running ]] && echo "running|Hailo-10H ready" || echo "partial|driver ok, chat server $s"
  elif lsmod | grep -q hailo1x_pci; then echo "failed|driver loaded but Hat not started"
  else echo "missing|Hat detected, no driver"; fi
}
