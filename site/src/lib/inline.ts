// SPDX-License-Identifier: AGPL-3.0-or-later
// Scripts that have to run before the first paint stand in the page itself. The content policy names each by its hash,
// so the page and the policy have to see the same text.
import { createHash } from 'node:crypto';

/** The script without its comments. */
export const inline = (source: string) => source.replace(/\/\*[\s\S]*?\*\/|^\s*\/\/.*$/gm, '').trim();
export const hashOf = (script: string) => `'sha256-${createHash('sha256').update(script).digest('base64')}'`;
