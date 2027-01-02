// SPDX-License-Identifier: AGPL-3.0-or-later
// Every answer here is invented.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { fetchReleases, MAC_STEPS, macSteps, megabytes, readReleases } from '../../src/lib/releases.ts';
import { serve } from '../https.mjs';
import { asset, inventedReleases, namesOf, releaseOf, repository } from '../releases.mjs';

const read = (answer) => readReleases(answer, repository);

test('lists only the files that exist, with size and checksum', () => {
  const found = read(inventedReleases());
  assert.equal(found.version, '0.0.9');
  assert.equal(found.address, `${repository}/releases/tag/preview-v0.0.9`);
  assert.deepEqual(found.files.map((f) => f.kind), ['debAmd64', 'dmg', 'apk']);
  assert.equal(found.files[0].bytes, 24_310_000);
  assert.match(found.files[0].sha256, /^[0-9a-f]{64}$/);
  assert.deepEqual(read([releaseOf('v1.0.0', ['a_arm64.deb', 'a_amd64.deb'])]).files.map((f) => f.kind), ['debAmd64', 'debArm64']);
});

test('no release, a draft, or one without files for a system is none', () => {
  assert.equal(read([]), null);
  assert.equal(read([releaseOf('v0.0.9', ['a_amd64.deb'], { draft: true })]), null);
  assert.equal(read([releaseOf('v0.0.9', ['source.zip'])]), null);
  assert.equal(read([releaseOf('nightly', ['a_amd64.deb'])]), null);
  assert.equal(read([{ ...releaseOf('v0.0.9', []), assets: [asset('v0.0.9', 'a.dmg', { state: 'starter' })] }]), null);
});

test('the newest release counts, whatever the order', () => {
  const old = releaseOf('preview-v0.0.1', ['a.dmg'], { published_at: '2029-01-01T00:00:00Z' });
  assert.equal(read([old, ...inventedReleases()]).version, '0.0.9');
  assert.equal(read([...inventedReleases(), old]).version, '0.0.9');
});

test('reads every file of the pipeline, and nothing else', () => {
  const found = read([releaseOf('v0.0.1', namesOf('0.0.1'))]);
  assert.deepEqual(found.files.map((f) => [f.kind, f.address.split('/').at(-1)]), [
    ['debAmd64', 'app-preview_0.0.1_amd64.deb'], ['debArm64', 'app-preview_0.0.1_arm64.deb'],
    ['dmg', 'app-preview_0.0.1_macos.dmg'], ['apk', 'app-preview_0.0.1_android.apk'],
  ]);
});

test('no older release stands in for one that was taken back', () => {
  const old = releaseOf('v0.0.1', namesOf('0.0.1'), { published_at: '2029-01-01T00:00:00Z' });
  assert.equal(read([releaseOf('v0.0.2', []), old]), null);
  assert.equal(read([releaseOf('v0.0.2', ['SHA256SUMS']), old]), null);
  // What is not public yet, or is no version, changes nothing.
  assert.equal(read([releaseOf('v0.0.2', [], { draft: true }), releaseOf('nightly', []), old]).version, '0.0.1');
});

test('what is missing or empty in an answer is no file', () => {
  for (const assets of [undefined, null, {}, [null], [{}], 'a.dmg']) assert.equal(read([{ ...releaseOf('v0.0.9', []), assets }]), null);
  assert.equal(read([null, {}, 'v0.0.9', 7]), null);
  assert.equal(read([releaseOf('v0.0.9', namesOf('0.0.9'), { published_at: null })]), null);
});

test('a name or an address cannot lead elsewhere', () => {
  const one = (name, more) => () => read([{ ...releaseOf('v0.0.9', []), assets: [asset('v0.0.9', name, more)] }]);
  const away = `${repository}/releases/download/`;
  assert.throws(one('a.dmg', { browser_download_url: `${away}../../../../someone/else/a.dmg` }), /this release/);
  assert.throws(one('a.dmg', { browser_download_url: `${away}v0.0.8/a.dmg` }), /this release/);
  assert.throws(one('a.dmg', { browser_download_url: `${away}v0.0.9/b.dmg` }), /this release/);
  assert.throws(one('a.dmg', { browser_download_url: `${away}%` }), /this release/);
  assert.throws(one('"><script>alert(1)</script>.dmg'), /odd name/);
  assert.throws(one('../a.dmg'), /odd name/);
  assert.throws(one('a\u202egmd.dmg'), /odd name/);
});

