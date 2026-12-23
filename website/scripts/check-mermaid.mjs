// Parses every ```mermaid block in the docs, as the site draws them in the browser: a
// diagram that doesn't parse would otherwise show only an error box, and no build fails.
// docs/writing-docs.md § "Diagrams".
//
//   node scripts/check-mermaid.mjs
//
// Exits 1, listing each block that doesn't parse, with its file and line.
import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { JSDOM } from 'jsdom';

// Mermaid sanitizes labels with DOMPurify, which needs a window: jsdom's.
const { window } = new JSDOM('');
globalThis.window = window;
globalThis.document = window.document;
globalThis.DOMParser = window.DOMParser;
const { default: mermaid } = await import('mermaid');

const docs = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../docs');

function* markdown(folder) {
  for (const entry of readdirSync(folder, { withFileTypes: true })) {
    const at = path.join(folder, entry.name);
    if (entry.isDirectory() && entry.name !== 'historical-plans') yield* markdown(at);
    else if (entry.isFile() && entry.name.endsWith('.md')) yield at;
  }
}

const problems = [];
let blocks = 0;
for (const file of markdown(docs)) {
  const lines = readFileSync(file, 'utf8').split('\n');
  for (let i = 0; i < lines.length; i++) {
    if (lines[i].trim() !== '```mermaid') continue;
    const start = i + 1;
    const body = [];
    for (i++; i < lines.length && lines[i].trim() !== '```'; i++) body.push(lines[i]);
    blocks++;
    try {
      await mermaid.parse(body.join('\n'));
    } catch (error) {
      problems.push(`${path.relative(docs, file)}:${start}: ${String(error.message).split('\n')[0]}`);
    }
  }
}
if (problems.length) {
  console.error(`${problems.length} diagram(s) don't parse:\n${problems.join('\n')}`);
  process.exit(1);
}
console.log(`${blocks} diagram(s) parse`);
