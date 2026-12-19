#!/usr/bin/env node
// Marks source-language (English) strings Reviewed in Tolgee.
//
// Tolgee ignores String Catalog states on import, so every pushed string arrives as Translated.
// Source strings come from code that was reviewed before it reached main, so they're reviewed.
//
// Usage: node Scripts/review-source-strings.mjs
//   Uses TOLGEE_API_KEY (CI) or else the Tolgee CLI's browser login (`npx tolgee login`).

import { tolgeeAuthorization } from './lib/auth.mjs';
import { tolgeeConfig } from './lib/config.mjs';

const config = tolgeeConfig();
const apiUrl = config.apiUrl ?? 'https://app.tolgee.io';
const project = `${apiUrl}/v2/projects/${config.projectId}`;
const authorization = tolgeeAuthorization(apiUrl);

async function api(path, init = {}) {
  const response = await fetch(project + path, {
    ...init,
    headers: { ...authorization, 'Content-Type': 'application/json', ...init.headers },
  });
  if (!response.ok) {
    throw new Error(`${init.method ?? 'GET'} ${path}: ${response.status} ${await response.text()}`);
  }
  return response.json();
}

const languages = await api('/languages?size=100');
const base = languages._embedded.languages.find((l) => l.base);

const keyIds = [];
for (let cursor; ; ) {
  const query = new URLSearchParams({ size: '250', languages: base.tag, filterState: `${base.tag},TRANSLATED` });
  if (cursor) query.set('cursor', cursor);
  const page = await api(`/translations?${query}`);
  keyIds.push(...(page._embedded?.keys ?? []).map((k) => k.keyId));
  if (!page.nextCursor || !page._embedded?.keys?.length) break;
  cursor = page.nextCursor;
}

if (keyIds.length === 0) {
  console.log(`All ${base.tag} strings are already reviewed.`);
} else {
  await api('/start-batch-job/set-translation-state', {
    method: 'POST',
    body: JSON.stringify({ keyIds, languageIds: [base.id], state: 'REVIEWED' }),
  });
  console.log(`Marking ${keyIds.length} ${base.tag} string(s) reviewed.`);
}
