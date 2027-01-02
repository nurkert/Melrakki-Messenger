// SPDX-License-Identifier: AGPL-3.0-or-later
import { createRequire } from 'node:module';
import { expect, test } from '@playwright/test';
import { address, home, imprint, name, pages } from './pages.mjs';

const axe = createRequire(import.meta.url).resolve('axe-core/axe.min.js');
const all = Object.entries(pages);

for (const [name, url] of all) {
  test(`${name}: no sideways scrolling, 320 to 3440 px`, async ({ page }) => {
    await page.goto(url);
    for (const width of [320, 360, 390, 480, 600, 699, 700, 768, 899, 900, 1000, 1099, 1100, 1280, 1440, 1920, 2560, 3440]) {
      await page.setViewportSize({ width, height: 850 });
      const wide = await page.evaluate(() => {
        const limit = document.documentElement.clientWidth;
        scrollTo(500, 0);
        const cut = [...document.querySelectorAll('h1,h2,h3,p,a,button,li,.prose > *')].filter((e) => {
          if (e.closest('.locked, .side, .skip, .dev, .mdv, .desk')) return false;
          const box = e.getBoundingClientRect();
          // Text that is wider than its own box would run over its neighbour.
          const spills = e.matches('main h2, .prose > *') && e.scrollWidth > e.clientWidth + 1;
          return box.width && (box.right > limit + 1 || box.left < -1 || spills);
        }).map((e) => e.className || e.tagName);
        return { moved: scrollX, over: document.documentElement.scrollWidth - limit, cut };
      });
      expect(wide, `at ${width} px`).toEqual({ moved: 0, over: 0, cut: [] });
    }
  });

  test(`${name}: quiet, private and without errors`, async ({ page, context }) => {
    const problems = [];
    const foreign = [];
    page.on('pageerror', (error) => problems.push(error.message));
    page.on('console', (message) => message.type() === 'error' && !/404/.test(message.text()) && problems.push(message.text()));
    page.on('request', (request) => new URL(request.url()).origin !== new URL(url).origin && !request.url().startsWith('data:') && foreign.push(request.url()));
    await page.goto(url);
    await page.evaluate(() => scrollTo(0, 1e9));
    await page.locator('#day').click();
    expect(await page.evaluate(() => document.documentElement.dataset.theme)).toBe('dark');
    expect(problems).toEqual([]);
    expect(foreign).toEqual([]);
    expect(await context.cookies()).toEqual([]);
    expect(await page.evaluate(() => [localStorage.length, sessionStorage.length])).toEqual([0, 0]);
  });

  for (const colorScheme of ['light', 'dark']) {
    test(`${name}: accessible, ${colorScheme}`, async ({ browser, browserName }) => {
      test.skip(browserName !== 'chromium', 'the checker reads the same page in every browser');
      const context = await browser.newContext({ colorScheme, reducedMotion: 'reduce', bypassCSP: true });
      const page = await context.newPage();
      await page.goto(url);
      await page.addScriptTag({ path: axe });
      const found = await page.evaluate(async () => (await window.axe.run()).violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target).join(' | ')}`));
      expect(found).toEqual([]);
      await context.close();
    });
  }

  test(`${name}: complete without script`, async ({ browser }) => {
    const context = await browser.newContext({ javaScriptEnabled: false, viewport: { width: 390, height: 844 } });
    const page = await context.newPage();
    await page.goto(url);
    await expect(page.locator('h1')).toBeVisible();
    await expect(page.locator('.nl').first()).toBeVisible();
    await expect(page.locator('#day')).toBeHidden();
    await expect(page.locator('.lang a')).toHaveCount(2);
    await context.close();
  });
}

test('the imprint is typeset, German and marked as German', async ({ page }) => {
  for (const url of Object.values(imprint)) {
    await page.goto(url);
    await expect(page.locator('main h2')).toHaveText(['Angaben gemäß § 5 DDG', 'Verantwortlich für den Inhalt nach § 18 Abs. 2 MStV', 'Streitbeilegung']);
    await expect(page.locator('.lines').first()).toHaveText(/Erika Beispiel/);
    expect(await page.locator('.lines').first().evaluate((e) => e.closest('[lang]').lang)).toBe('de');
    await expect(page.locator('main a')).toHaveAttribute('href', 'mailto:erika@beispiel.example');
    await expect(page.locator('meta[name=robots]')).toHaveAttribute('content', 'noindex');
    expect(await page.content()).not.toContain('color:red');
  }
  await page.goto(imprint.en);
  await expect(page.locator('html')).toHaveAttribute('lang', 'en');
  await expect(page.locator('.lede')).toContainText('in German');
});

test('glass blurs what passes under it, but not over the moving lights', async ({ page }) => {
  const filters = () => page.evaluate(() => [...document.querySelectorAll('.glass')].map((e) => getComputedStyle(e).backdropFilter ?? getComputedStyle(e).webkitBackdropFilter));
  await page.goto(imprint.de);
  for (const filter of await filters()) expect(filter).toContain('blur(14px)');
  await page.goto(home.de);
  for (const filter of await filters()) expect(filter).toBe('none');
  await page.evaluate(() => document.querySelector('#security').scrollIntoView({ behavior: 'instant' }));
  await expect.poll(async () => (await filters()).every((filter) => filter.includes('blur(14px)'))).toBe(true);
});

test('at the top of a page no lane runs behind the header', async ({ page }) => {
  for (const url of all.filter(([name]) => !name.startsWith('home')).map(([, u]) => u)) {
    await page.goto(url);
    for (const width of [320, 390, 768, 1100, 1440, 1920]) {
      await page.setViewportSize({ width, height: 850 });
      const behind = await page.evaluate(() => {
        const under = document.querySelector('.tools').getBoundingClientRect().bottom;
        const title = document.querySelector('h1').getBoundingClientRect().bottom;
        return [...document.querySelectorAll('.opening .nl')].filter((e) => e.getBoundingClientRect().top < Math.max(under, title)).length;
      });
      expect(behind, `${url} at ${width} px`).toBe(0);
    }
  }
});

// Linux often has none of the named fonts and puts a much wider one in their place.
test('a wide substitute font fits', async ({ page }) => {
  test.setTimeout(120_000); // many windows
  for (const url of [...Object.values(home), address.full]) {
    await page.goto(url);
    await page.addStyleTag({ content: WIDE_FONT });
    for (const width of [320, 360, 390, 600, 700, 768, 900, 1100, 1440, 1920]) {
      await page.setViewportSize({ width, height: 850 });
      // The letters of the name are fitted again a moment after the window changed.
      await expect.poll(() => page.evaluate(() => [
        document.documentElement.scrollWidth - document.documentElement.clientWidth,
        ...[...document.querySelectorAll('main h2, .pill, .sys h3, .files')].map((e) => e.scrollWidth - e.clientWidth - 1),
        // The letters of the name; the light around the dot of its i may reach further.
        ...[...document.querySelectorAll('main h1 > span')].map((e) => e.getBoundingClientRect().right - document.documentElement.clientWidth),
      ].filter((n) => n > 0)), `${url} at ${width} px`).toEqual([]);
    }
  }
});

test('both lines of the name end on the same edge', async ({ page }) => {
  for (const [width, height] of [[360, 780], [820, 1180], [1100, 800], [1440, 900], [1920, 1080]]) {
    await page.setViewportSize({ width, height });
    await page.goto(home.de);
    const title = await page.evaluate(() => {
      const range = document.createRange();
      return { text: document.querySelector('h1 em').textContent, lines: [...document.querySelectorAll('h1 > span')].map((e) => {
        range.selectNodeContents(e);
        const b = range.getBoundingClientRect();
        return { right: b.right, height: e.getBoundingClientRect().height, size: parseFloat(getComputedStyle(e).fontSize) };
      }) };
    });
    expect(title.text).toBe(name);
    const [first, second] = title.lines;
    // Without the white space beside the last letters, so a small difference is right.
    expect(Math.abs(first.right - second.right), `at ${width} px`).toBeLessThan(second.size * 0.12);
    for (const line of title.lines) expect(line.height, `one line at ${width} px`).toBeLessThan(line.size * 1.3);
  }
});

test('symbols in the reply tabs stay round', async ({ page }) => {
  for (const url of Object.values(home)) {
    await page.goto(url);
    for (const width of [320, 340, 359, 360, 390]) {
      await page.setViewportSize({ width, height: 850 });
      const wrong = await page.evaluate(() => [...document.querySelectorAll('.pill')].filter((e) => {
        const box = e.querySelector('i').getBoundingClientRect();
        return Math.abs(box.width - box.height) > 0.5 || e.scrollWidth > e.clientWidth || e.scrollHeight > e.clientHeight;
      }).length);
      expect(wrong, `${url} at ${width} px`).toBe(0);
    }
  }
});

test('Back, Forward and Reload keep the night', async ({ page }) => {
  const theme = () => page.evaluate(() => document.documentElement.dataset.theme);
  await page.goto(home.de);
  await page.locator('#day').click();
  await page.locator('footer a', { hasText: 'Datenschutz' }).click();
  await expect(page).toHaveURL(`${address.plain}datenschutz/`);
  expect(await theme()).toBe('dark');
  await page.goBack();
  await expect(page).toHaveURL(home.de);
  expect(await theme()).toBe('dark');
  await page.goForward();
  await expect(page).toHaveURL(`${address.plain}datenschutz/`);
  expect(await theme()).toBe('dark');
  await page.reload();
  expect(await theme()).toBe('dark');
  await page.goto(home.de);
  await page.locator('#day').click();
  await page.evaluate(() => { location.hash = '#security'; });
  await expect.poll(() => page.evaluate(() => history.state?.theme)).toBe('dark');
  await page.reload();
  expect(await theme()).toBe('dark');
});

test('on paper: dark text, no floating header, no scene', async ({ page }) => {
  await page.goto(imprint.de);
  await page.locator('#day').click();
  await page.emulateMedia({ media: 'print' });
  for (const hidden of ['.skip', '.tools', '.view']) await expect(page.locator(hidden)).toBeHidden();
  await expect(page.locator('.bar')).toHaveCSS('position', 'static');
  await expect(page.locator('.lines').first()).toBeVisible();
  // Day comes with a transition.
  await expect.poll(() => page.evaluate(() => Math.max(...getComputedStyle(document.querySelector('.lines')).color.match(/[\d.]+/g).slice(0, 3).map(Number)))).toBeLessThan(80);
});

test('the home page on paper is its words, also for somebody who reads by night', async ({ page }) => {
  await page.emulateMedia({ colorScheme: 'dark' });
  await page.goto(address.full);
  await page.emulateMedia({ media: 'print', colorScheme: 'dark' });
  const dark = async (place) => {
    await expect(page.locator(place).first()).toBeVisible();
    // Day comes with a transition.
    await expect.poll(() => page.locator(place).first().evaluate((e) => Math.max(...getComputedStyle(e).color.match(/[\d.]+/g).slice(0, 3).map(Number))), place).toBeLessThan(80);
  };
  for (const place of ['h1 span', '.lede p', '#chat h2', '#download h2', '#download .about', '.hold p', '.dusk p', '.home']) await dark(place);
  for (const picture of ['.cl', '.land', '.fox', '#devices', '.dev', '#hold']) expect(await page.locator(picture).evaluateAll((all) => all.filter((e) => e.getClientRects().length).length), picture).toBe(0);
});

test('with colours of the system every button has an edge', async ({ page, browserName }) => {
  test.skip(browserName === 'webkit', 'Safari has no such mode');
  await page.emulateMedia({ forcedColors: 'active' });
  await page.goto(home.de);
  for (const place of ['.btn', '.pill', '.send', '#hush', '#hold', '.mail']) await expect(page.locator(place).first()).toHaveCSS('outline-style', 'solid');
});

test('without an address the imprint page says so', async ({ page }) => {
  await page.goto(`${address.plain}en/imprint/`);
  await expect(page.locator('main')).toContainText('IMPRINT_URL');
  await expect(page.locator('main')).not.toContainText('Erika');
});

test('lanes end where they should', async ({ page }) => {
  for (const width of [320, 390, 768, 1100, 1440, 1920]) {
    await page.setViewportSize({ width, height: 850 });
    await page.goto(imprint.de);
    const gap = await page.evaluate(() => {
      const box = (q) => document.querySelector(q).getBoundingClientRect();
      const [stop, house] = [box('.halt'), box('.house')];
      const unit = house.width / 216;
      const door = { x: house.left + 59 * unit, top: house.top + 100 * unit, bottom: house.top + 154 * unit };
      const y = stop.top + stop.height / 2;
      return { x: Math.abs(stop.left + stop.width / 2 - door.x), inside: y > door.top && y < door.bottom };
    });
    expect(gap.x, `at ${width} px`).toBeLessThan(1);
    expect(gap.inside, `at ${width} px`).toBe(true);
  }
});

test('changing the language keeps the place and the night', async ({ page }) => {
  await page.goto(home.de);
  await page.locator('#day').click();
  await page.evaluate(() => document.querySelector('#security').scrollIntoView({ behavior: 'instant' }));
  // Not a number until the next page has come as far as this section.
  const top = () => page.evaluate(() => Math.round(document.querySelector('#security')?.getBoundingClientRect().top));
  const before = await top();
  await page.locator('.lang a[lang=en]').click();
  await expect(page).toHaveURL(home.en);
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');
  // The page finds its place once its script runs, a moment after the first lines in the head.
  await expect.poll(async () => Math.abs((await top()) - before)).toBeLessThan(20);
  await page.locator('footer a', { hasText: 'Privacy' }).click();
  await expect(page).toHaveURL(`${address.plain}en/privacy/`);
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');
  expect(await page.evaluate(() => scrollY)).toBe(0);
  await page.locator('.home').click();
  await expect(page).toHaveURL(home.en);
});

test('styles of the page win over shared styles', async ({ page }) => {
  await page.goto(home.de);
  await expect(page.locator('.who')).toHaveCSS('height', '54px');
  await expect(page.locator('.cw')).toHaveCSS('height', '56px');
});

test('a section can be linked', async ({ page }) => {
  await page.goto(`${home.en}#download`);
  await expect(page.locator('#download h2')).toBeInViewport();
});

test('everything works with the keyboard', async ({ page, browserName }) => {
  const tab = browserName === 'webkit' ? 'Alt+Tab' : 'Tab'; // Safari's own way to reach links
  await page.goto(home.en);
  await page.keyboard.press(tab);
  await expect(page.locator('.skip')).toBeFocused();
  await expect(page.locator('.skip')).toBeInViewport();
  await page.keyboard.press('Enter');
  await expect(page).toHaveURL(/#chat$/);
  await page.locator('#lease').focus();
  await page.keyboard.press('Enter');
  await expect(page.locator('#lease')).toHaveAttribute('aria-expanded', 'true');
  await page.locator('#draft').fill('Hello');
  await page.keyboard.press('Enter');
  await expect(page.locator('.sent .b')).toHaveText('Hello');
  await page.locator('#join').focus();
  await page.keyboard.press('Enter');
  await expect(page.locator('#split')).toBeFocused();
  await page.keyboard.press('Enter');
  await expect(page.locator('#join')).toBeFocused();
  await page.locator('#open').focus();
  await page.keyboard.press('Enter');
  await expect(page.locator('#lock')).toBeFocused();
  await page.keyboard.press('Enter');
  await expect(page.locator('#open')).toBeFocused();

  await page.goto(imprint.en);
  const reached = [];
  for (let i = 0; i < 25; i++) {
    await page.keyboard.press(tab);
    reached.push(await page.evaluate(() => {
      const e = document.activeElement;
      return e === document.body ? null : { name: e.getAttribute('aria-label') ?? e.textContent, ring: getComputedStyle(e).outlineStyle !== 'none' };
    }));
  }
  const names = reached.filter(Boolean).map((r) => r.name);
  for (const name of ['Skip to content', 'DE, Deutsch', 'EN, English', 'Day or night', 'erika@beispiel.example', 'Privacy', 'GitHub']) expect(names).toContain(name);
  expect(reached.filter(Boolean).every((r) => r.ring)).toBe(true);
});

test('a mail reply goes to the mail lane', async ({ page }) => {
  await page.goto(home.de);
  await page.locator('.pill[data-way="2"]').click();
  await expect(page.locator('#draft')).toHaveAttribute('placeholder', 'Mail zu Mietvertrag');
  await page.locator('#draft').fill('Passt');
  await page.locator('.send').click();
  await expect(page.locator('.sent')).toHaveAttribute('data-lane', '2');
  await expect(page.locator('.sent strong')).toHaveText('Re: Entwurf Mietvertrag');
});

test('reduced motion: the picture is finished at once and stays still', async ({ browser }) => {
  const context = await browser.newContext({ reducedMotion: 'reduce' });
  const page = await context.newPage();
  await page.goto(home.de);
  const offsets = () => page.evaluate(() => [...document.querySelectorAll('#lanes .l')].map((l) => parseFloat(l.style.strokeDashoffset)));
  expect((await offsets()).length).toBe(10);
  expect((await offsets()).every((n) => Math.abs(n) < 1)).toBe(true);
  await page.locator('#join').click();
  expect(await page.evaluate(() => document.getAnimations().length)).toBe(0);
  await context.close();
});

/** What the first section shows at one size: nothing may lie on the text. */
const WIDE_FONT = '* { font-family: Verdana, "DejaVu Sans", sans-serif !important }';
const overlaps = (page) => page.evaluate(() => {
  const box = (e) => e.getBoundingClientRect();
  const hit = (a, b, m = 0) => a.left + m < b.right && b.left + m < a.right && a.top + m < b.bottom && b.top + m < a.bottom;
  const lines = (e) => { const r = document.createRange(); r.selectNodeContents(e); return [...r.getClientRects()].filter((b) => b.width > 4); };
  const words = [...document.querySelectorAll('.lede p')].flatMap(lines);
  const title = box(document.querySelector('h1'));
  const devices = [...document.querySelectorAll('.mdv-dev')].filter((e) => getComputedStyle(e).display !== 'none').map((e) => box(e.querySelector('.mdv-scr')));
  const fox = box(document.querySelector('#fox1 .neck'));
  const end = box(document.querySelector('.hero')).bottom;
  return [
    devices.some((d) => words.some((w) => hit(d, w))) && 'device over text',
    devices.some((d) => hit(d, title, 12)) && 'device over the name',
    words.some((w) => hit(w, fox)) && 'fox over text',
    hit(title, fox, 8) && 'fox over the name',
    words.some((w) => w.bottom > end) && 'text below the section',
    document.documentElement.scrollWidth > innerWidth && 'sideways',
  ].filter(Boolean);
});
const SIZES = [[3440, 1440], [2560, 1300], [1920, 1080], [1920, 700], [1440, 900], [1366, 1024], [1280, 720], [1100, 800], [1024, 768], [1024, 1366], [900, 700], [844, 390], [820, 1180], [768, 600], [700, 1000], [699, 1000], [600, 900], [430, 932], [390, 844], [360, 640]];
for (const javaScriptEnabled of [true, false]) {
  test(`the first section holds at every size, ${javaScriptEnabled ? 'with' : 'without'} script`, async ({ browser }) => {
    test.setTimeout(120_000); // many windows, and the lights without a graphics card
    for (const [width, height] of SIZES) {
      const context = await browser.newContext({ viewport: { width, height }, javaScriptEnabled, reducedMotion: 'reduce' });
      const page = await context.newPage();
      await page.goto(home.de);
      expect(await overlaps(page), `${width} x ${height}`).toEqual([]);
      await context.close();
    }
  });
}

// Another system puts another font in the place of the one the layout is drawn for.
test('the first section holds with a wide font', async ({ page }) => {
  test.setTimeout(120_000);
  await page.emulateMedia({ reducedMotion: 'reduce' });
  for (const url of Object.values(home)) {
    await page.goto(url);
    await page.addStyleTag({ content: WIDE_FONT });
    for (const [width, height] of SIZES) {
      await page.setViewportSize({ width: width - 1, height });
      await page.setViewportSize({ width, height });
      await expect.poll(() => overlaps(page), `${url} at ${width} x ${height}`).toEqual([]);
    }
  }
});

test('one button holds everything that moves in the first section', async ({ page }) => {
  await page.goto(home.de);
  const hush = page.locator('#hush');
  await expect(hush).toHaveAttribute('aria-label', 'Bewegung anhalten');
  const moving = () => page.evaluate(() => document.querySelector('#devices').getAnimations({ subtree: true }).filter((a) => a.playState === 'running').length);
  await expect.poll(moving).toBeGreaterThan(0);
  await hush.click();
  await expect(hush).toHaveAttribute('aria-label', 'Bewegung fortsetzen');
  await expect.poll(moving).toBe(0);
  await hush.press('Enter');
  await expect.poll(moving).toBeGreaterThan(0);
});

test('without the lights the finished picture stands in, and the button still holds the devices', async ({ page }) => {
  await page.addInitScript(() => { HTMLCanvasElement.prototype.getContext = new Proxy(HTMLCanvasElement.prototype.getContext, { apply: (get, canvas, [kind, ...more]) => (/webgl/.test(kind) ? null : Reflect.apply(get, canvas, [kind, ...more])) }); });
  await page.goto(home.de);
  await expect(page.locator('html')).not.toHaveClass(/live/);
  expect(await page.locator('.picture').evaluate((e) => getComputedStyle(e).borderImageSource)).toContain('.webp');
  await expect(page.locator('#lanes .l').first()).toBeAttached();
  await page.locator('#hush').click();
  await expect(page.locator('#devices')).toHaveAttribute('data-paused', '');
});

test('the story on the phone can be held', async ({ page }) => {
  await page.goto(home.en);
  const hold = page.locator('#hold');
  await hold.scrollIntoViewIfNeeded();
  await expect(hold).toHaveAttribute('aria-label', 'Pause animation');
  await hold.click();
  await expect(hold).toHaveAttribute('aria-label', 'Play animation');
});

test('the devices are described, and their screens are silent', async ({ page }) => {
  await page.goto(home.en);
  await expect(page.locator('.mdv-text')).toContainText('Example: a laptop');
  await expect(page.locator('.mdv-stage')).toHaveAttribute('aria-hidden', 'true');
  await expect(page.getByRole('heading', { level: 1 })).toHaveAccessibleName(name);
});

test('without a release nothing can be downloaded, and the page says so', async ({ page }) => {
  await page.goto(home.de);
  await expect(page.locator('#download h2')).toHaveText('Noch gibt es nichts herunterzuladen');
  await expect(page.locator('#download a')).toHaveCount(0);
  await expect(page.locator('.lede')).toContainText('noch nicht erschienen');
});

test('a release lists its files, and only those', async ({ page }) => {
  await page.goto(address.full);
  await expect(page.locator('#download h2')).toHaveText('Eine frühe Vorschau');
  await expect(page.locator('#download .text')).toContainText('Version 0.0.9');
  const links = page.locator('#sys a');
  await expect(links).toHaveText(['Debian-Paket für Intel und AMD', 'Image für den Mac', 'So öffnest du sie', 'APK für Android']);
  for (const href of await page.locator('#sys p:not(.about) a').evaluateAll((all) => all.map((a) => a.href))) expect(href).toContain('/releases/download/preview-v0.0.9/');
  await expect(page.locator('#sys')).toContainText('24,3');
  await expect(page.locator('#sys code').first()).toHaveText('0123456789abcdef'.repeat(4));
  await expect(page.locator('#sys > li').nth(2)).toContainText('in Entwicklung');
  await expect(page.locator('.lede')).toContainText('frühe Vorschau');
  await expect(page.locator('.lede')).not.toContainText('noch nicht erschienen');
});

test('beside the downloads stands what macOS and Android refuse', async ({ page }) => {
  for (const [url, apple, android, steps] of [
    [address.full, 'Apple hat diese App nicht geprüft.', 'nicht über diese installieren', '#auf-dem-mac-%C3%B6ffnen'],
    [`${address.full}en/`, 'Apple has not checked this app.', 'cannot be installed over this one', '#opening-it-on-a-mac'],
  ]) {
    await page.goto(url);
    const mac = page.locator('#sys > li').nth(1);
    await expect(mac.locator('.about')).toContainText(apple);
    await expect(mac.locator('.about')).toBeVisible();
    // Whoever jumps from link to link hears it as well.
    await expect(mac.locator('a').first()).toHaveAccessibleDescription(new RegExp(apple));
    expect(await mac.locator('.about a').getAttribute('href')).toMatch(new RegExp(`/blob/preview-v0\\.0\\.9/docs/releases/preview-0\\.0\\.9\\.md${steps}$`));
    await expect(page.locator('#sys > li').nth(3).locator('a').first()).toHaveAccessibleDescription(new RegExp(android));
  }
  // Nothing to refuse without a download.
  await page.goto(home.de);
  await expect(page.locator('#download')).not.toContainText('Apple');
});

test('the sea begins above the first system, however tall the rows are', async ({ page }) => {
  await page.emulateMedia({ reducedMotion: 'reduce' });
  for (const url of [home.de, address.full]) {
    await page.goto(url);
    for (const width of [1000, 1440, 3440]) {
      await page.setViewportSize({ width, height: 900 });
      const gap = await page.evaluate(() => document.querySelector('.z8 > svg').getBoundingClientRect().top - document.querySelector('#sys').getBoundingClientRect().top);
      expect(Math.abs(gap), `${url} at ${width} px`).toBeLessThan(2);
    }
  }
});

test('what is out of view stands still', async ({ page }) => {
  await page.goto(home.de);
  const running = () => page.evaluate(() => document.getAnimations().filter((a) => a.playState === 'running' && a.effect.target.closest('.hero')).length);
  await expect.poll(running).toBeGreaterThan(0);
  await page.evaluate(() => document.querySelector('#security').scrollIntoView({ behavior: 'instant' }));
  await expect.poll(running).toBe(0);
});

test('titles, descriptions and pictures for links promise nothing that is not there', async ({ page }) => {
  for (const [url, plan] of [[home.de, 'soll'], [home.en, 'being built'], [address.full, 'soll']]) {
    await page.goto(url);
    for (const place of ['meta[name=description]', 'meta[property="og:description"]']) await expect(page.locator(place)).toHaveAttribute('content', new RegExp(plan));
    await expect(page.locator('script[type="application/ld+json"]')).toHaveCount(0);
  }
  await page.goto(home.en);
  await expect(page.locator('.mdv-text')).toContainText('as it is planned');
});

test('the names of the systems do not run into their files, also with letters twice as large', async ({ page }) => {
  await page.goto(address.full);
  await page.evaluate(() => {
    const all = [...document.querySelectorAll('#download *')].filter((e) => e instanceof HTMLElement);
    const sizes = all.map((e) => parseFloat(getComputedStyle(e).fontSize));
    all.forEach((e, i) => (e.style.fontSize = `${sizes[i] * 2}px`));
  });
  for (const width of [390, 700, 1280, 1920]) {
    await page.setViewportSize({ width, height: 850 });
    const wrong = await page.evaluate(() => [...document.querySelectorAll('#sys > li')].filter((row) => {
      const name = row.querySelector('h3');
      const [a, b] = [name.getBoundingClientRect(), row.querySelector('.files, h3 ~ p').getBoundingClientRect()];
      // Letters that do not fit reach out of their box.
      const end = Math.max(a.right, a.left + name.scrollWidth);
      return end > b.left + 1 && b.right > a.left && a.bottom > b.top + 1 && b.bottom > a.top + 1;
    }).length);
    expect(wrong, `at ${width} px`).toBe(0);
  }
});
