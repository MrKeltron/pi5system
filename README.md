# pi5system

Turns a Raspberry Pi 5 into the ultimate local AI machine and home server: your own private
ChatGPT-style AI (with AI HAT+ 2 support), a NAS, Plex, remote desktop from anywhere, and an
app manager to run any other container. One installer sets it all up; one uninstaller takes it
all back out.

```
==> What you get
    Pi Home        http://<pi>           one page with live stats and a button for every app
    Pi AI          http://<pi>:3000      chat site + OpenAI-compatible API (CPU models and the AI Hat)
    Files          http://<pi>:8082      your NAS drive in the browser
    NAS share      \\<pi>\NAS            network drive for Windows, Mac, Linux and phones
    Plex           http://<pi>:32400/web movies, shows and music on any screen
    Remote Desktop http://<pi>:8085      the Pi's desktop or terminal in any browser
    Containers     http://<pi>:9000      Portainer: start, stop, edit, add and remove apps
    Tailscale      100.x.y.z             reach all of the above from anywhere, no router ports opened
    Widget         desktop clock card with live watts and temperature, top-bar power menu
```

## Requirements

- Raspberry Pi 5 (8 GB recommended) with active cooling
- 64-bit Ubuntu 24.04+ or Raspberry Pi OS (Bookworm or newer); GNOME desktop for the remote
  desktop and widget parts
- 32 GB+ free on the system disk, internet connection
- Optional: Raspberry Pi AI HAT+ 2 (Hailo-10H), a USB drive for the NAS

## Install

```bash
git clone https://github.com/MrKeltron/pi5system.git
cd pi5system
sudo ./install.sh
```

A menu shows every part with the recommended ones already ticked. Type numbers to switch parts on
or off, press Enter, and the installer does the rest. It checks the Pi first, generates a strong
unique password for every app, and finishes with a summary and a logins file:

```
~/PI-SERVER-PASSWORDS.txt     every address and login (only your user can read it)
```

Other ways to run it:

```bash
sudo ./install.sh --all              # everything that fits this Pi, with questions
sudo ./install.sh --all --yes        # everything, no questions (defaults)
sudo ./install.sh ai nas plex        # only these parts (plus what they need)
sudo ./install.sh --dry-run --all    # show the plan, change nothing
sudo ./install.sh --status           # what is installed and running
```

### Settings

Every question has a default. To skip a question (or use `--yes` with your own choice), set the
setting in front of the command; the installer remembers it in `/etc/pi5system/settings.env`.

| Setting | Default | Meaning |
|---|---|---|
| `PI5_ARM_FREQ` | asked (none) | CPU limit in MHz for the overclock part, e.g. `2600` |
| `PI5_GPU_FREQ` | asked (none) | GPU limit in MHz, e.g. `1000` |
| `PI5_CPU_MAX` | hardware max | upper CPU speed (kHz) the temperature guard allows |
| `PI5_TEMP_HOT` / `PI5_TEMP_COOL` | `73` / `66` | temperature guard step-down / step-up points (°C) |
| `PI5_NAS` | `~/NAS` | NAS folder (a USB drive gets mounted here) |
| `PI5_DIR` | `~/pi-server` | app data, compose files and secrets |
| `PI5_AI_MODEL` | `qwen3.5:2b` | CPU model downloaded by the AI part |
| `PI5_HAILO_MODEL` | `qwen2.5-instruct:1.5b` | AI Hat model |
| `PI5_TRADE_RADAR_DIR` | asked | folder of an existing Trade Radar checkout |
| `PI5_REMOVE_SNAP_DOCKER` | unset | `1` lets an unattended run remove a snap Docker |
| `PI5_USER` / `PI5_TZ` / `PI5_HOSTNAME` | detected | owner of the files, time zone, name shown in links |

```bash
sudo PI5_ARM_FREQ=2600 ./install.sh --yes overclock
```

Running the installer again is always safe: it keeps your passwords and data, repairs anything
missing and applies updates from a newer copy of this repo.

After the first install the `pi5system` command is available everywhere:

