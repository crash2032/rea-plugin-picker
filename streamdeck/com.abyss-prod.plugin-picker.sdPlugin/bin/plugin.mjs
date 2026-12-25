// Plugin Picker for Stream Deck: a key for one plugin, or for a category that opens like a folder.
import { readFileSync } from "node:fs";
import { BACK, BLANK, NEXT, NOPICTURE } from "./images.mjs";
import { Library } from "./library.mjs";

const ID = "com.abyss-prod.plugin-picker", PLUGIN = ID + ".plugin", CATEGORY = ID + ".category", SLOT = ID + ".slot";
// folder layouts that come with this plugin, by device type
const PROFILES = { 0: "standard", 1: "mini", 2: "xl", 7: "plus", 9: "neo", 13: "plus-xl" };
const args = {};
for (let i = 2; i + 1 < process.argv.length; i += 2) args[process.argv[i].replace(/^-/, "")] = process.argv[i + 1];
const version = JSON.parse(readFileSync(new URL("../manifest.json", import.meta.url), "utf8")).Version;

const lib = new Library();
const devices = new Map(JSON.parse(args.info || "{}").devices?.map((d) => [d.id, d]) ?? []);
const keys = new Map();            // context -> { action, device, settings, col, row, multi }
let folders = {};                  // device -> { ctx, s, page }: the category key that was opened, its settings, the page shown
let edited = {};                   // category key -> settings changed from inside its folder; stored in the key when it is on the device again
let down = null, inspector = null;

const ws = new WebSocket(`ws://127.0.0.1:${args.port}`);
const send = (event, context, payload, more) => ws.send(JSON.stringify({ event, context, ...(payload !== undefined && { payload }), ...more }));
const log = (message) => send("logMessage", undefined, { message });

// a name on at most two lines; a maker's name in front ("UADx Pultec EQP-1A") goes when there is no room for it
export function wrap(name, vendor = "", n = 10) {
	const lines = [""], words = name.replace(/([/_])/g, "$1 ").split(/\s+/);
	if (words.length > 2 && name.length > 2 * n && vendor.toLowerCase().includes(words[0].toLowerCase())) words.shift();
	for (const w of words) {
		const l = lines.at(-1);
		if (!l) lines[lines.length - 1] = w;
		else if ((l + " " + w).length <= n) lines[lines.length - 1] = l + " " + w;
		else lines.push(w);
	}
	const cut = (s) => (s.length > n + 2 ? s.slice(0, n) + "…" : s);
	if (lines.length > 2) lines.splice(1, lines.length, lines[1].length + 1 < n ? lines[1] + "…" : lines[1]);
	return lines.map(cut).join("\n");
}

function show(ctx, image, title) {
	const k = keys.get(ctx);
	if (!k) return;
	if (k.image !== image) { k.image = image; send("setImage", ctx, { image, target: 0 }); }
	if (k.title !== title) { k.title = title; send("setTitle", ctx, { title, target: 0 }); }
}
const showPlugin = (ctx, p) => show(ctx, lib.picture(p) ?? NOPICTURE, wrap(p.name, p.vendor));

// The folder keys on a device, in reading order. A key that was deleted or replaced in the Stream Deck app leaves no gap.
const slots = (device) => [...keys.values()].filter((k) => k.action === SLOT && k.device === device).sort((a, b) => a.row - b.row || a.col - b.col);

// what a key of an open folder shows
function slot(k, all = slots(k.device)) {
	const f = folders[k.device], i = all.indexOf(k), room = all.length - 1;
	if (i === 0) return { back: true };
	if (!f || i < 0) return {};
	const list = lib.contents(f.s);
	if (room < 2) return { plugin: list[i - 1] };
	if (list.length <= room) return { plugin: list[i - 1] };
	const per = room - 1, pages = Math.ceil(list.length / per);
	f.page %= pages;
	if (i === room) return { next: true, page: f.page + 1, pages };
	return { plugin: list[f.page * per + i - 1] };
}

function draw(ctx) {
	const k = keys.get(ctx);
	if (!k || k.multi) return;
	const s = k.settings;
	if (k.action === PLUGIN) {
		const p = lib.byUid.get(s.uid);
		if (p) showPlugin(ctx, p);
		else show(ctx, NOPICTURE, s.name ? wrap(s.name) : "Choose\nplugin");
	} else if (k.action === CATEGORY) {
		if (!s.category) show(ctx, NOPICTURE, "Choose\ncategory");
		else show(ctx, lib.picture(lib.cover(s)) ?? NOPICTURE, wrap(s.category));
	} else if (k.action === SLOT) {
		const c = slot(k);
		if (c.back) show(ctx, BACK, "");
		else if (c.next) show(ctx, NEXT, `${c.page} / ${c.pages}`);
		else if (c.plugin) showPlugin(ctx, c.plugin);
		else show(ctx, BLANK, "");
	}
}
const drawAll = (device) => { for (const [ctx, k] of keys) if (!device || k.device === device) draw(ctx); };
// folder keys come and go one after another: wait for the last one
const timers = {};
function drawSoon(device) { clearTimeout(timers[device]); timers[device] = setTimeout(() => drawAll(device), 30); }
const saveFolders = () => send("setGlobalSettings", args.pluginUUID, { folders, edited });
const leave = (device) => send("switchToProfile", args.pluginUUID, {}, { device });

