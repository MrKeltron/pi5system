#!/usr/bin/env python3
"""Pi Home dashboard: one page with live stats and a button for every app.
Plain Python standard library only. Runs in the 'dashboard' container.
Settings: apps.json (the app tiles). Password: DASH_PASS environment variable."""

import hashlib
import hmac
import http.client
import http.server
import json
import os
import secrets
import socket
import socketserver
import time
import urllib.parse

HOST = os.environ.get("HOSTNAME_OVERRIDE") or socket.gethostname()
HERE = os.path.dirname(os.path.abspath(__file__))
PASSWORD = os.environ.get("DASH_PASS", "")
SECRET = secrets.token_bytes(32)          # new on every restart = everyone logs in again
SESSION_DAYS = 30
DISKS = {"SD card": "/disks/sd", "NAS drive": "/disks/nas"}
_last_cpu = None


# ---------------------------------------------------------------- stats
def read(path, default=""):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return default


def cpu_percent():
    global _last_cpu
    parts = [int(x) for x in read("/proc/stat").splitlines()[0].split()[1:]]
    idle, total = parts[3] + parts[4], sum(parts)
    pct = 0.0
    if _last_cpu:
        di, dt = idle - _last_cpu[0], total - _last_cpu[1]
        pct = 100.0 * (1 - di / dt) if dt else 0.0
    _last_cpu = (idle, total)
    return round(pct, 1)


def memory():
    info = {}
    for line in read("/proc/meminfo").splitlines():
        k, v = line.split(":", 1)
        info[k] = int(v.split()[0]) * 1024
    total, avail = info.get("MemTotal", 0), info.get("MemAvailable", 0)
    return {"used": total - avail, "total": total}


def disks():
    out = []
    for name, path in DISKS.items():
        try:
            s = os.statvfs(path)
        except OSError:
            continue
        total, free = s.f_blocks * s.f_frsize, s.f_bavail * s.f_frsize
        out.append({"name": name, "used": total - free, "total": total})
    return out


def glob1(pattern_dir, name):
    try:
        for d in os.listdir(pattern_dir):
            p = os.path.join(pattern_dir, d, name)
            if os.path.exists(p):
                return p
    except OSError:
        pass
    return None


def hardware():
    temp = int(read("/sys/class/thermal/thermal_zone0/temp", "0")) / 1000
    fan_path = glob1("/sys/devices/platform/cooling_fan/hwmon", "fan1_input")
    fan = int(read(fan_path, "0")) if fan_path else None
    mhz = int(read("/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq", "0")) // 1000
    cap = int(read("/sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq", "0")) // 1000
    hailo = os.path.exists("/sys/class/hailo_chardev/hailo0") or bool(
        os.path.isdir("/sys/class/hailo_chardev") and os.listdir("/sys/class/hailo_chardev"))
    up = float(read("/proc/uptime", "0").split()[0])
    load = read("/proc/loadavg", "0 0 0").split()[:3]
    watts = None
    try:  # written every 2 s by pi-power-monitor.service on the host
        with open("/run/pi-power/power.json") as f:
            pw = json.load(f)
        if time.time() - pw.get("time", 0) < 15:
            watts = pw.get("watts")
    except (OSError, ValueError):
        pass
    return {"temp": round(temp, 1), "fan": fan, "mhz": mhz, "cap": cap, "watts": watts,
            "hailo": hailo, "uptime": int(up), "load": load}


class DockerConn(http.client.HTTPConnection):
    def __init__(self):
        super().__init__("localhost", timeout=5)

    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(5)
        self.sock.connect("/var/run/docker.sock")


def containers():
    try:
        c = DockerConn()
        c.request("GET", "/containers/json?all=1")
        data = json.loads(c.getresponse().read())
        c.close()
    except Exception:
        return {}
    out = {}
    for item in data:
        for n in item.get("Names", []):
            out[n.lstrip("/")] = {"state": item.get("State"), "status": item.get("Status")}
    return out


