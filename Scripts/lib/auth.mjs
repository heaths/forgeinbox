// Finds credentials for Tolgee's REST API: an API key, or the Tolgee CLI's browser login.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

/** Where the Tolgee CLI keeps `authentication.json`, matching the CLI's own lookup. */
function cliConfigDirectory() {
  if (process.env.TOLGEE_CLI_CONFIG_PATH) return process.env.TOLGEE_CLI_CONFIG_PATH;
  switch (process.platform) {
    case 'darwin':
      return path.join(os.homedir(), 'Library', 'Application Support', 'tolgee');
    case 'win32':
      return path.join(process.env.APPDATA ?? os.homedir(), 'tolgee');
    default:
      return path.join(process.env.XDG_CONFIG_HOME ?? path.join(os.homedir(), '.config'), 'tolgee');
  }
}

/**
 * Returns request headers that authorize Tolgee API calls: `TOLGEE_API_KEY` if set, otherwise
 * the access token from `npx tolgee login`. The CLI refreshes that token, never this script,
 * because refresh tokens are single use; run any `tolgee` command first if it has expired.
 */
export function tolgeeAuthorization(apiUrl) {
  if (process.env.TOLGEE_API_KEY) return { 'X-API-Key': process.env.TOLGEE_API_KEY };

  const file = path.join(cliConfigDirectory(), 'authentication.json');
  const host = new URL(apiUrl).host;
  let login;
  try {
    login = JSON.parse(fs.readFileSync(file, 'utf8'))[host]?.user;
  } catch {
    // Missing or unreadable: reported below.
  }
  if (login?.type !== 'oauth' || !login.accessToken) {
    throw new Error(`Set TOLGEE_API_KEY or run \`npx tolgee login\` for ${host}.`);
  }
  if (login.accessExpires && login.accessExpires < Date.now()) {
    throw new Error('The Tolgee login has expired; run any `npx tolgee` command to refresh it, then try again.');
  }
  return { Authorization: `Bearer ${login.accessToken}` };
}
