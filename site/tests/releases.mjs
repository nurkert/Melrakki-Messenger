// SPDX-License-Identifier: AGPL-3.0-or-later
// Invented answers of the GitHub API. No test ever asks for a real release.
import { readFileSync } from 'node:fs';
import { parseBrand } from '../src/lib/brand.mjs';

export const { repository } = parseBrand(readFileSync(new URL('../../brand.yaml', import.meta.url), 'utf8'));

export const asset = (tag, name, more = {}) => ({
  name, size: 24_310_000, state: 'uploaded', digest: `sha256:${'0123456789abcdef'.repeat(4)}`,
  browser_download_url: `${repository}/releases/download/${tag}/${name}`, ...more,
});
export const releaseOf = (tag, names, more = {}) => ({
  tag_name: tag, draft: false, prerelease: true, published_at: '2030-01-02T10:00:00Z', assets: names.map((name) => asset(tag, name)), ...more,
});
/** The names of a release as tool/release_files.py writes them. */
export const namesOf = (version) => ['amd64.deb', 'arm64.deb', 'macos.dmg', 'android.apk', 'source.tar.gz', 'sbom.cdx.json'].map((end) => `app-preview_${version}_${end}`).concat('SHA256SUMS');
/** An early preview, because it can have files for every system. Everything but a file for Linux on ARM. */
export const inventedReleases = () => [releaseOf('preview-v0.0.9', namesOf('0.0.9').filter((name) => !name.endsWith('_arm64.deb')))];
