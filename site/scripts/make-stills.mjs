// SPDX-License-Identifier: AGPL-3.0-or-later
// Makes the finished pictures of the northern lights for visitors without script or WebGL: src/pictures/stills and
// src/styles/home/stills.css. Run it after a change of the lights, the first section or its sizes:
//   npx astro dev --port 4321 &   and then   node scripts/make-stills.mjs http://localhost:4321
import { readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { chromium } from '@playwright/test';
import sharp from 'sharp'; // comes with astro
import { parseBrand } from '../src/lib/brand.mjs';

const brand = parseBrand(readFileSync(new URL('../../brand.yaml', import.meta.url), 'utf8'));
const page = new URL(new URL(brand.website).pathname, process.argv[2] ?? 'http://localhost:4321').href;
const lying = '(orientation:landscape)';
/* width, height: the window a picture is made in, always the smallest width it is used at, so that nothing meets in between.
   left: how much of it stays at the left edge. The places come from stage.css in this window and are then fixed in px. */
const FORMS = [
  { name: 's', width: 320, height: 640, left: 120, media: '(max-width:359px)' },
  { name: 'p', width: 360, height: 780, left: 140, media: '(min-width:360px) and (max-width:559px)' },
  { name: 'q', width: 560, height: 900, left: 180, media: '(min-width:560px) and (max-width:699px)' },
  { name: 'm', width: 700, height: 1000, left: 210, media: '(min-width:700px) and (orientation:portrait)' },
  { name: 'k', width: 700, height: 480, left: 180, media: `(min-width:700px) and (max-width:899px) and ${lying}` },
  { name: 'n', width: 900, height: 700, left: 250, media: `(min-width:900px) and (max-width:1099px) and ${lying}` },
  { name: 'w', width: 1100, height: 760, left: 320, media: `(min-width:1100px) and (max-width:1359px) and ${lying}` },
  { name: 'x', width: 1360, height: 850, left: 380, media: `(min-width:1360px) and ${lying}` },
];
const VALUES = ['hem', 'cm', 'hh', 'fox', 'fb', 't1', 'foot', 'dt'];

/** The rules that keep a form at the sizes it was made in. fox: the middle of the fox, px from the right edge. */
const fixed = ({ values, fox }, more = '') =>
  `:root:not(.live){${Object.entries(values)
    .map(([k, v]) => `--${k}:${v}px`)
    .join(';')}}:root:not(.live) .hero{${more}}` +
  `:root:not(.live) .hero .fox{left:calc(100% - ${fox}px)!important;right:auto!important;translate:-50% 0}` +
  `:root:not(.live) .vlay{--fx:calc(100cqw - ${fox}px)!important}:root:not(.live) :is(.zfx,.c-f){--x0:100cqw - ${fox}px!important}`;

const browser = await chromium.launch();
let css = `/* SPDX-License-Identifier: AGPL-3.0-or-later */
/* Written by scripts/make-stills.mjs, together with src/pictures/stills. Do not edit by hand. */
/* For visitors without script or WebGL: one finished picture of the lights for each form of the first section, and the places it was made for. */
.picture{border:0 solid transparent}
@media(min-width:1440px){.picture{left:calc(50% - 720px);width:auto;right:0}}
`;
for (const form of FORMS) {
  const context = await browser.newContext({
    viewport: { width: form.width, height: form.height },
    deviceScaleFactor: 1,
    colorScheme: 'dark',
  });
  const tab = await context.newPage();
  await tab.goto(page);
  await tab.waitForFunction(() => window.scene?.G().hard);
  const places = await tab.evaluate((names) => {
    const ruler = document.createElement('i');
    ruler.style.cssText = 'position:absolute;height:0';
    document.querySelector('.hero').append(ruler);
    const values = Object.fromEntries(
      names.map((name) => {
        ruler.style.width = `var(--${name})`;
        return [name, +ruler.getBoundingClientRect().width.toFixed(2)];
      }),
    );
    ruler.remove();
    values.hh = Math.round(values.hh);
    const fox = document.querySelector('#fox1').getBoundingClientRect();
    return { values, fox: Math.round(innerWidth - (fox.left + fox.right) / 2) };
  }, VALUES);
  if (form.width > form.height) delete places.values.foot;
  await tab.addStyleTag({ content: fixed(places) });
  const made = await tab.evaluate(async () => {
    document.documentElement.classList.remove('live');
    dispatchEvent(new Event('resize'));
    await new Promise((done) => setTimeout(done, 250));
    const { scene } = window;
    scene.at(99, 67, 50.5);
    const { hard, vw, root, k } = scene.G();
    return { hard, right: Math.round(vw - root[0] + 215 * k), picture: scene.url(), scale: scene.state().cv[0] / innerWidth };
  });
  const file = await sharp(Buffer.from(made.picture.split(',')[1], 'base64'))
    .webp({ quality: form.width < 700 ? 66 : 56, alphaQuality: 100, effort: 6 })
    .toBuffer();
  writeFileSync(fileURLToPath(new URL(`../src/pictures/stills/${form.name}.webp`, import.meta.url)), file);
  const cut = [made.right, form.left].map((v) => Math.round(v * made.scale));
  css +=
    `@media ${form.media}{${fixed(places, `--hard:${made.hard}px`)}:root:not(.live) .picture{border-width:0 ${made.right}px 0 ${form.left}px;` +
    `border-image:url(../../pictures/stills/${form.name}.webp) 0 ${cut[0]} 0 ${cut[1]} fill}}\n`;
  console.log(form.name, form.media, `${file.length} bytes`);
  await context.close();
}
await browser.close();
writeFileSync(fileURLToPath(new URL('../src/styles/home/stills.css', import.meta.url)), css);
