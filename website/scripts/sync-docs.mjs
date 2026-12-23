// Copies the published docs from docs/ into Starlight's content folder, as
// docs/documentation-tooling.md § "Single sources" decides: each page's title taken from
// its `# ` heading, and the links between them rewritten to the site's URLs. The copies
// are written at build time and never committed or edited.
//
//   node scripts/sync-docs.mjs
//
// A link to something in the repository that isn't published (a contributor doc, a plan,
// a source file) is kept as its text, or, with WRAPPA_REPO_URL set
// (https://github.com/<owner>/wrappa), made a link to the file in the repository.
import { mkdir, readFile, readdir, rm, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const website = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const repo = path.resolve(website, '..');
const docs = path.join(repo, 'docs');
const content = path.join(website, 'src/content/docs');
const publicFolder = path.join(website, 'public');

/** The published docs, under docs/: whole folders (with their subfolders), or single files. */
export const published = [
  'guide/',
  'wrapp/',
  'building/',
  'extensions/',
  'modules/',
  'cli/',
  'formats/',
  'execution-model.md',
  'glossary.md',
  'architecture.md',
  'app-runtime.md',
  'cli.md',
  'check-ids.md',
  'swift-api.md',
  'own-launcher.md',
  'language-support.md',
  'goals-and-principles.md',
  'isolation.md',
  'testing.md',
  'internals/',
  'documentation-tooling.md',
];

/** What the site keeps in the content folder that isn't a copied doc. */
const own = new Set(['cli-reference']);

const repoURL = process.env.WRAPPA_REPO_URL?.replace(/\/$/, '');

/** The pictures a page can show, copied beside the published docs as they are. */
const pictures = /\.(png|jpe?g|svg|webp|gif)$/i;

/**
 * The files a page links to for a reader to fetch as they are (a JSON Schema), served at
 * their path under docs/: `building/wrappa-events-1.schema.json` is
 * `/building/wrappa-events-1.schema.json`.
 */
const served = /\.schema\.json$/;

/** Every file under a folder of docs/, as paths under docs/, in order. */
export async function filesUnder(folder) {
  const files = [];
  for (const entry of (await readdir(path.join(docs, folder), { withFileTypes: true })).sort((a, b) =>
    a.name.localeCompare(b.name),
  )) {
    if (entry.isDirectory()) files.push(...(await filesUnder(folder + entry.name + '/')));
    else files.push(folder + entry.name);
  }
  return files;
}

/** Every published doc, as a path under docs/. */
export async function publishedDocs() {
  const files = [];
  for (const entry of published) {
    if (entry.endsWith('/')) files.push(...(await filesUnder(entry)).filter((n) => n.endsWith('.md')));
    else files.push(entry);
  }
  return files;
}

/** Every picture in a published folder, as a path under docs/. */
async function publishedPictures() {
  const files = [];
  for (const entry of published.filter((e) => e.endsWith('/'))) {
    files.push(...(await filesUnder(entry)).filter((n) => pictures.test(n)));
  }
  return files;
}

/** Every file served as it is (a JSON Schema) in a published folder, as a path under docs/. */
export async function publishedFiles() {
  const files = [];
  for (const entry of published.filter((e) => e.endsWith('/'))) {
    files.push(...(await filesUnder(entry)).filter((n) => served.test(n)));
  }
  return files;
}

/** A doc's URL on the site: `wrapp/instructions.md` is `/wrapp/instructions/`. */
function pageURL(doc) {
  return '/' + doc.replace(/\.md$/, '') + '/';
}

/**
 * A link's new target, from the doc it's in, or null to keep only its text. Links outside
 * the repository, and to a heading in the same page, are kept as they are.
 */
function rewrite(target, from, pages) {
  if (/^[a-z][a-z0-9+.-]*:/i.test(target) || target.startsWith('#')) return target;
  const [file, anchor] = target.split('#');
  const resolved = path.posix.normalize(path.posix.join(path.posix.dirname(from), file));
  // A picture in a published folder is copied beside its page, so its link stays as it is.
  if (pictures.test(file) && published.some((e) => e.endsWith('/') && resolved.startsWith(e))) return target;
  // A file served as it is, at its path under docs/.
  if (served.test(file) && published.some((e) => e.endsWith('/') && resolved.startsWith(e))) return '/' + resolved;
  if (pages.has(resolved)) {
    // The `# ` heading is the page's title on the site, which has no id of its own.
    const title = anchor && anchor === pages.get(resolved);
    return pageURL(resolved) + (anchor && !title ? '#' + anchor : '');
  }
  // An article in a target's DocC catalog is a page of the API reference, under /api/.
  const article = resolved.match(/^\.\.\/Sources\/([^/]+)\/\1\.docc\/([^/]+)\.md$/);
  // A catalog's own page (`WineKit.docc/WineKit.md`) is the module's page, at its folder.
  if (article && article[1] === article[2]) return `/api/documentation/${article[1].toLowerCase()}/`;
  if (article) return `/api/documentation/${article[1].toLowerCase()}/${article[2].toLowerCase()}`;
  if (!repoURL) return null;
  const inRepo = path.posix.normalize(path.posix.join('docs', resolved));
  if (inRepo.startsWith('../')) return null;
  return `${repoURL}/blob/main/${inRepo}` + (anchor ? '#' + anchor : '');
}

/** The doc's text with its links rewritten, leaving fenced code and inline code alone. */
function rewriteLinks(text, from, pages, unlinked) {
  // The text between fenced blocks, each rewritten whole, as a link's text may run onto
  // the next line.
  const parts = [];
  let prose = [];
  let fenced = false;
  const flush = () => {
    if (prose.length > 0) parts.push(rewriteProse(prose.join('\n'), from, pages, unlinked));
    prose = [];
  };
  for (const line of text.split('\n')) {
    if (/^\s*(```|~~~)/.test(line)) {
      if (!fenced) flush();
      fenced = !fenced;
      parts.push(line);
    } else if (fenced) {
      parts.push(line);
    } else {
      prose.push(line);
    }
  }
  flush();
  return parts.join('\n');
}

/** Prose with its links rewritten. */
function rewriteProse(text, from, pages, unlinked) {
  // A link inside inline code (`[x](y)` written as code) stays as it is; a link whose
  // text is code ([`WAIT`](instructions.md#wait)) is a link.
  // A code span ends at its paragraph's end, as a stray backtick isn't one.
  const code = [...text.matchAll(/(`+)(?:(?!\n[ \t]*\n)[^`])*?\1(?!`)/g)].map((m) => [
    m.index,
    m.index + m[0].length,
  ]);
  const inCode = (offset) => code.some(([start, end]) => offset > start && offset < end);
  return text.replace(/\[((?:[^[\]`]|`[^`]*`)*)\]\(([^)\s]+)\)/g, (whole, label, target, offset) => {
    if (inCode(offset)) return whole;
    const rewritten = rewrite(target, from, pages);
    if (rewritten === null) {
      unlinked.push(`${from}: ${target}`);
      return label;
    }
    return `[${label}](${rewritten})`;
  });
}

/** A heading's id, as GitHub and Astro (github-slugger) make it. */
export function slug(heading) {
  return heading
    .toLowerCase()
    .replace(/[^\p{L}\p{N}\s_-]/gu, '')
    .replace(/\s/g, '-');
}

/** Front matter for a doc, its title its `# ` heading's text. */
function frontMatter(title, doc) {
  const lines = ['---', `title: ${JSON.stringify(title)}`];
  // The source of each page, for a reader who wants it, when the repository is public.
  if (repoURL) lines.push(`editUrl: ${JSON.stringify(`${repoURL}/edit/main/docs/${doc}`)}`);
  lines.push('---', '');
  return lines.join('\n');
}

export async function syncDocs() {
  await mkdir(content, { recursive: true });
  for (const name of await readdir(content)) {
    if (!own.has(name)) await rm(path.join(content, name), { recursive: true, force: true });
  }
  const docsToCopy = await publishedDocs();
  // Each page, by its doc, with its title's id, which a link to the title names.
  const pages = new Map();
  for (const doc of docsToCopy) {
    const heading = (await readFile(path.join(docs, doc), 'utf8')).match(/^# (.+)\n/);
    pages.set(doc, heading ? slug(heading[1]) : null);
  }
  const unlinked = [];
  for (const doc of docsToCopy) {
    const text = await readFile(path.join(docs, doc), 'utf8');
    const heading = text.match(/^# (.+)\n/);
    if (!heading) throw new Error(`docs/${doc} doesn't start with a "# " heading`);
    const title = heading[1].replace(/`/g, '');
    const body = rewriteLinks(text.slice(heading[0].length), doc, pages, unlinked);
    const destination = path.join(content, doc);
    await mkdir(path.dirname(destination), { recursive: true });
    await writeFile(destination, frontMatter(title, doc) + body.replace(/^\n+/, ''));
  }
  const picturesToCopy = await publishedPictures();
  for (const picture of picturesToCopy) {
    const destination = path.join(content, picture);
    await mkdir(path.dirname(destination), { recursive: true });
    await writeFile(destination, await readFile(path.join(docs, picture)));
  }
  // Those copied by an earlier run go first, so one no longer published isn't served.
  for (const file of await readdir(publicFolder, { recursive: true })) {
    if (served.test(file)) await rm(path.join(publicFolder, file), { force: true });
  }
  const filesToServe = await publishedFiles();
  for (const file of filesToServe) {
    const destination = path.join(publicFolder, file);
    await mkdir(path.dirname(destination), { recursive: true });
    await writeFile(destination, await readFile(path.join(docs, file)));
  }
  console.log(
    `sync-docs: copied ${docsToCopy.length} docs, ${picturesToCopy.length} pictures and ${filesToServe.length} files served as they are; ${unlinked.length} links to what isn't published kept as text` +
      (repoURL ? '' : ' (set WRAPPA_REPO_URL to link them to the repository)'),
  );
  return docsToCopy;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  await syncDocs();
}
