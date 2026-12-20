#!/bin/bash
# CPU + memory stress test with a hard temperature cutoff (pi5system).
# Usage: stress-check.sh [SECONDS] [MAX_KHZ]     e.g. stress-check.sh 300 2600000
# Stops by itself at 73°C. Log: stress-HHMM.log next to this script.
DUR=${1:-300}; CAP=${2:-}; LIMIT=${LIMIT:-73000}
command -v stress-ng >/dev/null || { echo "stress-ng is not installed: sudo apt install stress-ng"; exit 1; }
if [[ -n $CAP ]]; then
  for c in /sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_max_freq; do echo "$CAP" | sudo tee "$c" >/dev/null; done
fi
LOG=$(dirname "$(readlink -f "$0")")/stress-$(date +%H%M).log
stress-ng --cpu 4 --cpu-method matrixprod --vm 1 --vm-bytes 256M --verify --timeout "${DUR}s" --metrics-brief >"$LOG.stress" 2>&1 &
SP=$!; MAX=0
echo "Stress test for ${DUR}s, stops at $((LIMIT / 1000))°C. Ctrl+C to stop early."
trap 'pkill -f stress-ng; exit 130' INT
while kill -0 $SP 2>/dev/null; do
  T=$(cat /sys/class/thermal/thermal_zone0/temp); F=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq)
  FAN=$(cat /sys/devices/platform/cooling_fan/hwmon/*/fan1_input 2>/dev/null || echo na)
  (( T > MAX )) && MAX=$T
  LINE="$(date +%T) temp=$((T / 1000)).$(((T % 1000) / 100)) freq=$((F / 1000)) fan=$FAN"
  echo "$LINE" >>"$LOG"; printf '\r  %s   ' "$LINE"
  if (( T >= LIMIT )); then echo; echo "STOP: reached $((LIMIT / 1000))°C" | tee -a "$LOG"; pkill -f stress-ng; fi
  sleep 2
done
wait $SP; RC=$?
echo
echo "DONE rc=$RC max_temp=$((MAX / 1000)).$(((MAX % 1000) / 100))" | tee -a "$LOG"
grep -E "failed|successful" "$LOG.stress" | sed 's/^stress-ng: info: *\[[0-9]*\] */  /' | tee -a "$LOG"