def apps():
    try:
        with open(os.path.join(HERE, "apps.json")) as f:
            return json.load(f)
    except Exception:
        return []


# ---------------------------------------------------------------- auth
def make_token():
    exp = str(int(time.time()) + SESSION_DAYS * 86400)
    sig = hmac.new(SECRET, exp.encode(), hashlib.sha256).hexdigest()
    return f"{exp}.{sig}"


def token_ok(tok):
    try:
        exp, sig = tok.split(".", 1)
        good = hmac.new(SECRET, exp.encode(), hashlib.sha256).hexdigest()
        return hmac.compare_digest(sig, good) and int(exp) > time.time()
    except Exception:
        return False


_fails = {}


# ---------------------------------------------------------------- web
class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "PiHome"

    def log_message(self, fmt, *args):
        pass

    def authed(self):
        if not PASSWORD:
            return True
        for part in self.headers.get("Cookie", "").split(";"):
            k, _, v = part.strip().partition("=")
            if k == "pihome" and token_ok(v):
                return True
        return False

    def send(self, code, body, ctype="text/html; charset=utf-8", headers=None):
        data = body if isinstance(body, bytes) else body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Frame-Options", "DENY")
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)

    def page(self, name):
        with open(os.path.join(HERE, "static", name), "rb") as f:
            return f.read().replace(b"{{HOST}}", HOST.encode())

    def do_GET(self):
        path = urllib.parse.urlparse(self.path).path
        if path == "/health":
            return self.send(200, "ok", "text/plain")
        if path in ("/style.css", "/app.js", "/favicon.svg"):
            ctype = {"css": "text/css", "js": "application/javascript",
                     "svg": "image/svg+xml"}[path.rsplit(".", 1)[1]]
            return self.send(200, self.page(path[1:]), ctype)
        if not self.authed():
            if path.startswith("/api/"):
                return self.send(401, '{"error":"login"}', "application/json")
            return self.send(200, self.page("login.html"))
        if path == "/":
            return self.send(200, self.page("index.html"))
        if path == "/api/status":
            body = {"host": HOST,
                    "time": int(time.time()), "cpu": cpu_percent(), "mem": memory(),
                    "disks": disks(), "hw": hardware(), "containers": containers(),
                    "apps": apps()}
            return self.send(200, json.dumps(body), "application/json")
        if path == "/logout":
            return self.send(302, "", headers={"Location": "/",
                             "Set-Cookie": "pihome=; Max-Age=0; Path=/; HttpOnly; SameSite=Lax"})
        self.send(404, "not found", "text/plain")

    def do_POST(self):
        path = urllib.parse.urlparse(self.path).path
        if path != "/login":
            return self.send(404, "not found", "text/plain")
        ip = self.client_address[0]
        recent = [t for t in _fails.get(ip, []) if t > time.time() - 300]
        if len(recent) >= 10:
            return self.send(429, "Too many tries. Wait 5 minutes.", "text/plain")
        length = min(int(self.headers.get("Content-Length", "0")), 4096)
        form = urllib.parse.parse_qs(self.rfile.read(length).decode())
        pw = form.get("password", [""])[0]
        if PASSWORD and hmac.compare_digest(pw.encode(), PASSWORD.encode()):
            _fails.pop(ip, None)
            return self.send(302, "", headers={
                "Location": "/",
                "Set-Cookie": f"pihome={make_token()}; Max-Age={SESSION_DAYS*86400}; Path=/; HttpOnly; SameSite=Lax"})
        _fails[ip] = recent + [time.time()]
        time.sleep(1)
        self.send(302, "", headers={"Location": "/?bad=1"})


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


if __name__ == "__main__":
    port = int(os.environ.get("PORT", "80"))
    print(f"Pi Home dashboard on port {port}", flush=True)
    Server(("0.0.0.0", port), Handler).serve_forever()
