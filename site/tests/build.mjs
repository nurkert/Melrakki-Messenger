// SPDX-License-Identifier: AGPL-3.0-or-later
// Builds the site for the browser tests: as a fork without an imprint and without a release, with an invented imprint and
// an invented release, and with a long imprint.
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { certificate, invented, inventedLong, serve } from './https.mjs';
import { inventedReleases } from './releases.mjs';

const root = fileURLToPath(new URL('..', import.meta.url));
const build = (folder, env) => new Promise((done, fail) => {
  const { IMPRINT_URL: _, RELEASES_URL: _r, RELEASES_TOKEN: _t, ...clean } = process.env;
  const child = spawn('npx', ['astro', 'build', '--silent', '--outDir', folder], { cwd: root, env: { ...clean, ...env }, stdio: 'inherit' });
  child.on('exit', (code) => (code ? fail(new Error(`build into ${folder} failed`)) : done()));
});

const files = certificate();
const server = await serve(files, (request, answer) => request.url === '/releases'
  ? answer.writeHead(200, { 'content-type': 'application/json' }).end(JSON.stringify(inventedReleases()))
  : answer.writeHead(200, { 'content-type': 'text/html; charset=utf-8' }).end(request.url === '/long' ? inventedLong : invented));
try {
  await build('dist', {});
  await build('test-results/with-imprint', { IMPRINT_URL: `${server.address}/impressum`, RELEASES_URL: `${server.address}/releases`, NODE_EXTRA_CA_CERTS: files.cert });
  await build('test-results/with-long-imprint', { IMPRINT_URL: `${server.address}/long`, NODE_EXTRA_CA_CERTS: files.cert });
} finally {
  await server.close();
  files.remove();
}
