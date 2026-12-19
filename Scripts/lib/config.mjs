// Reads the catalog list from the Tolgee CLI config so there is one list of catalogs.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

/** The repository root. */
export const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');

/** Reads `.tolgeerc.json`. */
export function tolgeeConfig() {
  return JSON.parse(fs.readFileSync(path.join(root, '.tolgeerc.json'), 'utf8'));
}

/** Lists the String Catalogs as `{ namespace, path }` with paths relative to the repository root. */
export function catalogs() {
  return tolgeeConfig().push.files.map(({ namespace, path }) => ({ namespace, path }));
}
