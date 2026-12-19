#!/usr/bin/env node
// Checks String Catalogs for broken or missing translations.
//
// Errors (exit 1): a translation's format arguments differ from the source string, or a
// translation is empty. Warnings: a language has no translation for a string, or a source
// string uses a specifier Tolgee can't convert (only %@ and %lld round-trip reliably).
// In GitHub Actions, findings become annotations and a coverage table goes to the job summary.

import fs from 'node:fs';
import path from 'node:path';
import { catalogs, root } from './lib/config.mjs';
import { placeholders, readCatalog, stringUnits } from './lib/xcstrings.mjs';

const inActions = !!process.env.GITHUB_ACTIONS;
const ROUND_TRIPPABLE = /^%(\d+\$)?(@|lld)$/;
let errors = 0;
let warnings = 0;
const rows = [];

for (const { namespace, path: catalogPath } of catalogs()) {
  const text = fs.readFileSync(path.join(root, catalogPath), 'utf8');
  const catalog = readCatalog(path.join(root, catalogPath));
  const source = catalog.sourceLanguage;
  const entries = Object.entries(catalog.strings).filter(([, e]) => e.shouldTranslate !== false);
  const languages = new Set(entries.flatMap(([, e]) => Object.keys(e.localizations ?? {})));
  languages.delete(source);

  const report = (level, key, message) => {
    if (level === 'error') errors++;
    else warnings++;
    if (inActions) {
      const line = lineOf(text, key);
      console.log(`::${level} file=${catalogPath}${line ? `,line=${line}` : ''}::${escape(`"${key}": ${message}`)}`);
    } else {
      console.log(`${level}: ${catalogPath}: "${key}": ${message}`);
    }
  };

  const coverage = Object.fromEntries([...languages].map((l) => [l, { reviewed: 0, review: 0, missing: 0 }]));

  for (const [key, entry] of entries) {
    const sourceValue = entry.localizations?.[source]?.stringUnit?.value ?? key;
    const expected = placeholders(sourceValue);

    const unconvertible = expected.filter((p) => !ROUND_TRIPPABLE.test(p.text));
    if (unconvertible.length) {
      report('warning', key, `${unconvertible.map((p) => p.text).join(', ')} won't round-trip through Tolgee; interpolate an Int (%lld) or a String (%@) instead`);
    }

    for (const language of languages) {
      const localization = entry.localizations?.[language];
      const units = stringUnits(localization);
      if (units.length === 0 || units.every(([, u]) => u.state === 'new')) {
        coverage[language].missing++;
        report('warning', key, `no ${language} translation`);
        continue;
      }
      if (units.every(([, u]) => u.state === 'translated')) coverage[language].reviewed++;
      else coverage[language].review++;

      for (const [form, unit] of units) {
        const where = form ? `${language} ${form}` : language;
        if (!unit.value?.trim()) {
          report('error', key, `empty ${where} translation`);
          continue;
        }
        const problem = comparePlaceholders(expected, placeholders(unit.value), form.startsWith('plural.'));
        if (problem) report('error', key, `${where}: ${problem}`);
      }
    }
  }

  for (const [language, c] of Object.entries(coverage)) {
    rows.push({ namespace, language, total: entries.length, ...c });
  }
}

const table = [
  '| Catalog | Language | Reviewed | Needs review | Missing |',
  '| --- | --- | ---: | ---: | ---: |',
  ...rows.map((r) => `| ${r.namespace} | ${r.language} | ${r.reviewed} / ${r.total} | ${r.review} | ${r.missing} |`),
].join('\n');

console.log(`\n${table}\n\n${errors} error(s), ${warnings} warning(s)`);
if (process.env.GITHUB_STEP_SUMMARY) {
  fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, `## Translations\n\n${table}\n\n${errors} error(s), ${warnings} warning(s)\n`);
}
process.exit(errors ? 1 : 0);

/**
 * Describes how a translation's arguments differ from the source's, or returns undefined.
 * Plural forms may omit arguments (e.g. "one item") but may not add or retype them.
 */
function comparePlaceholders(expected, actual, isPluralForm) {
  const kinds = new Map(expected.map((p) => [p.position, p.kind]));
  for (const p of actual) {
    if (!kinds.has(p.position)) return `${p.text} has no matching argument in the source`;
    if (kinds.get(p.position) !== p.kind) return `${p.text} expects a different type than the source's argument ${p.position}`;
  }
  if (!isPluralForm) {
    const used = new Set(actual.map((p) => p.position));
    const missing = expected.filter((p) => !used.has(p.position));
    if (missing.length) return `missing ${missing.map((p) => p.text).join(', ')}`;
  }
  return undefined;
}

function lineOf(text, key) {
  const index = text.indexOf(`\n    ${JSON.stringify(key)} : {`);
  return index < 0 ? undefined : text.slice(0, index + 1).split('\n').length;
}

function escape(message) {
  return message.replace(/%/g, '%25').replace(/\r/g, '%0D').replace(/\n/g, '%0A');
}
