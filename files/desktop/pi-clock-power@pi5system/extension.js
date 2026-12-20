// Pi Clock & Power
// - a clock card on the desktop (bottom-right) with live watts, CPU temperature and speed
// - a top-bar item "⚡ 3.1 W · 61°" whose menu has the same readout plus Lock / Restart / Shut down
// Power numbers come from /run/pi-power/power.json, written by pi-power-monitor.service.

import GLib from 'gi://GLib';
import GObject from 'gi://GObject';
import St from 'gi://St';
import Clutter from 'gi://Clutter';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PanelMenu from 'resource:///org/gnome/shell/ui/panelMenu.js';
import * as PopupMenu from 'resource:///org/gnome/shell/ui/popupMenu.js';
import * as SystemActions from 'resource:///org/gnome/shell/misc/systemActions.js';

const POWER_FILE = '/run/pi-power/power.json';
const decoder = new TextDecoder();

function readText(path) {
    try {
        const [ok, bytes] = GLib.file_get_contents(path);
        return ok ? decoder.decode(bytes) : null;
    } catch (e) {
        return null;
    }
}

function readStats() {
    const s = {watts: null, temp: null, mhz: null};
    const p = readText(POWER_FILE);
    if (p) {
        try {
            const j = JSON.parse(p);
            if (Date.now() / 1000 - j.time < 15) s.watts = j.watts;
        } catch (e) { /* half-written file: skip this round */ }
    }
    const t = readText('/sys/class/thermal/thermal_zone0/temp');
    if (t) s.temp = parseInt(t) / 1000;
    const f = readText('/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq');
    if (f) s.mhz = Math.round(parseInt(f) / 1000);
    return s;
}

const tempClass = t => t === null ? '' : t >= 72 ? 'pcp-bad' : t >= 65 ? 'pcp-warn' : 'pcp-ok';
const fmtW = w => w === null ? '--' : w.toFixed(1);

// Big clock + stats block, used on the desktop and inside the menu.
function buildReadout(withHeader) {
    const box = new St.BoxLayout({vertical: true});
    const r = {box};
    if (withHeader)
        box.add_child(new St.Label({text: `==> ${GLib.get_host_name()}`, style_class: 'pcp-head'}));
    const timeRow = new St.BoxLayout();
    r.time = new St.Label({style_class: 'pcp-time'});
    r.ampm = new St.Label({style_class: 'pcp-ampm'});
    timeRow.add_child(r.time);
    timeRow.add_child(r.ampm);
    box.add_child(timeRow);
    r.date = new St.Label({style_class: 'pcp-date'});
    box.add_child(r.date);
    const row = new St.BoxLayout({style_class: 'pcp-row'});
    const cell = (key) => {
        const c = new St.BoxLayout({vertical: true});
        c.add_child(new St.Label({text: key, style_class: 'pcp-k'}));
        const v = new St.Label({style_class: 'pcp-v'});
        c.add_child(v);
        row.add_child(c);
        return v;
    };
    r.watts = cell('POWER');
    r.temp = cell('TEMP');
    r.mhz = cell('CPU');
    box.add_child(row);
    return r;
}

function updateClock(r) {
    const now = GLib.DateTime.new_now_local();
    r.time.text = now.format('%-I:%M');
    r.ampm.text = now.format('%p');
    r.date.text = now.format('%A, %B %-d');
}

function updateStats(r, s) {
    r.watts.text = `${fmtW(s.watts)} W`;
    r.watts.style_class = 'pcp-v pcp-cyan';
    r.temp.text = s.temp === null ? '--' : `${s.temp.toFixed(1)}°C`;
    r.temp.style_class = `pcp-v ${tempClass(s.temp)}`;
    r.mhz.text = s.mhz === null ? '--' : `${s.mhz} MHz`;
}

const Indicator = GObject.registerClass(
class PiClockPowerIndicator extends PanelMenu.Button {
    _init() {
        super._init(0.5, 'Pi Clock & Power');
        this._label = new St.Label({text: '⚡ --', y_align: Clutter.ActorAlign.CENTER, style_class: 'pcp-panel'});
        this.add_child(this._label);

        const item = new PopupMenu.PopupBaseMenuItem({reactive: false, can_focus: false});
        this.readout = buildReadout(true);
        this.readout.box.add_style_class_name('pcp-menu');
        item.add_child(this.readout.box);
        this.menu.addMenuItem(item);
        this.menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());

        const actions = SystemActions.getDefault();
        this.menu.addAction('Lock screen', () => actions.activateLockScreen());
        this.menu.addAction('Restart…', () => actions.activateRestart());
        this.menu.addAction('Shut down…', () => actions.activatePowerOff());
    }

    setStats(s) {
        this._label.text = `⚡ ${fmtW(s.watts)} W · ${s.temp === null ? '--' : Math.round(s.temp)}°`;
        this._label.style_class = `pcp-panel ${tempClass(s.temp)}`;
        updateStats(this.readout, s);
    }
});

export default class PiClockPowerExtension extends Extension {
    enable() {
        this._indicator = new Indicator();
        Main.panel.addToStatusArea(this.uuid, this._indicator, 0, 'right');

        this._desk = buildReadout(true);
        this._card = new St.Bin({style_class: 'pcp-desk', child: this._desk.box, reactive: false});
        Main.layoutManager._backgroundGroup.add_child(this._card);
        this._monitorsId = Main.layoutManager.connect('monitors-changed', () => this._place());
        this._card.connect('notify::allocation', () => this._placeLater());

        this._tick();
        this._clockId = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 1, () => {
            this._tick();
            return GLib.SOURCE_CONTINUE;
        });
        this._place();
    }

    _tick() {
        updateClock(this._desk);
        updateClock(this._indicator.readout);
        this._n = (this._n ?? 0) + 1;
        if (this._n % 2 === 1) {
            const s = readStats();
            updateStats(this._desk, s);
            this._indicator.setStats(s);
        }
    }

    _placeLater() {
        if (this._placeId) return;
        this._placeId = GLib.idle_add(GLib.PRIORITY_DEFAULT_IDLE, () => {
            this._placeId = 0;
            this._place();
            return GLib.SOURCE_REMOVE;
        });
    }

    _place() {
        const m = Main.layoutManager.primaryMonitor;
        if (!m || !this._card) return;
        const margin = 36;
        const [w, h] = [this._card.width, this._card.height];
        const x = m.x + m.width - w - margin;
        const y = m.y + m.height - h - margin - 60; // stay clear of the dock if it sits at the bottom
        if (this._card.x !== x || this._card.y !== y) this._card.set_position(x, y);
    }

    disable() {
        if (this._clockId) GLib.source_remove(this._clockId);
        if (this._placeId) GLib.source_remove(this._placeId);
        this._clockId = this._placeId = 0;
        if (this._monitorsId) Main.layoutManager.disconnect(this._monitorsId);
        this._monitorsId = 0;
        this._card?.destroy();
        this._card = this._desk = null;
        this._indicator?.destroy();
        this._indicator = null;
    }
}
