// SPDX-License-Identifier: AGPL-3.0-or-later
// Every answer here is invented.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { fetchReleases, megabytes, readReleases } from '../../src/lib/releases.ts';
import { serve } from '../https.mjs';
import { asset, inventedReleases, releaseOf, repository } from '../releases.mjs';

const read = (answer) => readReleases(answer, repository);

test('lists only the files that exist, with size and checksum', () => {
  const found = read(inventedReleases());
  assert.equal(found.version, '0.0.9');
  assert.equal(found.address, `${repository}/releases/tag/v0.0.9`);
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
  const old = releaseOf('v0.0.1', ['a.dmg'], { published_at: '2029-01-01T00:00:00Z' });
  assert.equal(read([old, ...inventedReleases()]).version, '0.0.9');
  assert.equal(read([...inventedReleases(), old]).version, '0.0.9');
});

test('what cannot be trusted stops the build', () => {
  const broken = (more) => () => read([{ ...releaseOf('v0.0.9', []), assets: [asset('v0.0.9', 'a.dmg', more)] }]);
  assert.throws(broken({ digest: null }), /no checksum/);
  assert.throws(broken({ digest: 'sha256:12' }), /no checksum/);
  assert.throws(broken({ size: 0 }), /no size/);
  assert.throws(broken({ browser_download_url: 'https://example.org/a.dmg' }), /this repository/);
  assert.throws(broken({ browser_download_url: 'javascript:alert(1)' }), /this repository/);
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
