// What Plugin Picker knows about the plugins, and how a plugin gets into REAPER.
// Both programs only read and write small files in REAPER's Data/PluginPicker folder. Nothing listens on a network port.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { keyPicture } from "./images.mjs";

export const ALL = "All", INST = "Instruments", FAV = "Favorites", RECENT = "Recent";

function appData() {
	if (process.platform === "win32") return process.env.APPDATA || path.join(os.homedir(), "AppData", "Roaming");
	return path.join(os.homedir(), "Library", "Application Support");
}
function readText(file) { try { return fs.readFileSync(file, "utf8"); } catch { return null; } }

export class Library {
	dir = null; stamp = ""; plugins = []; byUid = new Map(); categories = []; crop = 0;
	#pictures = new Map(); #queue = Promise.resolve(); #n = 0;

	// a portable REAPER is announced by the script in this file
	#locate() {
		if (process.env.PLUGIN_PICKER_DATA) return process.env.PLUGIN_PICKER_DATA;
		const said = readText(path.join(appData(), "PluginPicker", "reaper.txt"))?.trim();
		const usual = path.join(appData(), "REAPER", "Data", "PluginPicker");
		return said && fs.existsSync(path.join(said, "view.tsv")) ? said : usual;
	}

	// true: something changed
	update() {
		const dir = this.#locate(), file = path.join(dir, "view.tsv");
		let st;
		try { st = fs.statSync(file); } catch { this.dir = dir; return false; }
		const stamp = `${file}|${st.mtimeMs}|${st.size}`;
		if (stamp === this.stamp) return false;
		const text = readText(file);
		if (!text) return false;
		this.dir = dir; this.stamp = stamp;
		const plugins = []; let fx = [], inst = [];
		for (const line of text.split("\n")) {
			const f = line.split("\t");
			if (f[0] === "O" && f[1] === "crop") this.crop = Number(f[2]) || 0;
			else if (f[0] === "C" && f[1] === "fx") fx = f[2] ? f[2].split("|") : [];
			else if (f[0] === "C" && f[1] === "inst") inst = f[2] ? f[2].split("|") : [];
			else if (f[0] === "P" && f.length >= 16) plugins.push({
				uid: f[1], name: f[2], vendor: f[3], cats: f[4].split("|"), has: f[6] === "1", w: Number(f[7]) || 0,
				ver: f[9], fav: f[10] === "1", hidden: f[11] === "1", uses: Number(f[12]) || 0, last: Number(f[13]) || 0, small: f[14],
			});
		}
		plugins.sort((a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: "base", numeric: true }));
		this.plugins = plugins; this.byUid = new Map(plugins.map((p) => [p.uid, p]));
		this.categories = [ALL, ...inst, ...fx, FAV, RECENT];
		return true;
	}

	inCategory(cat, onlyFav) {
		let l = this.plugins.filter((p) => !p.hidden && (!onlyFav || p.fav));
		if (cat === RECENT) return l.filter((p) => p.last).sort((a, b) => b.last - a.last).slice(0, 60);
		if (cat === FAV) return l.filter((p) => p.fav);
		if (cat !== ALL) l = l.filter((p) => p.cats.includes(cat));
		return [...l.filter((p) => p.fav), ...l.filter((p) => !p.fav)];
	}

	// what a category key holds. show: "all", "fav" or "own", the person's own list in their own order
	contents(s) {
		if (s.show === "own") return (s.list ?? []).map((uid) => this.byUid.get(uid)).filter(Boolean);
		return this.inCategory(s.category, s.show ? s.show === "fav" : s.onlyFav);
	}

	// the plugin whose picture stands for a category
	cover(s) {
		const chosen = s.cover && this.byUid.get(s.cover);
		if (chosen?.has) return chosen;
		const l = this.contents(s).filter((p) => p.has);
		if (s.show === "own") return l[0] ?? null;
		return l.find((p) => p.fav) ?? l.reduce((a, p) => (!a || p.uses > a.uses ? p : a), null);
	}

	picture(p) {
		if (!p?.has) return null;
		const key = `${p.uid}|${p.ver}|${this.crop}`;
		let pic = this.#pictures.get(key);
		if (!pic) {
			try {
				const buf = fs.readFileSync(p.small);
				pic = keyPicture(buf, p.w > 0 ? (this.crop * buf.readUInt32BE(16)) / p.w : 0);
			} catch { return null; }
			if (this.#pictures.size > 500) this.#pictures.delete(this.#pictures.keys().next().value);
			this.#pictures.set(key, pic);
		}
		return pic;
	}

	// "ok", "offline", "notrack" or "failed". One after the other: REAPER stands still while it loads a plugin.
	add(uid) {
		const job = this.#queue.then(() => this.#send(uid));
		this.#queue = job.catch(() => {});
		return job;
	}
	async #send(uid) {
		if (!this.dir) return "offline";
		const cmd = path.join(this.dir, "deck-command.txt"), reply = path.join(this.dir, "deck-reply.txt"), id = `${Date.now()}-${++this.#n}`;
		const wait = (ms) => new Promise((r) => setTimeout(r, ms));
		try {
			fs.rmSync(reply, { force: true });
			fs.writeFileSync(cmd + ".tmp", `${id}\n${uid}\n`);
			fs.renameSync(cmd + ".tmp", cmd);
		} catch { return "offline"; }
		for (let t = 0; fs.existsSync(cmd); t += 25) {
			if (t > 2500) { try { fs.unlinkSync(cmd); return "offline"; } catch { break; } }   // gone after all: REAPER has just taken it
			await wait(25);
		}
		for (let t = 0; t < 60000; t += 50) {
			const [rid, what] = (readText(reply) ?? "").trim().split("\t");
			if (rid === id) return what || "failed";
			await wait(50);
		}
		return "failed";
	}

	// lets the settings window in REAPER show which version is installed
	announce(version) { try { if (this.dir && readText(path.join(this.dir, "deck-version.txt")) !== version) fs.writeFileSync(path.join(this.dir, "deck-version.txt"), version); } catch {} }
}
