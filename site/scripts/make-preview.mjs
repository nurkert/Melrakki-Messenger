// SPDX-License-Identifier: AGPL-3.0-or-later
// Draws src/pictures/preview.png, the picture that other sites show beside a link, from brand/banner.svg.
// Run it after a change of the banner: node scripts/make-preview.mjs
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import sharp from 'sharp'; // comes with astro

const banner = readFileSync(new URL('../../brand/banner.svg', import.meta.url));
const picture = await sharp(banner, { density: 144 }).resize({ width: 1120 }).png().toBuffer();
const { height } = await sharp(picture).metadata();
await sharp({ create: { width: 1200, height: 630, channels: 3, background: '#070c1c' } })
  .composite([{ input: picture, left: 40, top: Math.round((630 - height) / 2) }])
  .png({ compressionLevel: 9, palette: true, quality: 90 })
  .toFile(fileURLToPath(new URL('../src/pictures/preview.png', import.meta.url)));
