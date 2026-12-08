#!/usr/bin/env node
/**
 * WCAG contrast for the palette in `src/styles/tokens.css`, both themes.
 *
 * Node only, no dependencies: the numbers come from the file the app ships, so
 * a colour change that hurts contrast fails here before it reaches a window.
 *
 *   node scripts/contrast.mjs
 *
 * Exits 1 when a pair falls under its floor: 4.5:1 for body text, 3:1 for large
 * text (>= 24px, or >= 18.66px bold).
 */

import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const css = readFileSync(join(here, '..', 'src', 'styles', 'tokens.css'), 'utf8');

/** Every `--name: #rrggbb;` inside one selector's block. */
function palette(selector) {
  const start = css.indexOf(selector);
  if (start < 0) throw new Error(`tokens.css has no ${selector}`);
  const open = css.indexOf('{', start);
  const close = css.indexOf('}', open);
  const block = css.slice(open + 1, close);
  const values = {};
  for (const match of block.matchAll(/--([a-z0-9-]+)\s*:\s*(#[0-9a-fA-F]{6})\s*;/g)) {
    values[`--${match[1]}`] = match[2];
  }
  return values;
}

const themes = {
  light: palette(':root {'),
  dark: palette("html[data-theme='dark'] {"),
};

function luminance(hex) {
  const channels = hex
    .replace('#', '')
    .match(/../g)
    .map((pair) => parseInt(pair, 16) / 255)
    .map((value) => (value <= 0.03928 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4)));
  return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2];
}

function ratio(foreground, background) {
  const [light, dark] = [luminance(foreground), luminance(background)].sort((a, b) => b - a);
  return (light + 0.05) / (dark + 0.05);
}

const BODY = 4.5;
const LARGE = 3;

/** [foreground, background, floor] — the pairs the window actually paints. */
const pairs = [
  ['--text', '--bg', BODY],
  ['--text', '--surface', BODY],
  ['--text', '--surface-alt', BODY],
  ['--text', '--bg-sunken', BODY],
  ['--text-2', '--bg', BODY],
  ['--text-2', '--surface', BODY],
  ['--text-2', '--surface-alt', BODY],
  ['--text-2', '--bg-sunken', BODY],
  ['--text-3', '--bg', BODY],
  ['--text-3', '--surface', BODY],
  ['--text-3', '--surface-alt', BODY],
  ['--text-3', '--bg-sunken', BODY],

  ['--on-accent', '--accent', BODY],
  ['--on-accent', '--accent-hover', BODY],
  ['--on-accent', '--brick', BODY],
  ['--on-accent', '--olive', BODY],
  ['--on-accent', '--honey', BODY],

  /* Chip: coloured text on its own tint. */
  ['--olive', '--olive-tint', BODY],
  ['--honey', '--honey-tint', BODY],
  ['--brick', '--brick-tint', BODY],
  ['--accent', '--accent-tint', BODY],
  ['--text-3', '--bg-sunken', BODY],

  /* The hero number is 34px, the app name 26px: large text may sit at 3:1. */
  ['--text', '--surface', LARGE],
];

let failures = 0;
const rows = [];

for (const [theme, values] of Object.entries(themes)) {
  for (const [foreground, background, floor] of pairs) {
    const fg = values[foreground];
    const bg = values[background];
    if (!fg || !bg) {
      console.error(`missing colour: ${foreground} on ${background} (${theme})`);
      failures += 1;
      continue;
    }
    const value = ratio(fg, bg);
    const pass = value >= floor;
    if (!pass) failures += 1;
    rows.push({ theme, foreground, background, value, floor, pass, fg, bg });
  }
}

const pad = (text, length) => String(text).padEnd(length);
console.log(
  `${pad('theme', 6)} ${pad('text', 15)} ${pad('on', 15)} ${pad('colours', 18)} ${pad('ratio', 7)} floor`,
);
for (const row of rows) {
  const mark = row.pass ? 'ok  ' : 'FAIL';
  console.log(
    `${pad(row.theme, 6)} ${pad(row.foreground, 15)} ${pad(row.background, 15)} ${pad(
      `${row.fg}/${row.bg}`,
      18,
    )} ${pad(row.value.toFixed(2), 7)} ${row.floor}  ${mark}`,
  );
}

const lowest = rows.reduce((worst, row) => (row.value < worst.value ? row : worst), rows[0]);
console.log(
  `\n${rows.length} pairs, ${failures} under the floor; lowest ${lowest.value.toFixed(2)} ` +
    `(${lowest.foreground} on ${lowest.background}, ${lowest.theme}).`,
);

process.exit(failures === 0 ? 0 : 1);
