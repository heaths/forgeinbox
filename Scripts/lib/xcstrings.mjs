// Helpers for reading and writing Xcode String Catalogs (.xcstrings).
import fs from 'node:fs';

// Xcode sorts object keys with ICU collation (numeric), falling back to code-unit order for ties.
const collator = new Intl.Collator('en', { numeric: true });

/** Compares object keys the way Xcode orders them in a String Catalog. */
export function compareKeys(a, b) {
  return collator.compare(a, b) || (a < b ? -1 : a > b ? 1 : 0);
}

/** Serializes a value as JSON formatted exactly like Xcode writes String Catalogs. */
export function serialize(value, indent = '') {
  if (value === null || typeof value !== 'object') {
    return JSON.stringify(value);
  }
  const inner = indent + '  ';
  if (Array.isArray(value)) {
    if (value.length === 0) return '[]';
    return '[\n' + value.map((v) => inner + serialize(v, inner)).join(',\n') + '\n' + indent + ']';
  }
  const keys = Object.keys(value).sort(compareKeys);
  if (keys.length === 0) return '{\n\n' + indent + '}';
  return (
    '{\n' +
    keys.map((k) => inner + JSON.stringify(k) + ' : ' + serialize(value[k], inner)).join(',\n') +
    '\n' + indent + '}'
  );
}

/** Reads and parses a String Catalog. */
export function readCatalog(path) {
  return JSON.parse(fs.readFileSync(path, 'utf8'));
}

/** Writes a String Catalog in Xcode's format, keeping the file's trailing newline (Xcode omits it). */
export function writeCatalog(path, catalog) {
  const newline = !fs.existsSync(path) || fs.readFileSync(path, 'utf8').endsWith('\n');
  fs.writeFileSync(path, serialize(catalog) + (newline ? '\n' : ''));
}

// printf-style specifiers Apple's String(format:) accepts, or an escaped percent sign.
const SPECIFIER =
  /%%|%(?:(\d+)\$)?([-+ #0']*(?:\d+|\*)?(?:\.(?:\d+|\*))?(?:hh|h|ll|l|q|z|t|j|L)?([@dDiuUxXoOfFeEgGaAcCsSp]))/g;

/** The kind of argument a conversion character expects. */
function argumentKind(conversion) {
  switch (conversion) {
    case '@': return 'object';
    case 'd': case 'D': case 'i': case 'u': case 'U':
    case 'x': case 'X': case 'o': case 'O': return 'integer';
    case 'f': case 'F': case 'e': case 'E': case 'g': case 'G': case 'a': case 'A': return 'double';
    case 'c': case 'C': return 'char';
    case 's': case 'S': return 'cstring';
    case 'p': return 'pointer';
  }
}

/**
 * Lists the format arguments in a string as `{ position, kind, text }`, numbering
 * unpositioned specifiers in order like `String(format:)` does.
 */
export function placeholders(value) {
  const result = [];
  let next = 0;
  for (const match of value.matchAll(SPECIFIER)) {
    if (match[0] === '%%') continue;
    const position = match[1] ? Number(match[1]) : ++next;
    result.push({ position, kind: argumentKind(match[3]), text: match[0] });
  }
  return result;
}

/** Rewrites every specifier with an explicit position so `%@ %@` equals `%1$@ %2$@`. */
export function canonicalize(value) {
  let next = 0;
  return value.replace(SPECIFIER, (m, pos, body) => (m === '%%' ? m : `%${pos ?? ++next}$${body}`));
}

/** Returns each string unit in a localization as `[form, stringUnit]`, e.g. `['plural.one', {...}]`. */
export function stringUnits(localization) {
  const units = [];
  if (localization?.stringUnit) units.push(['', localization.stringUnit]);
  for (const [kind, forms] of Object.entries(localization?.variations ?? {})) {
    for (const [form, entry] of Object.entries(forms)) {
      units.push(...stringUnits(entry).map(([sub, unit]) => [[kind, form, sub].filter(Boolean).join('.'), unit]));
    }
  }
  return units;
}