```
pi5system status             what is installed and running
pi5system install [parts]    install or repair
pi5system uninstall [parts]  remove parts
pi5system passwords          every login and address
pi5system passwd [apps]      change passwords (typed hidden, applied to the apps)
pi5system logs [container]   install logs, or follow one app's log
pi5system stress [seconds]   CPU stress test that stops itself at 73°C
```

## Parts

| Part | What it does |
|---|---|
| `base` | tools, settings, passwords, the `pi5system` command |
| `tuning` | memory and SD-card friendly kernel settings, compressed RAM swap (zram), quicker CPU ramp-up |
| `tempguard` | lowers the CPU speed a step at a time before it gets too hot, raises it again when cool |
| `overclock` | raises the CPU (and optionally GPU) limit in config.txt; off unless you pick it |
| `docker` | official Docker CE, with log size limits |
| `portainer` | web app manager for every container |
| `tailscale` | private network to reach the Pi from anywhere |
| `dashboard` | Pi Home: live CPU, temperature, power, RAM, disks, AI Hat and app status |
| `widget` | GNOME desktop clock with watts and temperature, top-bar power menu (lock, restart, shut down) |
| `nas` | Samba share plus File Browser; can set up a USB drive (asks you to type ERASE before formatting) |
| `plex` | Plex Media Server reading the NAS `Media` folder |
| `ai` | Open WebUI + Ollama, admin account and API key created for you, memory-capped so a big model can't freeze the Pi |
| `hailo` | AI HAT+ 2 driver (built for your kernel), firmware, and a Hailo model server wired into Pi AI |
| `remote` | GNOME Remote Desktop (login screen and live screen) plus Guacamole in the browser, and SSH |
| `traderadar` | runs an existing Trade Radar folder as a container |

## Uninstall

```bash
sudo ./uninstall.sh                  # menu: pick what to remove
sudo ./uninstall.sh plex widget      # remove just these
sudo ./uninstall.sh --all            # remove everything pi5system installed
sudo ./uninstall.sh --all --purge    # ...and delete app data (asks you to type DELETE)
sudo ./uninstall.sh --dry-run --all  # show what would be removed, change nothing
```

Removing a part also removes the parts that depend on it. System files the installer changed are
put back from the backups it made (`/etc/pi5system/backups`). Files on your NAS are never deleted.
Docker and Tailscale programs stay installed, with a note on how to remove them.

## Use the AI from other apps

Pi AI speaks the OpenAI API. Point any app that lets you set a custom OpenAI endpoint at:

```
Base URL   http://<pi>:3000/api
API key    the "Pi AI API key" line in ~/PI-SERVER-PASSWORDS.txt
Model      qwen2.5-instruct:1.5b  (AI Hat, fast)   or   qwen3.5:2b  (CPU)
```

```bash
curl http://<pi>:3000/api/chat/completions \
  -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
  -d '{"model":"qwen2.5-instruct:1.5b","messages":[{"role":"user","content":"Hello"}]}'
```

## Where things live

```
/etc/pi5system/            settings.env, list of installed parts, backups of changed system files
~/pi-server/               app data, compose files (stacks/), secrets/, dashboard, tools
~/NAS/                     NAS files (Media, Documents, Backups, Shared)
/var/log/pi5system/        a log for every install and uninstall run
```

## Repo layout

```
install.sh  uninstall.sh  pi5system   entry points
lib/                                  ui.sh (terminal look), core.sh (state, secrets, templates, Portainer API)
components/NN-name.sh                 one file per part: install, uninstall, status
files/host/                           system services and settings (temp guard, power reader, zram, Hailo boot fix)
files/stacks/                         compose templates for every app
files/dashboard/                      Pi Home (Python standard library only)
files/desktop/                        GNOME clock and power extension
files/hailo/                          Dockerfile for the Hailo model server
tools/                                stress test, Portainer helper
docs/                                 beginner guide, hardware notes
```

## Docs

- [Beginner guide](docs/GUIDE.md): every app, step by step
- [Hardware notes](docs/HARDWARE-NOTES.md): cooling, overclock results, AI Hat boot fix, memory

## License

MIT, see [LICENSE](LICENSE).
