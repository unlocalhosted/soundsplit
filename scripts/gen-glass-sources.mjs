// Writes the layered Glass icon sources, Resources/Icons/Glass/*.svg, from shared geometry.
//   node scripts/gen-glass-sources.mjs && swift scripts/gen-icons.swift
//
// Schema (validated strictly by gen-icons.swift):
//   <svg viewBox="0 0 48 48" data-material="glass"> <title/> then one level of <g id="part">.
//   A part may carry data-anchor="x y" (pivot for squash/rotate), data-tint="accent|secondary|none",
//   data-sees="<part id>" (a body that shows that part through it, lensed; frost blurs it).
//   Inside a part: <path>/<circle>/<ellipse> with data-layer =
//     body       glass slab (fill geometry): gradient body, tint overlay, frost, rim light, shade
//     tube       glass tube along a centre line; needs stroke-width
//     detail     opaque inlay; needs data-tone="ink|amber|accent"
//     highlight  a fixed catch-light stroke; needs stroke-width
//     shadow     contact-shadow ellipse (the caustic is derived from it)
// Light is always top-left. Animatable part ids follow docs/icons/MOTION.md.
import { writeFileSync, mkdirSync, readdirSync, unlinkSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const { geo } = createRequire(import.meta.url)(join(root, 'docs/icons/directions/icons.js'));
const { sq, arc, circ, keyhole, f } = geo;
const outDir = join(root, 'Resources/Icons/Glass');
mkdirSync(outDir, { recursive: true });
for (const old of readdirSync(outDir)) if (old.endsWith('.svg')) unlinkSync(join(outDir, old));

const body = (d) => `<path data-layer="body" d="${d}"/>`;
const tube = (d, w) => `<path data-layer="tube" stroke-width="${w}" d="${d}"/>`;
const detail = (d, tone) => `<path data-layer="detail" data-tone="${tone}" d="${d}"/>`;
const hl = (d, w = 0.9) => `<path data-layer="highlight" stroke-width="${w}" d="${d}"/>`;
const shadow = (cx, cy, rx) => `<ellipse data-layer="shadow" cx="${f(cx)}" cy="${f(cy)}" rx="${f(rx)}" ry="2"/>`;
const corner = (x, y, r) => `M${f(x)} ${f(y + r)}Q${f(x)} ${f(y)} ${f(x + r)} ${f(y)}`;
const part = (id, inner, attrs = {}) =>
  `  <g id="${id}"${Object.entries(attrs).map(([k, v]) => ` data-${k}="${v}"`).join('')}>${inner}</g>\n`;
const write = (name, title, parts) => {
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48" data-material="glass">\n  <title>${title}</title>\n${parts.join('')}</svg>\n`;
  writeFileSync(join(outDir, name + '.svg'), svg);
};

// Shared vocabulary: source bead, path tube, receiver bar.
const source = (cx = 7, cy = 24) => part('source', body(circ(cx, cy, 4.6)) + hl(arc(cx, cy, 3.3, 200, 255)));
const receiver = (x = 43, y = 24, tint = 'accent') => part('receiver', tube(`M${x} ${y - 7}V${y + 7}`, 3.6), { anchor: `${x} ${y}`, tint });

/* ---------- devices ---------- */
write('device-headphones', 'Headphones', [
  part('shadow', shadow(25, 43.6, 19)),
  part('band', tube(arc(24, 25, 13, 180, 360), 4.4), { anchor: '24 25' }),
  part('cup-l', body(sq(13.4, 25.5, 6.2, 14, 2.6)) + body(sq(5, 22, 12, 20, 5.6)) + hl(corner(6.9, 23.9, 2.6)), { anchor: '11 42', sees: 'band' }),
  part('cup-r', body(sq(28.4, 25.5, 6.2, 14, 2.6)) + body(sq(31, 22, 12, 20, 5.6)) + hl(corner(32.9, 23.9, 2.6)), { anchor: '37 42', sees: 'band' }),
]);
const laptopBase = 'M7 33.6H41C42.6 33.6 44.6 35 45 36.6C45.2 37.6 44.6 38.4 43.4 38.4H4.6C3.4 38.4 2.8 37.6 3 36.6C3.4 35 5.4 33.6 7 33.6Z';
write('device-builtin', 'Built-in speakers', [
  part('shadow', shadow(25, 40.6, 21)),
  part('screen', body(sq(9, 10, 30, 22, 3.4)) + detail(sq(11.8, 12.8, 24.4, 16.4, 1.5), 'ink') + hl(corner(10.4, 11.4, 2.4)), { anchor: '24 32' }),
  part('base', body(laptopBase) + detail('M20.5 33.8h7c-.4 1-1.1 1.4-2 1.4h-3c-.9 0-1.6-.4-2-1.4Z', 'ink'), { anchor: '24 36' }),
]);
write('device-desk', 'Desk audio', [
  part('shadow', shadow(25, 40.6, 20)),
  part('box', body(sq(4.5, 15, 39, 22, 5.4)) + detail(circ(12.5, 26, 1.8), 'accent') + hl(corner(6.2, 16.8, 3)), { anchor: '24 37' }),
  part('knob', body(circ(31, 26, 6.6)) + detail('M31 20.8V24.6', 'ink').replace('data-layer="detail"', 'data-layer="detail"') + hl(arc(31, 26, 5, 200, 250)), { anchor: '31 26', sees: 'box' }),
]);
write('device-display', 'Display', [
  part('shadow', shadow(25, 42.4, 12)),
  part('stand', tube('M24 32.5V39', 3.4) + tube('M17 40.4H31', 3.4)),
  part('screen', body(sq(6, 8, 36, 24, 3.4)) + detail(sq(8.8, 10.8, 30.4, 18.4, 1.5), 'ink') + hl(corner(7.4, 9.4, 2.4)), { anchor: '24 20' }),
]);
write('device-wireless', 'Wireless speaker', [
  part('shadow', shadow(25, 43.6, 11)),
  part('arc-1', tube(arc(24, 24, 7.5, 222, 318), 3.2), { anchor: '24 24' }),
  part('arc-2', tube(arc(24, 24, 13.5, 228, 312), 3.2), { anchor: '24 24' }),
  part('body', body(sq(15.5, 21, 17, 21.6, 6)) + detail(circ(24, 33.4, 3.6), 'ink') + hl(corner(17.2, 22.8, 3)), { anchor: '24 42' }),
]);
write('device-combined', 'Combined output', [
  part('shadow', shadow(25, 43.4, 17)),
  part('square-a', body(sq(6, 7, 23, 23, 5.4)) + hl(corner(7.8, 8.8, 3)), { anchor: '17.5 18.5' }),
  part('square-b', body(sq(19, 18, 23, 23, 5.4)) + detail(sq(19, 18, 10, 12, 2.2), 'accent') + hl(corner(20.8, 19.8, 3)), { anchor: '30.5 29.5', sees: 'square-a' }),
]);
write('device-speaker', 'Speaker', [
  part('shadow', shadow(25, 43.6, 13)),
  part('cabinet', body(sq(12.5, 5, 23, 37, 5.6)) + detail(circ(24, 13.6, 2.3), 'ink') + hl(corner(14.2, 6.8, 3)), { anchor: '24 42' }),
  part('woofer', body(circ(24, 29, 7.2)) + detail(circ(24, 29, 2.6), 'ink') + hl(arc(24, 29, 5.6, 200, 250)), { anchor: '24 29', sees: 'cabinet' }),
]);

/* ---------- following, flow and row states ---------- */
write('same-as-mac', 'Same as Mac', [
  part('trunk', tube('M4 31H38', 3.4), { tint: 'none' }),
  part('branch', tube('M4 16C13 16 15 31 25 31', 3.4), { anchor: '25 31' }),
  receiver(43, 31),
]);
write('flow', 'Sound path', [
  part('path', tube('M13 24H37', 3.4), { tint: 'accent' }),
  source(), receiver(),
]);
write('status-ready', 'Ready', [
  part('path', tube('M13 24H37', 3.4), { tint: 'accent' }),
  source(), receiver(),
]);
write('status-live', 'Sound is playing', [
  part('shadow', shadow(24, 43.4, 13)),
  part('wave-1', tube(arc(12.5, 24, 10.5, -41, 41), 3.8), { anchor: '12.5 24' }),
  part('wave-2', tube(arc(12.5, 24, 17.5, -41, 41), 3.5), { anchor: '12.5 24' }),
  part('wave-3', tube(arc(12.5, 24, 24.5, -41, 41), 3.2), { anchor: '12.5 24' }),
  part('source', body(circ(12.5, 24, 4.9)) + hl(arc(12.5, 24, 3.5, 200, 255))),
]);
write('status-paused', 'Paused', [
  part('path-in', tube('M13 24H17.5', 3.4)),
  part('path-out', tube('M31 24H37', 3.4)),
  part('bars', tube('M21.5 16.5V31.5', 3.6) + tube('M27 16.5V31.5', 3.6), { anchor: '24.25 24', tint: 'none' }),
  source(), receiver(),
]);
write('status-attention', 'Waiting for the device', [
  ...[14, 19.5, 25, 30.5].map((x, i) => part(`dot-${i + 1}`, body(circ(x, 24, 1.9)))),
  source(), receiver(),
]);
write('status-error', 'Needs you', [
  part('path-in', tube('M13 24H18', 3.4), { anchor: '18 24' }),
  part('path-out', tube('M30 24H37', 3.4), { anchor: '30 24' }),
  part('cross', tube('M20.5 19.5L27.5 28.5M27.5 19.5L20.5 28.5', 3.4), { anchor: '24 24', tint: 'none' }),
  source(), receiver(),
]);

/* ---------- permission and brand ---------- */
const lockBody = body(sq(13.5, 21.5, 21, 17, 4.6)) + hl(corner(15.2, 23.2, 2.8));
const keyholeInlay = detail(keyhole(24, 28.4, 2.3, 34.2, 1.7), 'amber');
write('lock', 'Blocked by macOS', [
  part('path', tube('M3 30H45', 3.4), { tint: 'none' }),
  part('shadow', shadow(25, 41.4, 12)),
  part('shackle', tube('M18.6 24V16.4A5.4 5.4 0 0 1 29.4 16.4V24', 3.4), { anchor: '18.6 24', tint: 'none' }),
  part('body', lockBody, { sees: 'path', tint: 'none' }),
  part('keyhole', keyholeInlay),
]);
write('lock-open', 'Allowed', [
  part('path', tube('M3 30H45', 3.4), { tint: 'none' }),
  part('shadow', shadow(25, 41.4, 12)),
  part('shackle', tube('M18.6 19V11.4A5.4 5.4 0 0 1 29.4 11.4V14.5', 3.4), { anchor: '18.6 19', tint: 'none' }),
  part('body', lockBody, { sees: 'path', tint: 'none' }),
  part('keyhole', keyholeInlay),
]);
write('app-mark', 'SoundSplit', [
  part('shadow', shadow(25, 43.6, 19)),
  part('path-lower', tube('M23.6 24C29.2 24 29 35.4 35 35.4H44', 4.4), { tint: 'secondary' }),
  part('path-upper', tube('M23.6 24C29.2 24 29 12.6 35 12.6H44', 4.4)),
  part('wave', tube('M4 24C6 24 7 12.5 10.5 12.5S14.6 35.5 18 35.5C20.3 35.5 21 24 23.6 24', 4.6), { tint: 'none' }),
]);
/* ---------- controls ---------- */
// The volume knob (AppRowVolume): an outer frosted ring with grip ridges, an inner cap, a pointer.
// `grip` and `pointer` turn about the centre with the value (−135° at 0 % → +135° at 100 %);
// `ring` and `cap` stay put, so their catch-lights keep the top-left light while the knob turns.
const ridges = (cx, cy, r0, r1, n) => Array.from({ length: n }, (_, i) => {
  const a = (i / n) * 2 * Math.PI;
  return `M${f(cx + r0 * Math.cos(a))} ${f(cy + r0 * Math.sin(a))}L${f(cx + r1 * Math.cos(a))} ${f(cy + r1 * Math.sin(a))}`;
}).join('');
write('volume-knob', 'Volume knob', [
  part('shadow', shadow(24.6, 44.4, 14)),
  part('ring', body(circ(24, 24, 18.5)) + hl(arc(24, 24, 16.8, 196, 258)), { anchor: '24 24' }),
  part('grip', hl(ridges(24, 24, 15.6, 17.6, 24), 0.7), { anchor: '24 24', tint: 'none' }),
  part('cap', body(circ(24, 24, 13)) + hl(arc(24, 24, 11.2, 200, 252), 0.8), { anchor: '24 24', sees: 'ring' }),
  // The pointer is an opaque inlay so the value reads at rest, through any frost.
  part('pointer', detail('M22.6 13.4a1.4 1.4 0 0 1 2.8 0v5.6a1.4 1.4 0 0 1 -2.8 0Z', 'ink'), { anchor: '24 24', tint: 'none' }),
]);
console.log('wrote Resources/Icons/Glass');
