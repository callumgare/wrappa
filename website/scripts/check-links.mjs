// Checks the built site: every page a published doc should have, the CLI reference, the
// Swift API reference with every public product, the search index, and every internal
// link in every page (its page, and its heading when it names one).
//
//   node scripts/check-links.mjs [dist]
//
// Exits 1, listing what's wrong, when anything is.
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const website = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const dist = path.resolve(website, process.argv[2] ?? 'dist');
const docs = path.resolve(website, '../docs');
const { publishedDocs, publishedFiles } = await import('./sync-docs.mjs');

const problems = [];

/** Every file under a folder. */
function walk(folder) {
  return readdirSync(folder).flatMap((name) => {
    const full = path.join(folder, name);
    return statSync(full).isDirectory() ? walk(full) : [full];
  });
}

/** The file a site path is served from, or null. */
function served(sitePath) {
  const file = path.join(dist, decodeURIComponent(sitePath));
  if (sitePath.endsWith('/')) return existsSync(path.join(file, 'index.html')) ? path.join(file, 'index.html') : null;
  if (existsSync(file) && statSync(file).isFile()) return file;
  if (existsSync(path.join(file, 'index.html'))) return path.join(file, 'index.html');
  return null;
}

// Every published doc has its page.
const expected = await publishedDocs();
for (const doc of expected) {
  const page = '/' + doc.replace(/\.md$/, '') + '/';
  if (!served(page)) problems.push(`docs/${doc} has no page at ${page}`);
}

// Every file a published doc links to as it is (a JSON Schema) is served at its path.
for (const file of await publishedFiles()) {
  if (!served('/' + file)) problems.push(`docs/${file} isn't served at /${file}`);
}

// The CLI reference, the search index, and the API reference with every public product.
for (const page of ['/', '/cli-reference/wrappa/', '/cli-reference/wrappa-build/', '/cli-reference/wrappa-store-list/']) {
  if (!served(page)) problems.push(`no page ${page}`);
}
if (!served('/pagefind/pagefind.js')) problems.push('no search index (pagefind/pagefind.js)');
for (const product of ['Wrappa', 'WrappaRuntime', 'WrappaExtensionKit', 'WineKit', 'WineHostKit', 'RosettaKit', 'WrappaWine', 'WrappaRosetta']) {
  const page = `/api/documentation/${product.toLowerCase()}/`;
  if (!served(page)) problems.push(`the API reference has no ${product} (${page})`);
  if (!served(`/api/data/documentation/${product.toLowerCase()}.json`)) problems.push(`the API reference has no data for ${product}`);
}
if (!served('/api/documentation/')) problems.push('the API reference has no landing page (/api/documentation/)');

// Every internal link in the site's own pages. DocC's pages under /api/ are an app that
// renders from its JSON, so their links are DocC's to check (--warnings-as-errors).
const ids = new Map();
function idsOf(file) {
  if (!ids.has(file)) {
    const html = readFileSync(file, 'utf8');
    ids.set(file, new Set([...html.matchAll(/\sid="([^"]*)"/g)].map((m) => m[1])));
  }
  return ids.get(file);
}

let checked = 0;
const pages = walk(dist).filter((f) => f.endsWith('.html') && !f.startsWith(path.join(dist, 'api') + path.sep));
for (const file of pages) {
  const html = readFileSync(file, 'utf8');
  const relative = path.relative(dist, path.dirname(file)).split(path.sep).join('/');
  const here = relative ? `/${relative}/` : '/';
  for (const match of html.matchAll(/\s(?:href|src)="([^"]*)"/g)) {
    const raw = match[1].replace(/&amp;/g, '&');
    if (/^(?:[a-z][a-z0-9+.-]*:|\/\/)/i.test(raw) || raw === '') continue;
    const url = new URL(raw, 'https://site' + here);
    const target = raw.startsWith('#') ? file : served(url.pathname);
    checked += 1;
    const where = path.relative(dist, file);
    if (!target) {
      problems.push(`${where}: ${raw} leads nowhere`);
      continue;
    }
    const fragment = decodeURIComponent(url.hash.slice(1));
    if (fragment && target.endsWith('.html') && !target.startsWith(path.join(dist, 'api') + path.sep) && !idsOf(target).has(fragment)) {
      problems.push(`${where}: ${raw} names a heading ${path.relative(dist, target)} doesn't have`);
    }
  }
}

if (problems.length > 0) {
  console.error(problems.join('\n'));
  console.error(`check-links: ${problems.length} problems`);
  process.exit(1);
}
console.log(`check-links: ${pages.length} pages, ${checked} internal links, all resolve; ${expected.length} docs published, the API reference and search index present`);
