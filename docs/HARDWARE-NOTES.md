# Hardware notes

Real measurements from the Pi 5 (8 GB) this project was built on: Ubuntu 26.04, kernel 7.0,
active cooler, AI HAT+ 2 (Hailo-10H) fitted above the CPU, Wi-Fi only.

## Cooling

| Test (stress-ng matrixprod on 4 cores + memory) | Result |
|---|---|
| 2.4 GHz, cooler before re-pasting | 73.8°C after 31 s |
| 2.4 GHz, after fresh thermal paste, AI Hat idle | 68.8°C plateau after 5 min, fan ~7,400 rpm |
| 2.6 GHz, AI Hat running | 73°C after ~45 s |
| 2.8 GHz | 73°C after 16 s |
| 3.0 GHz | 73°C after 4 s |

Lessons:

- Thermal paste and cooler seating matter more than anything else. Check the protective film is off.
- The AI Hat sits right above the CPU cooler and blocks some airflow; its chip also adds heat.
  Idle temperature went from ~43°C to ~60°C once the Hat's firmware was running.
- All-core load at 2.6 GHz with the temperature guard on settles around 1.6 GHz after a few
  minutes on this cooler; short bursts (opening apps, a page load, one AI answer) run at 2.6 GHz.
  That is why the guard plus a modest overclock gives a snappier feel without risking 75°C+.

## Overclock

- 3.2 GHz (previous setup): stress-ng workers crashed with SIGSEGV, so it is unstable here.
- 3.0 / 2.8 GHz: no errors in short runs, but too hot to sustain on this cooler.
- **2.6 GHz: chosen.** 8 minutes at full load, zero errors, peak 73.8°C with the guard working.
- The Pi 5's firmware raises the core voltage by itself as the speed goes up (0.84 V at 2.4 GHz,
  0.88 V at 2.6, 0.91 V at 2.8, 0.94 V at 3.0), so no `over_voltage` setting is needed.

## GPU

"GPU at 100%" in desktop monitors is misleading on the Pi 5. Measured directly from the V3D
driver's own counters (`/sys/devices/platform/axi/1002000000.v3d/gpu_stats`), the GPU was about
24% busy on a 1080p desktop, mostly the GNOME shell itself, the system monitor app (which redraws
graphs constantly) and Electron apps. glmark2 (720p, off-screen) scored 344 at the stock 960 MHz.

`gpu_freq=1000` (+4%) ran 8 minutes of glmark2 with no GPU errors or throttling, peaking at 65°C,
so it is a safe small bump; it will not fix a desktop that feels slow, since the GPU is rarely the
bottleneck.

## AI HAT+ 2 boot hang

With the Hailo driver installed normally, the kernel loaded it from the early-boot image
(initramfs), where its firmware files don't exist. It then failed (error -2), and on a later boot
loading it during early hardware detection froze the boot entirely. Fix used by pi5system:

1. Keep the driver out of the early-boot image (`/etc/dracut.conf.d/90-hailo.conf`).
2. Blacklist automatic loading (`/etc/modprobe.d/hailo-blacklist.conf`).
3. `hailo-ollama-kick.service` loads the driver after Docker is up, waits for `/dev/hailo0`, and
   starts the Hailo model server if Docker gave up on it while the device didn't exist yet.

Note: on Ubuntu for Raspberry Pi, a rebuilt boot image is first tried with a test boot
("next reboot will boot twice"); if that test boot hangs, the Pi falls back to the old image.

## Memory

An 8 GB Pi running GNOME, desktop apps (browser, Electron apps) and all the containers sits at ~4.2 GB used
before any AI model loads. A 4B CPU model (~3.5 GB with its context) pushed it over the edge and
the whole system froze (Wi-Fi timeouts, desktop unresponsive) instead of killing one process.
Fixes used by pi5system:

- zram: 4 GB of compressed swap in RAM, high priority, `vm.swappiness=100`.
- Ollama capped at 3.5 GB (`mem_limit` and `memswap_limit`), Open WebUI at 1.5 GB, so the kernel
  stops the AI app instead of freezing the Pi.
- Default CPU model 2B instead of 4B, 4K context, models unloaded after 5 idle minutes.

The 4B model also ran at only ~2 tokens/s once the CPU throttled; the AI Hat runs a 1.5B model at
~7 tokens/s without loading the CPU.

## Power

The Pi 5's PMIC reports current and voltage for each power rail (`vcgencmd pmic_read_adc`,
root only). `pi-power-monitor` sums volts x amps every 2 seconds into
`/run/pi-power/power.json` for the dashboard and widget. Typical: ~3 W idle, ~8-10 W under full
CPU load. USB devices and drives are not included.