test('knows a preview from the real app by its tag', () => {
  const preview = releaseOf('preview-v0.3.0', namesOf('0.3.0'), { published_at: '2031-01-01T00:00:00Z' });
  const real = releaseOf('v0.0.1', ['a_0.0.1_amd64.deb']);
  assert.deepEqual([read([preview]).version, read([preview]).isPreview], ['0.3.0', true]);
  // Also if the preview is newer, and also if the real one was taken back.
  assert.deepEqual([read([preview, real]).version, read([preview, real]).isPreview], ['0.0.1', false]);
  assert.equal(read([preview, releaseOf('v0.0.1', [])]), null);
  assert.equal(read([preview, releaseOf('v9.0.0', ['a_9.0.0_amd64.deb'], { draft: true })]).version, '0.3.0');
});

test('the way to the steps for a Mac leads to a heading of the notes', () => {
  const found = read(inventedReleases());
  assert.equal(macSteps(found, repository, 'en'), `${repository}/blob/preview-v0.0.9/docs/releases/preview-0.0.9.md#opening-it-on-a-mac`);
  assert.equal(macSteps(found, repository, 'de'), `${repository}/blob/preview-v0.0.9/docs/releases/preview-0.0.9.md#auf-dem-mac-%C3%B6ffnen`);
  const folder = new URL('../../../docs/releases/', import.meta.url);
  for (const file of existsSync(folder) ? readdirSync(folder).filter((name) => name.endsWith('.md')) : []) {
    const lines = readFileSync(new URL(file, folder), 'utf8').split('\n');
    // Only a release with a file for the Mac needs them.
    if (!lines.some((line) => line.includes('_macos.dmg'))) continue;
    for (const heading of Object.values(MAC_STEPS)) assert.equal(lines.filter((line) => line === `### ${heading}`).length, 1, `${file}: ${heading}`);
  }
});

test('what cannot be trusted stops the build', () => {
  const broken = (more) => () => read([{ ...releaseOf('v0.0.9', []), assets: [asset('v0.0.9', 'a.dmg', more)] }]);
  assert.throws(broken({ digest: null }), /no checksum/);
  assert.throws(broken({ digest: 'sha256:12' }), /no checksum/);
  assert.throws(broken({ size: 0 }), /no size/);
  assert.throws(broken({ browser_download_url: 'https://example.org/a.dmg' }), /this release/);
  assert.throws(broken({ browser_download_url: 'javascript:alert(1)' }), /this release/);
  assert.throws(() => read([releaseOf('v0.0.9', ['a.dmg', 'b.dmg'])]), /more than one/);
  assert.throws(() => read({ message: 'rate limit' }), /not a list/);
});

let server;
before(async () => {
  server = await serve({ cert: process.env.TEST_CERT, key: process.env.TEST_KEY }, (request, answer) => ({
    '/good': () => answer.writeHead(200).end(JSON.stringify(inventedReleases())),
    '/limit': () => answer.writeHead(403).end('{}'),
    '/moved': () => answer.writeHead(302, { location: '/good' }).end(),
    '/html': () => answer.writeHead(200).end('<p>'),
    '/huge': () => answer.writeHead(200).end(' '.repeat(5000)),
    '/silent': () => {},
  })[request.url]());
});
after(() => server.close());

test('asks once and refuses what is no answer', async () => {
  const limits = { milliseconds: 400, bytes: 4000 };
  const ask = (path) => fetchReleases(server.address + path, undefined, limits);
  assert.equal(read(await ask('/good')).version, '0.0.9');
  await assert.rejects(ask('/limit'), /status 403/);
  await assert.rejects(ask('/moved'), /status 302/);
  await assert.rejects(ask('/html'), /not JSON/);
  await assert.rejects(ask('/huge'), /too large/);
  await assert.rejects(ask('/silent'), /no complete answer/);
  await assert.rejects(fetchReleases('http://localhost/'), /https/);
});

test('sizes are written in the language of the page', () => {
  assert.equal(megabytes(24_310_000, 'de'), '24,3\u00a0MB');
  assert.equal(megabytes(24_310_000, 'en'), '24.3\u00a0MB');
});
