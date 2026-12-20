// Pi Home: polls /api/status every 3 s and draws the page.
const $ = id => document.getElementById(id);
const gb = b => (b / 1e9).toFixed(b >= 1e11 ? 0 : 1) + " GB";
function level(p, warn, bad) { return p >= bad ? "bad" : p >= warn ? "warn" : "ok"; }
function setBar(el, pct, warn = 75, bad = 90) {
  el.style.width = Math.min(100, pct) + "%"; el.className = level(pct, warn, bad) === "ok" ? "" : level(pct, warn, bad);
}
function dur(s) { const d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60);
  return d ? `${d}d ${h}h` : h ? `${h}h ${m}m` : `${m}m`; }
function appUrl(a) { return `${location.protocol}//${location.hostname}:${a.port}${a.path || "/"}`; }
let drawn = false;
function drawApps(apps, cont) {
  const box = $("apps");
  if (!drawn) {
    box.innerHTML = apps.map((a, i) => `
      <div class="app"><div class="top"><div class="badge">${a.icon || "··"}</div>
        <div><div class="name">${a.name}</div><div class="state" id="st${i}">checking…</div></div></div>
        <p>${a.desc || ""}</p>
        ${a.port ? `<a class="btn" id="bt${i}" href="${appUrl(a)}" target="_blank" rel="noopener">Open</a>`
                 : `<span class="btn off">Runs in background</span>`}</div>`).join("");
    drawn = true;
  }
  apps.forEach((a, i) => {
    const c = cont[a.container], st = $("st" + i), bt = $("bt" + i);
    if (!c) { st.textContent = "not installed"; st.className = "state warn"; }
    else if (c.state === "running") { st.textContent = c.status.toLowerCase(); st.className = "state ok"; }
    else { st.textContent = c.state + " (start it in Containers)"; st.className = "state bad"; }
    if (bt) bt.classList.toggle("off", !c || c.state !== "running");
  });
}
async function tick() {
  try {
    const r = await fetch("/api/status", { cache: "no-store" });
    if (r.status === 401) return location.reload();
    const s = await r.json(), hw = s.hw;
    $("host").textContent = s.host;
    $("up").textContent = dur(hw.uptime); $("load").textContent = hw.load.join(" ");
    $("clock").textContent = new Date(s.time * 1000).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
    $("cpu").textContent = Math.round(s.cpu) + "%"; setBar($("cpub"), s.cpu, 80, 95);
    $("mhz").textContent = `${hw.mhz} MHz (max ${hw.cap})`;
    $("tmp").textContent = hw.temp.toFixed(1) + "°C"; $("tmp").className = "v " + level(hw.temp, 68, 74);
    setBar($("tmpb"), hw.temp / 85 * 100, 80, 87);
    $("fan").textContent = hw.fan == null ? "" : `fan ${hw.fan} rpm`;
    $("pwr").textContent = hw.watts == null ? "--" : hw.watts.toFixed(1) + " W"; setBar($("pwrb"), (hw.watts || 0) / 12 * 100, 101, 101);
    const mp = s.mem.used / s.mem.total * 100;
    $("ram").textContent = Math.round(mp) + "%"; $("rams").textContent = `${gb(s.mem.used)} / ${gb(s.mem.total)}`; setBar($("ramb"), mp);
    s.disks.forEach((d, i) => { const el = $("d" + i); if (!el) return; const p = d.used / d.total * 100;
      el.querySelector(".v").textContent = Math.round(p) + "%";
      el.querySelector(".s").textContent = `${gb(d.used)} / ${gb(d.total)}`; setBar(el.querySelector("i"), p); });
    $("hat").textContent = hw.hailo ? "ready" : "off"; $("hat").className = "v " + (hw.hailo ? "ok" : "warn");
    drawApps(s.apps, s.containers);
    $("note").textContent = "";
  } catch (e) { $("note").textContent = "lost connection, retrying…"; }
}
tick(); setInterval(tick, 3000);
