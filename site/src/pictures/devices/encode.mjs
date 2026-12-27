// SPDX-License-Identifier: AGPL-3.0-or-later
// Turns the pictures of bake.py into the .webp files beside this one: node encode.mjs <folder>. See README.md.
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath as path, pathToFileURL } from 'node:url';
import sharp from 'sharp'; // comes with astro

const raw = pathToFileURL(`${resolve(process.argv[2] ?? 'raw')}/`);
const assets = new URL('./', import.meta.url);
const NAMES = ['laptop', 'tablet', 'phone'];
/* In centimetres of the picture, from its upper left corner: what the body covers on the snow */
const EDGES = {
  laptop: {
    firm: [
      [1.8, 26.4],
      [8.6, 34.6],
      [42.6, 28.9],
      [42.2, 28],
      [12, 31],
    ],
  },
  tablet: {
    firm: [
      [1.2, 18.7],
      [3.2, 19.2],
      [23.2, 16.6],
      [22.8, 16],
      [3, 18],
    ],
  },
  phone: {
    firm: [
      [0.3, 22.5],
      [1.9, 23],
      [10.8, 21.4],
      [10.5, 20.8],
      [2, 22],
    ],
  },
};

const lum = (d, i) => 0.2126 * d[i] + 0.7152 * d[i + 1] + 0.0722 * d[i + 2],
  soft = (v) => {
    const t = Math.max(0, Math.min(1, v));
    return t * t * (3 - 2 * t);
  };
const load = async (name, kind) => {
  const { data, info } = await sharp(path(new URL(`${name}-${kind}.png`, raw)))
    .ensureAlpha()
    .toColourspace('srgb')
    .raw({ depth: 'uchar' })
    .toBuffer({ resolveWithObject: true });
  return { data, w: info.width, h: info.height };
};
for (const name of NAMES) {
  const L = JSON.parse(readFileSync(new URL('layout.json', raw), 'utf8'))[name],
    [x0, y0, x1, y1] = L.rect;
  const day = await load(name, 'day'),
    night = await load(name, 'night'),
    glow = [await load(name, 'glow1'), await load(name, 'glow2')],
    { w, h } = night,
    k = w / (x1 - x0);
  const Q = L.quad.map(([x, y]) => [(x - x0) * k, (y1 - y) * k]);
  const inside = (x, y, grow) =>
    Math.min(
      ...Q.map(([ax, ay], q) => {
        const [bx, by] = Q[(q + 1) % 4];
        return ((bx - ax) * (y - ay) - (by - ay) * (x - ax)) / Math.hypot(bx - ax, by - ay);
      }),
    ) /
      k +
    grow;
  /* By night: graphite, and the northern lights only where they hang, on the edges that look up to them: violet and blue on the
       left, then cyan and green. Nothing on the front, which looks at the viewer. It is part of the picture, so nothing has to be laid over it. */
  const GROW = { laptop: 0.75, tablet: 0.45, phone: 0.2 },
    LIGHT = [
      [176, 124, 255],
      [91, 140, 255],
      [34, 195, 230],
      [61, 220, 151],
    ];
  const hue = (t) => {
    const q = Math.max(0, Math.min(2.999, t * 3)),
      i = Math.floor(q);
    return LIGHT[i].map((c, j) => c + (LIGHT[i + 1][j] - c) * (q - i));
  };
  for (let i = 0; i < night.data.length; i += 4) {
    if (!night.data[i + 3]) continue;
    const x = (i / 4) % w,
      y = Math.floor(i / 4 / w),
      l = lum(night.data, i),
      glass = soft(inside(x, y, GROW[name]) / 0.3),
      v = l * 0.66 + ((l * l) / 255) * 0.24,
      rim = Math.min(v, 21 + v * 0.06);
    const base = [0.93, 0.985, 1.13].map((c) => (v * (1 - glass) + rim * glass) * c);
    const g = Math.max(lum(glow[0].data, i), lum(glow[1].data, i) * 0.9) / 170,
      up = 1 - soft((y / h - (name === 'laptop' ? 0.66 : 0.3)) / 0.28),
      left = 1 - soft(x / w / 0.1),
      much = Math.min(1, g) * Math.max(up, left * 0.8) * (1 - glass) * (name === 'laptop' && y / h > 0.6 ? 0.45 : 1),
      c = hue(x / w / 0.42);
    for (let q = 0; q < 3; q++)
      night.data[i + q] = Math.min(255, Math.round(255 - (255 - Math.min(255, base[q])) * (1 - (c[q] / 255) * much)));
  }
  for (const [kind, p] of [
    ['night', night],
    ['day', day],
  ])
    await sharp(p.data, { raw: { width: w, height: h, channels: 4 } })
      .webp({ quality: 80, alphaQuality: 90, effort: 6, smartSubsample: true })
      .toFile(path(new URL(`${name}-${kind}.webp`, assets)));
  /* The shadow: a soft one from the sky, and a firm one right under the body like that of the fox */
  const s = await load(name, 'shadow'),
    S = L.shadow,
    z = s.w / (S[2] - S[0]);
  for (let y = 0; y < s.h; y++)
    for (let x = 0; x < s.w; x++) {
      const i = (y * s.w + x) * 4;
      s.data[i] = 14;
      s.data[i + 1] = 24;
      s.data[i + 2] = 52;
      s.data[i + 3] =
        Math.max(0, s.data[i + 3] - 10) *
        0.62 *
        soft((Math.min(x, s.w - 1 - x) / s.w) * 6) *
        soft((Math.min(y, s.h - 1 - y) / s.h) * 4);
    }
  const under = EDGES[name].firm
    .map(([x, y]) => `${((x + x0 - S[0]) * z).toFixed(1)} ${((S[3] - y1 + y) * z).toFixed(1)}`)
    .join('L');
  const firm = Buffer.from(
    `<svg xmlns="http://www.w3.org/2000/svg" width="${s.w}" height="${s.h}"><defs><filter id="b" x="-20%" y="-50%" width="140%" height="200%"><feGaussianBlur stdDeviation="${(0.13 * z).toFixed(1)}"/></filter></defs><path filter="url(#b)" d="M${under}Z" fill="#0e1834" fill-opacity=".42" stroke="#0e1834" stroke-opacity=".42" stroke-width="${(0.5 * z).toFixed(1)}" stroke-linejoin="round"/></svg>`,
  );
  await sharp(
    await sharp(s.data, { raw: { width: s.w, height: s.h, channels: 4 } })
      .blur(3)
      .png()
      .toBuffer(),
  )
    .composite([{ input: firm }])
    .webp({ quality: 80, alphaQuality: 100, effort: 6 })
    .toFile(path(new URL(`${name}-shadow.webp`, assets)));
}
