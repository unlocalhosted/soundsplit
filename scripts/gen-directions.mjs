// Builds docs/icons/directions.html (self-contained) and the per-direction SVG sources
// from docs/icons/directions/icons.js. Run: node scripts/gen-directions.mjs
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const src = join(root, 'docs/icons/directions/icons.js');
const SS = createRequire(import.meta.url)(src);

const tidy = (svg) => svg.replace(/data-part="([^"]+)"/g, 'id="$1" data-part="$1"').replace(/ role="img" aria-label="[^"]*"/, '');
let count = 0;
for (const dir of [...SS.GLASSES, ...SS.DIRS]) {
  const out = join(root, 'docs/icons/directions', dir.key);
  mkdirSync(out, { recursive: true });
  for (const ic of SS.ICONS) {
    const P = dir.key + '-' + ic.key;
    writeFileSync(join(out, ic.file + '.svg'), tidy(SS.render(dir, ic.key, { P })) + '\n');
    writeFileSync(join(out, ic.file + '-small.svg'), tidy(SS.render(dir, ic.key, { P: P + '-s', small: true })) + '\n');
    writeFileSync(join(out, ic.file + '-template.svg'), tidy(SS.render(dir, ic.key, { P: P + '-t', template: true })) + '\n');
    count += 3;
  }
}
const page = readFileSync(join(root, 'scripts/directions-page.html'), 'utf8')
  .replace('/*ICONS*/', () => readFileSync(src, 'utf8').replace("if (typeof module !== 'undefined') module.exports = SS;", ''));
writeFileSync(join(root, 'docs/icons/directions.html'), page);
console.log(`wrote ${count} svgs + docs/icons/directions.html`);