async function add(ctx, uid, name) {
	if (!uid) return send("showAlert", ctx);
	const device = keys.get(ctx)?.device, inFolder = keys.get(ctx)?.action === SLOT;
	const result = await lib.add(uid);
	if (result === "ok") {
		send("showOk", ctx);
		if (inFolder && folders[device]?.s.leave) leave(device);
		return;
	}
	log(`${name ?? uid}: ${result}`);
	send("showAlert", ctx);
	const hint = { offline: "Open\nREAPER", notrack: "Select\na track" }[result], k = keys.get(ctx);
	if (hint && k && !k.multi) { show(ctx, k.image, hint); setTimeout(() => draw(ctx), 2500); }
}

function open(ctx, k) {
	const s = k.settings, type = devices.get(k.device)?.type;
	if (!s.category) return send("showAlert", ctx);
	if (!(type in PROFILES)) { log(`No folder layout for device type ${type}`); return send("showAlert", ctx); }
	folders[k.device] = { ctx, s, page: 0 };
	saveFolders();
	send("switchToProfile", args.pluginUUID, { profile: "profiles/" + PROFILES[type] }, { device: k.device });
	drawAll(k.device);
}

function press(ctx, k) {
	if (k.action === PLUGIN) return add(ctx, k.settings.uid, k.settings.name);
	if (k.action !== SLOT) return;
	const c = slot(k);
	if (c.next) { folders[k.device].page++; saveFolders(); drawAll(k.device); }
	else if (c.plugin) add(ctx, c.plugin.uid, c.plugin.name);
}
// Keys that change the layout act when they are let go, so that the release does not reach the key that takes their place.
function release(ctx, k) {
	if (k.action === CATEGORY) open(ctx, k);
	else if (k.action === SLOT && slot(k).back) leave(k.device);
}

// What the inspector needs. For a key inside a folder that is the folder, so that it can be edited in place.
function tell() {
	if (!inspector) return;
	const k = keys.get(inspector.ctx), size = devices.get(k?.device)?.size ?? { columns: 4, rows: 2 }, inFolder = k?.action === SLOT;
	send("sendToPropertyInspector", inspector.ctx, {
		categories: lib.categories,
		plugins: lib.plugins.map((p) => ({ uid: p.uid, name: p.name, vendor: p.vendor, cats: p.cats, fav: p.fav, has: p.has, hidden: p.hidden })),
		room: (inFolder ? slots(k.device).length : size.columns * size.rows) - 1,
		...(inFolder && { folder: folders[k.device]?.s ?? {}, here: slot(k).plugin?.uid }),
	}, { action: inspector.action });
}
function editFolder(device, s) {
	const f = folders[device];
	if (!f || !s?.category) return;
	f.s = s; edited[f.ctx] = s;
	saveFolders(); drawAll(device);
}

const on = {
	willAppear(m) {
		const p = m.payload, c = p.coordinates ?? {};
		keys.set(m.context, { action: m.action, device: m.device, settings: p.settings ?? {}, col: c.column ?? 0, row: c.row ?? 0, multi: !!p.isInMultiAction });
		const s = m.action === CATEGORY && edited[m.context];
		if (s) { keys.get(m.context).settings = s; send("setSettings", m.context, s); delete edited[m.context]; saveFolders(); }
		if (m.action === SLOT) drawSoon(m.device); else draw(m.context);
	},
	willDisappear(m) {
		const k = keys.get(m.context);
		keys.delete(m.context);
		if (down === m.context) down = null;
		if (k?.action === SLOT) drawSoon(k.device);
	},
	didReceiveSettings(m) { const k = keys.get(m.context); if (k) { k.settings = m.payload.settings ?? {}; draw(m.context); } },
	didReceiveGlobalSettings(m) {
		if (Object.keys(folders).length) return;
		const g = m.payload.settings ?? {};
		edited = { ...g.edited, ...edited };
		for (const [d, f] of Object.entries(g.folders ?? {})) if (f.s) folders[d] = f;
		drawAll();
	},
	keyDown(m) {
		down = m.context;
		const k = keys.get(m.context) ?? { action: m.action, device: m.device, settings: m.payload.settings ?? {}, multi: true };
		press(m.context, k);
	},
	keyUp(m) { const k = keys.get(m.context); if (k && down === m.context) release(m.context, k); down = null; },
	deviceDidConnect(m) { devices.set(m.device, { id: m.device, ...m.deviceInfo }); drawAll(m.device); },
	deviceDidChange(m) { devices.set(m.device, { id: m.device, ...m.deviceInfo }); drawAll(m.device); },
	propertyInspectorDidAppear(m) { inspector = { ctx: m.context, action: m.action }; tell(); },
	propertyInspectorDidDisappear(m) { if (inspector?.ctx === m.context) inspector = null; },
	sendToPlugin(m) {
		if (m.payload?.event === "list") { inspector = { ctx: m.context, action: m.action }; tell(); }
		if (m.payload?.event === "folder") editFolder(m.device ?? keys.get(m.context)?.device, m.payload.settings);
	},
};

lib.update();
ws.addEventListener("open", () => {
	ws.send(JSON.stringify({ event: args.registerEvent, uuid: args.pluginUUID }));
	send("getGlobalSettings", args.pluginUUID);
	lib.announce(version);
	setInterval(() => { if (lib.update()) { lib.announce(version); drawAll(); tell(); } }, 1000);
});
ws.addEventListener("message", (e) => { const m = JSON.parse(e.data); on[m.event]?.(m); });
ws.addEventListener("close", () => process.exit());
ws.addEventListener("error", () => process.exit(1));
