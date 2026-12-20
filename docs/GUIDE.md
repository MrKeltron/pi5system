# pi5system beginner guide

Everything the installer set up, what each app is for, and how to use it. Replace `<pi>` with
your Pi's name (for example `raspberrypi`) or its address. All logins are in
`~/PI-SERVER-PASSWORDS.txt` on the Pi (or run `pi5system passwords`).

```
==> Contents
    1. Reaching the Pi (at home and from anywhere)
    2. Pi Home dashboard
    3. Containers (Portainer)
    4. NAS: network drive and Files
    5. Plex
    6. Pi AI: chat, models, AI Hat, API key
    7. Remote desktop
    8. Clock & power widget
    9. Cooling, temperature guard and overclock
   10. Troubleshooting and undo
   11. Moving to a new boot drive
```

## 1. Reaching the Pi

**At home**, any device on the same Wi-Fi can use `http://<pi>` (if names don't work on your
network, use the Pi's IP address from the logins file).

**From anywhere**, use Tailscale. It is a private network between your own devices, so nothing is
exposed to the internet and no router ports are opened.

1. Install the Tailscale app on your phone or PC (tailscale.com/download).
2. Sign in with the same account the Pi was signed in with during install.
3. Use the Pi's Tailscale address (`100.x.y.z`, in the logins file) instead of `<pi>`, for example
   `http://100.x.y.z:3000`.

If the Pi was never signed in, run `sudo tailscale up --accept-dns=false` and open the link it
prints.

## 2. Pi Home dashboard

`http://<pi>` (port 80). Password: `DASH_PASS`.

One page with live CPU use and speed, temperature and fan, power draw, memory, SD card and NAS
drive space, the AI Hat state, and a tile for every app with its status and an **Open** button.
It refreshes every 3 seconds. The login lasts 30 days on each device.

## 3. Containers (Portainer)

`http://<pi>:9000`. User `admin`, password `PORTAINER_PASS`.

Every app runs in a container, grouped into **stacks** (nas, plex, ai, dashboard,
remote-desktop, trade-radar). In Portainer:

- **Start / stop / restart** an app: Containers, tick it, use the buttons at the top.
- **See logs**: click a container, then Logs. This is the first place to look if an app misbehaves.
- **Change settings**: Stacks, pick a stack, Editor, change it, Update the stack.
- **Add a new app**: Stacks, Add stack, paste a compose file, Deploy. Pick a port that isn't used:
  80, 445, 3000, 3389, 3390, 8082, 8085, 9000, 9443 and 32400 are taken.
- **Remove an app**: Stacks, tick it, Remove.

Portainer itself is started by the installer, not as a stack (it can't manage itself).

## 4. NAS: network drive and Files

The NAS folder (`~/NAS`, or the USB drive mounted there) has `Media/Movies`, `Media/TV Shows`,
`Media/Music`, `Media/Photos`, `Documents`, `Backups` and `Shared`.

**As a network drive** (user = your Pi user name, password `SMB_PASS`):

- Windows: File Explorer, address bar, type `\\<pi>\NAS`. To keep it: right-click This PC, Map
  network drive.
- Mac: Finder, Go, Connect to Server, `smb://<pi>/NAS`.
- iPhone: Files app, three dots, Connect to Server, `smb://<pi>/NAS`.
- Android: any SMB-capable file manager (for example Solid Explorer or CX File Explorer).

**In a browser**: `http://<pi>:8082` (Files). User = your Pi user name, password
`FILEBROWSER_PASS`. Upload by dragging files in, download, rename, make share links.

If a USB drive is unplugged, the Pi still boots; the NAS apps just see an empty folder until the
drive is back (the empty mount folder is locked so nothing lands on the SD card by mistake).

## 5. Plex

`http://<pi>:32400/web`.

**One-time setup, at home**: open `http://<pi-ip>:32400/web` from a device on your home Wi-Fi
(the first claim has to come from the same network), sign in or create a free Plex account, and
name the server. Then add libraries: Movies = `/media/Movies`, TV Shows = `/media/TV Shows`,
Music = `/media/Music`, Photos = `/media/Photos`. `/media` is the NAS `Media` folder.

Copy files into those NAS folders (network drive or Files) and Plex picks them up. Watch with the
Plex app on TVs, phones, consoles, or at app.plex.tv. Plex works away from home too (through
Plex's own relay, or Tailscale).

The Pi 5 has no hardware video encoder, so Plex plays files directly where it can. Files that
need converting on the fly (big 4K HEVC to an old TV) may stutter: pick "Original" quality or
use a newer player.

## 6. Pi AI: chat, models, AI Hat, API key

`http://<pi>:3000`. Email `<user>@<pi>.local`, password `WEBUI_PASS`. Sign-up is turned off, so
only you can get in.

**Chat**: pick a model at the top, type, press Enter. Chats are saved on the Pi, nothing leaves it.

**Models**

| Model | Runs on | Speed on a Pi 5 | Good for |
|---|---|---|---|
| `qwen2.5-instruct:1.5b` | AI Hat | about 7 words/second, CPU stays free | quick answers, summaries, rewrites |
| `qwen3.5:2b` | CPU | a few words/second, CPU busy and warm | a bit smarter, can read images |

Other Hat models you can add (Settings, Models, or `curl http://127.0.0.1:8000/api/pull -d
'{"model":"NAME"}'` on the Pi): `qwen2.5-coder:1.5b` (code), `llama3.2:3b`,
`deepseek_r1_distill_qwen:1.5b`, `qwen2:1.5b`. The Hat server answers one request at a time.

Keep CPU models at 2-4B. The AI app is capped at 3.5 GB of memory: a model too big for that is
stopped instead of freezing the Pi.

**Use it from other apps** (offload work from online AIs): anything that accepts a custom
OpenAI-compatible endpoint works.

```
Base URL   http://<pi>:3000/api       (from anywhere: http://100.x.y.z:3000/api)
API key    "Pi AI API key" in the logins file (or Settings, Account, API Keys in the chat site)
```

```bash
curl http://<pi>:3000/api/chat/completions \
  -H "Authorization: Bearer YOUR_KEY" -H "Content-Type: application/json" \
  -d '{"model":"qwen2.5-instruct:1.5b","messages":[{"role":"user","content":"Summarize: ..."}]}'
```

**AI Hat checks** (on the Pi): `hailortcli fw-control identify` shows the Hat and its firmware;
the dashboard's AI HAT tile shows `ready`.

## 7. Remote desktop

**In any browser**: `http://<pi>:8085/guacamole/`. User = your Pi user name, password
`GUAC_PASS`. Three connections:

1. **Pi Desktop (log in)**: the Pi's login screen. Works even after a restart when nobody is
   logged in. Log in with your normal Pi password.
2. **Pi Screen (shared live screen)**: exactly what's on the Pi's monitor right now, with mouse
   and keyboard. Needs you to be logged in on the Pi.
3. **Pi Terminal**: a command line, no password needed (secured with its own key).

Inside a connection press **Ctrl+Alt+Shift** for the side menu: clipboard, on-screen keyboard,
file transfer (the "Transfer" drive). Close the browser tab when done: an open live screen keeps
the Pi busy.

**With an RDP app** (Windows Remote Desktop, Microsoft "Windows App" on Mac/iPhone/Android):
computer `<pi>:3389` (login screen) or `<pi>:3390` (live screen). User = your Pi user name,
password `RDP_PASS`. Accept the certificate warning the first time.

## 8. Clock & power widget

A clock card in the bottom-right of the desktop shows the time, date, power draw (watts), CPU
temperature (green, amber above 65°C, red above 72°C) and CPU speed. The top bar shows
`⚡ 3.1 W · 61°`; click it for the same readout plus **Lock screen**, **Restart…** and
**Shut down…** (each asks before doing anything).

The widget appears after logging out and back in once after install. Watts are the Pi board's
own rails (USB devices and drives are not included). Turn it off in the Extensions app, or
`sudo pi5system uninstall widget`.

## 9. Cooling, temperature guard and overclock

The **temperature guard** (`pi-temp-guard`) checks every 2 seconds. At 73°C it lowers the
maximum CPU speed by 100 MHz; below 66°C it raises it again. Short bursts run at full speed, long
heavy work settles at whatever speed your cooler can hold. Settings:
`/etc/default/pi-temp-guard`, then `sudo systemctl restart pi-temp-guard`. Log:
`journalctl -u pi-temp-guard`.

**Overclock** is optional (`sudo pi5system install overclock`). Pick a speed, restart, then test:

```bash
pi5system stress 300     # 5 minutes at full load, stops itself at 73°C
```

If it stops early, finishes with `failed: 1` or more, or the Pi freezes, go one step lower
(`sudo PI5_ARM_FREQ=2400 pi5system install overclock`) or remove it
(`sudo pi5system uninstall overclock`). See [HARDWARE-NOTES.md](HARDWARE-NOTES.md) for real results.

## 10. Troubleshooting and undo

| Problem | Try |
|---|---|
| An app tile says stopped | Containers (Portainer), start it; check its Logs |
| Something is broken | `sudo pi5system install` repairs and re-applies everything |
| What's running? | `pi5system status` |
| Forgot a password | `pi5system passwords` |
| Change a password | edit `~/pi-server/secrets/passwords.env`, then `sudo pi5system install` (the chat site and Portainer keep the password you set inside them) |
| AI Hat shows "not found" | `sudo systemctl restart hailo-ollama-kick`, then `dmesg \| grep hailo` |
| NAS drive missing after restart | check the cable, then `sudo mount -a` |
| Pi feels slow | dashboard: temperature (cooler) and RAM (close big AI models) |
| Install logs | `ls /var/log/pi5system/` |

**Undo**: `sudo pi5system uninstall` (menu) or `sudo ./uninstall.sh --all`. Changed system files
come back from `/etc/pi5system/backups`; NAS files are never deleted.

## 11. Moving to a new boot drive

A full, bootable copy of the system drive can live on the NAS (for example
`~/NAS/Backups/pi5-boot-drive/<name>.img` plus a `.sha256` checksum). To move to a new drive (USB
SSD, bigger SD card):

1. Plug the new drive into the Pi with a USB adapter.
2. Open **Raspberry Pi Imager** on the Pi (`sudo apt install rpi-imager` if it's missing).
3. **Device**: Raspberry Pi 5. **Operating system**: scroll down, *Use custom*, pick the `.img` file.
   **Storage**: the new drive (check the size so you don't pick the NAS drive).
4. Click Next, answer **No** to "apply OS customisation", confirm, and wait for write + verify.
5. Shut down, **take the old SD card out** (both drives use the same names, so never boot with both
   in), connect the new drive, power on.

On the first boot the system grows to fill the whole new drive by itself. Everything (apps,
passwords, settings) is exactly as it was when the image was made. Keep the old SD card as a
spare until you're happy with the new drive.

From a PC instead: install Raspberry Pi Imager there, open `\\<pi>\NAS\Backups\pi5-boot-drive`, and
pick the image with *Use custom* (copying it to the PC first is faster than reading it over Wi-Fi).
