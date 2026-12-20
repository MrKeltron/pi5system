# shellcheck shell=bash
comp_register nas "NAS" "Network drive for Windows/Mac/phones (Samba) plus a File Browser web app (port 8082)" on "docker"

NAS_FOLDERS=("Media/Movies" "Media/TV Shows" "Media/Music" "Media/Photos" "Documents" "Backups" "Shared")

# Lists USB disks that are not the boot disk: "dev size model"
nas_usb_disks() {
  local root; root=$(lsblk -no PKNAME "$(findmnt -no SOURCE /)" 2>/dev/null)
  lsblk -dno NAME,TRAN,SIZE,MODEL | awk -v r="$root" '$2=="usb" && $1!=r {n=$1; $1=""; $2=""; print n" "$0}'
}

nas_setup_drive() {
  if mountpoint -q "$PI5_NAS"; then
    ok "NAS drive already mounted at $PI5_NAS ($(df -h --output=size "$PI5_NAS" | tail -1 | tr -d ' '))"
    return 0
  fi
  local disks; disks=$(nas_usb_disks)
  if [[ -z $disks || ! -t 0 || ${ASSUME_YES:-0} == 1 ]]; then
    info "Using the folder $PI5_NAS on the SD card (plug in a USB drive and re-run to use it instead)"
    return 0
  fi
  say "Where should the NAS keep files?"
  echo "      0) a folder on the SD card ($PI5_NAS)"
  local i=1 d; local -a devs=()
  while read -r d; do
    devs+=("${d%% *}")
    echo "      $i) USB disk /dev/$d  $(lsblk -no FSTYPE,LABEL "/dev/${d%% *}" 2>/dev/null | awk 'NF' | head -3 | tr '\n' ' ')"
    i=$((i + 1))
  done <<<"$disks"
  local pick; pick=$(ask_value "Pick a number:" 0)
  [[ $pick =~ ^[0-9]+$ ]] && (( pick >= 1 && pick <= ${#devs[@]} )) || { info "Using the SD card folder"; return 0; }
  local dev=/dev/${devs[$((pick - 1))]} part uuid fstype
  echo "      a) erase it and set it up for the NAS (ext4, everything on it is DELETED)"
  echo "      b) keep what's on it and just use it (first partition)"
  case $(ask_value "a or b:" b) in
    a|A)
      lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS "$dev" | sed 's/^/        /'
      confirm_word "ALL data on $dev will be erased." ERASE || { warn "Not erased. Using the SD card folder."; return 0; }
      local m; for m in $(lsblk -lno MOUNTPOINTS "$dev" | awk 'NF'); do umount "$m" || return 1; done
      run wipefs -a "$dev" || return 1
      run parted -s "$dev" mklabel gpt mkpart NAS ext4 0% 100% || return 1
      partprobe "$dev"; udevadm settle; sleep 2
      part=$(lsblk -lnpo NAME,TYPE "$dev" | awk '$2=="part"{print $1; exit}')
      run mkfs.ext4 -F -L NAS -m 0 -T largefile "$part" || return 1
      ok "Formatted $part as ext4 (label NAS)" ;;
    *)
      part=$(lsblk -lnpo NAME,TYPE "$dev" | awk '$2=="part"{print $1; exit}'); part=${part:-$dev} ;;
  esac
  udevadm settle
  uuid=$(blkid -s UUID -o value "$part"); fstype=$(blkid -s TYPE -o value "$part")
  [[ -n $uuid ]] || { warn "Could not read the drive's ID"; return 1; }
  local opts="defaults,noatime,nofail,x-systemd.device-timeout=10s"
  case $fstype in
    ext4|xfs|btrfs) ;;
    exfat|vfat|ntfs|ntfs3) opts="$opts,uid=$PI5_UID,gid=$PI5_GID,umask=002"
      [[ $fstype == ntfs ]] && fstype=ntfs3 ;;
    *) warn "Unsupported filesystem '$fstype' on $part"; return 1 ;;
  esac
  for m in $(lsblk -lno MOUNTPOINTS "$part" | awk 'NF'); do umount "$m" 2>/dev/null; done
  backup_once /etc/fstab
  sed -i "\# $PI5_NAS #d" /etc/fstab
  echo "UUID=$uuid $PI5_NAS $fstype $opts 0 2  # pi5system NAS" >>/etc/fstab
  install -d "$PI5_NAS"
  [[ $(ls -A "$PI5_NAS" 2>/dev/null) ]] || chattr +i "$PI5_NAS" 2>/dev/null   # nothing can land on the SD card if the drive is missing
  systemctl daemon-reload
  mount "$PI5_NAS" || { warn "Mount failed: check 'dmesg | tail'"; return 1; }
  ok "Drive mounted at $PI5_NAS and set to mount at every boot ($(df -h --output=size "$PI5_NAS" | tail -1 | tr -d ' '))"
}

nas_install() {
  apt_install parted e2fsprogs || return 1
  install -d -o "$PI5_UID" -g "$PI5_GID" "$PI5_NAS"
  nas_setup_drive || return 1
  local sub; for sub in "${NAS_FOLDERS[@]}"; do install -d -o "$PI5_UID" -g "$PI5_GID" "$PI5_NAS/$sub"; done
  chown "$PI5_UID:$PI5_GID" "$PI5_NAS"
  # move an older File Browser data folder into place
  [[ -d $PI5_DIR/data/filebrowser-q && ! -d $PI5_DIR/data/filebrowser ]] && mv "$PI5_DIR/data/filebrowser-q" "$PI5_DIR/data/filebrowser"
  install -d -o "$PI5_UID" -g "$PI5_GID" "$PI5_DIR/data/filebrowser"
  render "$REPO_DIR/files/stacks/filebrowser-config.yaml" "$PI5_DIR/data/filebrowser/config.yaml" 644 "$PI5_UID:$PI5_GID"
  local f=$PI5_DIR/stacks/nas.yml
  render "$REPO_DIR/files/stacks/nas.yml" "$f" 600 "$PI5_UID:$PI5_GID"
  pull_images "$f" || return 1
  stack_deploy nas "$f" || return 1
  wait_http http://127.0.0.1:8082/ 90 || { warn "File Browser did not answer on port 8082"; return 1; }
  ok "NAS share: \\\\$(lan_ip)\\NAS  or  smb://$PI5_HOSTNAME/NAS  (user $PI5_USER, password SMB_PASS)"
  ok "File Browser: http://$PI5_HOSTNAME:8082  (user $PI5_USER, password FILEBROWSER_PASS)"
}

nas_uninstall() {
  stack_remove nas "$PI5_DIR/stacks/nas.yml"
  if grep -q "# pi5system NAS" /etc/fstab; then
    if ask "Stop mounting the NAS drive at boot? (the files on it are NOT deleted)" n; then
      umount "$PI5_NAS" 2>/dev/null
      sed -i '/# pi5system NAS$/d' /etc/fstab; systemctl daemon-reload
      chattr -i "$PI5_NAS" 2>/dev/null
      ok "Drive unmounted and removed from /etc/fstab"
    fi
  fi
  ok "NAS apps removed. Your files in $PI5_NAS were not touched."
}

nas_status() {
  local s; s=$(container_state samba)
  local where="SD card folder"; mountpoint -q "$PI5_NAS" && where="drive $(df -h --output=used,size "$PI5_NAS" | tail -1 | awk '{print $1"/"$2}')"
  [[ $s == running && $(container_state filebrowser) == running ]] && echo "running|$where" || echo "$s|$where"
}
