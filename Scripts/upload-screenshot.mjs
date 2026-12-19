#!/usr/bin/env node
// Uploads a screenshot to Tolgee for the keys it shows, giving translators context.
//
// Screenshots are rendered locally (e.g. from SwiftUI previews with Xcode), so this isn't part of CI.
// Each upload is labeled with --location; an earlier screenshot with the same label is replaced,
// while the key's screenshots from other locations are kept.
//
// Usage:
//   node Scripts/upload-screenshot.mjs <png> --location <label> --namespace <catalog> --key <key>...
// Example:
//   node Scripts/upload-screenshot.mjs .build/screenshots/MenuBar-Empty.png \
//     --location "MenuBarContentView: Empty" --namespace ForgeInbox \
//     --key "No Accounts" --key "Add Account…"
//
// Needs the screenshots.view, screenshots.upload and screenshots.delete scopes, plus keys.view and
// translations.view. `npx tolgee login` can't grant them, so set TOLGEE_API_KEY, e.g. in .env.

import fs from 'node:fs';
import path from 'node:path';
import { parseArgs } from 'node:util';
import { tolgeeAuthorization } from './lib/auth.mjs';
import { catalogs, tolgeeConfig } from './lib/config.mjs';

const { values, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    location: { type: 'string' },
    namespace: { type: 'string' },
    key: { type: 'string', multiple: true },
  },
});

const [image] = positionals;
const namespaces = catalogs().map((c) => c.namespace);
if (!image || !values.location || !values.namespace || !values.key?.length) {
  console.error('Usage: upload-screenshot.mjs <png> --location <label> --namespace <catalog> --key <key>...');
  process.exit(2);
}
if (!namespaces.includes(values.namespace)) {
  console.error(`Unknown namespace "${values.namespace}"; expected one of: ${namespaces.join(', ')}`);
  process.exit(2);
}

const config = tolgeeConfig();
const apiUrl = config.apiUrl ?? 'https://app.tolgee.io';
const project = `${apiUrl}/v2/projects/${config.projectId}`;
const authorization = tolgeeAuthorization(apiUrl);

async function api(urlPath, init = {}) {
  const response = await fetch(project + urlPath, { ...init, headers: { ...authorization, ...init.headers } });
  if (!response.ok) {
    throw new Error(`${init.method ?? 'GET'} ${urlPath}: ${response.status} ${await response.text()}`);
  }
  return response.status === 204 || response.headers.get('content-length') === '0' ? undefined : response.json();
}

const info = await api('/keys/info', {
  method: 'POST',
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify({
    keys: values.key.map((name) => ({ name, namespace: values.namespace })),
    languageTags: ['en'],
  }),
});
const found = info._embedded?.keys ?? [];

const missing = values.key.filter((name) => !found.some((k) => k.name === name));
if (missing.length) {
  console.error(`Not in Tolgee's ${values.namespace} namespace: ${missing.map((k) => `"${k}"`).join(', ')}`);
  console.error('Push the catalogs first (npm run l10n:push), and pass keys exactly as they appear in the catalog.');
  process.exit(1);
}

const bytes = fs.readFileSync(image);
for (const key of found) {
  const replaced = (key.screenshots ?? []).filter((s) => s.location === values.location).map((s) => s.id);
  if (replaced.length) {
    await api(`/keys/${key.id}/screenshots/${replaced.join(',')}`, { method: 'DELETE' });
  }

  const form = new FormData();
  form.append('screenshot', new Blob([bytes], { type: 'image/png' }), path.basename(image));
  form.append(
    'info',
    new Blob([JSON.stringify({ location: values.location })], { type: 'application/json' }),
  );
  await api(`/keys/${key.id}/screenshots`, { method: 'POST', body: form });
  console.log(`${replaced.length ? 'Replaced' : 'Added'} screenshot for "${key.name}"`);
}
