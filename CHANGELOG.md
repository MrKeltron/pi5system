# Changelog

## 1.1.0

- `pi5system passwd`: change app passwords from a menu (hidden input, or generate a strong one);
  applies them to each app and updates the logins file.
- Uninstaller: `--yes` works without questions, new `--dry-run`.
- Unattended installs no longer remove a snap Docker unless `PI5_REMOVE_SNAP_DOCKER=1`.
- Guide: moving to a new boot drive.

## 1.0.0

First release.

- Menu-driven installer (`install.sh`) and uninstaller (`uninstall.sh`) with 15 parts, dependency
  handling, dry run, status view, logs, and the `pi5system` command.
- Apps: Pi Home dashboard, Portainer, NAS (Samba + File Browser, optional USB drive setup), Plex,
  Pi AI (Open WebUI + Ollama, admin account and API key created automatically), remote desktop
  (GNOME RDP + Guacamole + SSH), Tailscale, Trade Radar.
- AI HAT+ 2 (Hailo-10H): driver built with DKMS, firmware, Hailo model server image, wired into
  Pi AI, and a boot fix that loads the driver late so it can't hang the boot.
- System: tuning (zram, kernel settings, CPU ramp-up), temperature guard, optional overclock,
  power sensor reader.
- GNOME clock and power widget in the dashboard's terminal style.
- Strong unique passwords generated per install, kept in one private logins file.
