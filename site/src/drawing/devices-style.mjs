// SPDX-License-Identifier: AGPL-3.0-or-later
// The style of the devices that follows from other files: the colours of the app from the design tokens, the place of
// each body from the files that the renderer wrote. Import it as "virtual:devices.css".
import { readFileSync } from 'node:fs';

const read = (name) => JSON.parse(readFileSync(new URL(`../pictures/devices/${name}.json`, import.meta.url), 'utf8'));
const NAMES = ['laptop', 'tablet', 'phone'];
const n = (v) => +v.toFixed(4);
/** Air around the group, in centimetres. */
const EDGE = 1.2;

export function devicesCss(tokens) {
  const geometry = read('geometry');
  const layout = read('layout');

  /* Where the shown devices stand on the stage. */
  const stage = (shown) => {
    const rects = shown.map((d) => layout[d].rect);
    const x0 = Math.min(...rects.map((r) => r[0])) - EDGE;
    const x1 = Math.max(...rects.map((r) => r[2])) + EDGE;
    const y0 = Math.min(...rects.map((r) => r[1])) - 2 * EDGE;
    const y1 = Math.max(...rects.map((r) => r[3])) + EDGE;
    return `.mdv .mdv-stage{--w:${n(x1 - x0)};--h:${n(y1 - y0)}}${shown
      .map((d) => `.mdv .mdv-${d}{--x:${n(layout[d].rect[0] - x0)};--y:${n(y1 - layout[d].rect[3])}}`)
      .join('')}`;
  };
  const bodies = NAMES.map((d) => {
    const g = geometry[d];
    const { rect: r, shadow: s, centre, lean } = layout[d];
    const values = {
      dw: n(r[2] - r[0]),
      dh: n(r[3] - r[1]),
      ex: n(-r[0]),
      ey: n(r[3]),
      far: geometry.far,
      cx: n(centre[0]),
      cy: n(geometry.eye - centre[1]),
      cz: n(centre[2]),
      yaw: `${g.yaw}deg`,
      lean: `${lean}deg`,
      pw: g.screen[0],
      ph: g.screen[1],
      round: g.round,
      sx: n(s[0] - r[0]),
      sy: n(r[3] - s[3]),
      sw: n(s[2] - s[0]),
      sh: n(s[3] - s[1]),
    };
    return `.mdv .mdv-${d}{${list(values)}}.mdv .mdv-${d} .mdv-app{--lw:${g.logical[0]}}`;
  });

  /* The colours of the app, with the four lanes of the page for its services. */
  const { light, dark, site, avatars } = tokens;
  const KEYS = ['ink', 'mut', 'base', 'tint', 'tile', 'pane', 'sel', 'card'];
  const pick = (from) => Object.fromEntries(KEYS.map((k) => [k, from[k]]));
  const lanes = (s) => ({
    wa: s['lane-1'],
    ma: s['lane-2'],
    si: s['lane-3'],
    te: s['lane-4'],
    dot: s['lane-1'],
    n1: s['lane-2'],
  });
  const shadow = (parts) =>
    parts.map(([x, y, blur, spread, colour]) => `${x ? `${x} ` : ''}0 ${u(y)} ${u(blur)} ${u(spread)} ${colour}`).join();
  const day = {
    ...pick(light),
    ...lanes(site.light),
    waf: light.wa,
    maf: light.l2,
    sif: light.si,
    tef: light.l1,
    float: light.sel,
    track: '#d9dade',
    flo: shadow([
      ['', 0, 0, 0.5, 'rgba(0,0,0,.09)'],
      ['', 6, 24, 0, 'rgba(0,0,0,.11)'],
    ]),
  };
  const night = {
    ...pick({ ...light, ...dark }),
    ...lanes(site.dark),
    waf: dark.wa,
    maf: '#177c89',
    sif: dark.si,
    tef: dark.l1,
    float: '#212125',
    track: '#3a3a40',
    night: 1,
    flo: shadow([
      ['inset', 0, 0, 0.7, 'rgba(255,255,255,.17)'],
      ['', 8, 28, 0, 'rgba(0,0,0,.5)'],
    ]),
  };
  const mixed =
    '--them:color-mix(in srgb,var(--waf) 10%,var(--card));--them-si:color-mix(in srgb,var(--sif) 11%,var(--card));--tabbg:var(--base)';
  const faces = (isDark) =>
    avatars.map(({ deep, light: pale }, i) => [
      `.mdv-a${i + 1}`,
      isDark
        ? `--avb:color-mix(in srgb,${deep} 38%,#111);--avc:color-mix(in srgb,${pale} 70%,#fff)`
        : `--avb:color-mix(in srgb,${deep} 24%,#fff);--avc:color-mix(in srgb,${deep} 62%,#000)`,
    ]);
  // The colours are set on the screens too: a size in points of the app means something only inside them.
  const theme = (at, values, isDark) =>
    `${at},${at} .mdv-app{${list(values)};${mixed}}${faces(isDark)
      .map(([face, colours]) => `${at} ${face}{${colours}}`)
      .join('')}`;

  return [
    theme('.mdv', day, false),
    theme(':root[data-theme=dark] .mdv', night, true),
    `@media(prefers-color-scheme:dark){${theme(':root:not([data-theme=light]) .mdv', night, true)}}`,
    ...bodies,
    stage(NAMES),
  ].join('\n');
}

const u = (v) => (v ? `calc(${v}*var(--u))` : '0');
const list = (values) =>
  Object.entries(values)
    .map(([k, v]) => `--${k}:${v}`)
    .join(';');
