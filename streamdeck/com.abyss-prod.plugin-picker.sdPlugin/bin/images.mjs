// Key pictures: reads a preview (PNG), cuts it to the key and darkens the part under the name. No dependencies.
import zlib from "node:zlib";

export const SIZE = 144;

export function decodePng(buf) {
	if (buf.length < 33 || buf.readUInt32BE(0) !== 0x89504e47) throw new Error("not a PNG");
	let at = 8, w = 0, h = 0, depth = 0, type = 0, palette = null;
	const parts = [];
	while (at + 8 <= buf.length) {
		const len = buf.readUInt32BE(at), id = buf.toString("latin1", at + 4, at + 8), d = buf.subarray(at + 8, at + 8 + len);
		if (id === "IHDR") {
			w = d.readUInt32BE(0); h = d.readUInt32BE(4); depth = d[8]; type = d[9];
			if ((depth !== 8 && depth !== 16) || d[12] !== 0 || w * h > 4e7) throw new Error("unsupported PNG");
		} else if (id === "PLTE") palette = d;
		else if (id === "IDAT") parts.push(d);
		else if (id === "IEND") break;
		at += len + 12;
	}
	const ch = { 0: 1, 2: 3, 3: 1, 4: 2, 6: 4 }[type], b = depth / 8, bpp = ch * b, row = w * bpp;
	const raw = zlib.inflateSync(Buffer.concat(parts)), px = Buffer.alloc(row * h);
	for (let y = 0; y < h; y++) {
		const f = raw[y * (row + 1)], s = y * (row + 1) + 1, o = y * row;
		for (let x = 0; x < row; x++) {
			const l = x >= bpp ? px[o + x - bpp] : 0, u = y ? px[o + x - row] : 0, c = x >= bpp && y ? px[o + x - row - bpp] : 0;
			let p = 0;
			if (f === 1) p = l;
			else if (f === 2) p = u;
			else if (f === 3) p = (l + u) >> 1;
			else if (f === 4) { const q = l + u - c, a = Math.abs(q - l), e = Math.abs(q - u), g = Math.abs(q - c); p = a <= e && a <= g ? l : e <= g ? u : c; }
			px[o + x] = raw[s + x] + p;
		}
	}
	const rgb = Buffer.alloc(w * h * 3);
	for (let i = 0; i < w * h; i++) {
		const s = i * bpp;
		let r, g, bl, a = 255;
		if (type === 3) { const k = px[s] * 3; r = palette[k]; g = palette[k + 1]; bl = palette[k + 2]; }
		else if (ch < 3) { r = g = bl = px[s]; if (ch === 2) a = px[s + b]; }
		else { r = px[s]; g = px[s + b]; bl = px[s + 2 * b]; if (ch === 4) a = px[s + 3 * b]; }
		rgb[i * 3] = (r * a) / 255; rgb[i * 3 + 1] = (g * a) / 255; rgb[i * 3 + 2] = (bl * a) / 255;
	}
	return { w, h, rgb };
}

const crcTable = Array.from({ length: 256 }, (_, n) => { for (let k = 0; k < 8; k++) n = n & 1 ? 0xedb88320 ^ (n >>> 1) : n >>> 1; return n >>> 0; });
function chunk(id, data) {
	const out = Buffer.alloc(data.length + 12);
	out.writeUInt32BE(data.length, 0); out.write(id, 4, "latin1"); data.copy(out, 8);
	let c = 0xffffffff;
	for (let i = 4; i < data.length + 8; i++) c = crcTable[(c ^ out[i]) & 255] ^ (c >>> 8);
	out.writeUInt32BE((c ^ 0xffffffff) >>> 0, data.length + 8);
	return out;
}
export function encodePng(w, h, rgb) {
	const head = Buffer.alloc(13);
	head.writeUInt32BE(w, 0); head.writeUInt32BE(h, 4); head[8] = 8; head[9] = 2;
	const raw = Buffer.alloc(h * (w * 3 + 1));
	for (let y = 0; y < h; y++) rgb.copy(raw, y * (w * 3 + 1) + 1, y * w * 3, (y + 1) * w * 3);
	return Buffer.concat([Buffer.from("89504e470d0a1a0a", "hex"), chunk("IHDR", head), chunk("IDAT", zlib.deflateSync(raw)), chunk("IEND", Buffer.alloc(0))]);
}

// cut: part of the height at the top that is window frame, not plugin
export function keyPicture(buf, cut) {
	const img = decodePng(buf), S = SIZE;
	const top = Math.min(Math.round(cut), img.h >> 1), sh = img.h - top, aspect = img.w / sh;
	// a wide plugin keeps more of its width and leaves room for the name; a tall one fills the key
	const dh = aspect <= 1.15 ? S : Math.round(S / Math.min(aspect, 1.55));
	const vw = Math.min(img.w, (sh * S) / dh), vh = Math.min(sh, (vw * dh) / S), x0 = (img.w - vw) / 2, y0 = top;
	const out = Buffer.alloc(S * S * 3, 13);
	for (let y = 0; y < dh; y++) {
		const ya = Math.floor(y0 + (y * vh) / dh), yb = Math.min(img.h, Math.max(ya + 1, Math.ceil(y0 + ((y + 1) * vh) / dh)));
		// darker towards the name
		const t = Math.max(0, (y - S * 0.5) / (S * 0.26)), k = 1 - 0.86 * Math.min(1, t) ** 1.4;
		for (let x = 0; x < S; x++) {
			const xa = Math.floor(x0 + (x * vw) / S), xb = Math.min(img.w, Math.max(xa + 1, Math.ceil(x0 + ((x + 1) * vw) / S)));
			let r = 0, g = 0, b = 0, n = 0;
			for (let j = ya; j < yb; j++) for (let i = xa; i < xb; i++) { const s = (j * img.w + i) * 3; r += img.rgb[s]; g += img.rgb[s + 1]; b += img.rgb[s + 2]; n++; }
			const o = (y * S + x) * 3;
			out[o] = 13 + (r / n - 13) * k; out[o + 1] = 13 + (g / n - 13) * k; out[o + 2] = 13 + (b / n - 13) * k;
		}
	}
	return "data:image/png;base64," + encodePng(S, S, out).toString("base64");
}

const svg = (s) => "data:image/svg+xml;charset=utf8," + encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" width="144" height="144" viewBox="0 0 144 144">${s}</svg>`);
const line = (d, c = "#fff") => `<path d="${d}" fill="none" stroke="${c}" stroke-width="9" stroke-linecap="round" stroke-linejoin="round"/>`;
export const BLANK = svg(`<rect width="144" height="144" fill="#000"/>`);
export const BACK = svg(`<rect width="144" height="144" fill="#1c1d20"/>${line("M62 48 L40 70 L62 92 M42 70 H88 Q104 70 104 86 V98")}`);
export const NEXT = svg(`<rect width="144" height="144" fill="#1c1d20"/>${line("M60 34 L84 58 L60 82")}`);
export const NOPICTURE = svg(`<rect width="144" height="144" fill="#1c1d20"/><rect x="34" y="28" width="76" height="50" rx="8" fill="none" stroke="#5c5f66" stroke-width="5"/><circle cx="56" cy="53" r="9" fill="none" stroke="#5c5f66" stroke-width="5"/><circle cx="88" cy="53" r="9" fill="none" stroke="#5c5f66" stroke-width="5"/>`);
