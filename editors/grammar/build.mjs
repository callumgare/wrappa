// Writes wrapp.tmLanguage.json from wrapp.tmLanguage.yaml: each {{name}} in a pattern
// becomes the keywords of x-wrapp-keywords.name as an alternation, and {{end}} where a
// statement ends. With --check, writes nothing and fails if the JSON isn't current.
import { readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import yaml from 'js-yaml';

const here = (name) => fileURLToPath(new URL(name, import.meta.url));
const source = yaml.load(readFileSync(here('wrapp.tmLanguage.yaml'), 'utf8'));
const lists = source['x-wrapp-keywords'];

/**
 * A line's end that isn't a lone ` \` continuing it, before the line break an engine
 * adds to each line, so never after it.
 * docs/wrapp/syntax.md § "Words and quoting"
 */
const end = String.raw`(?<![ \t]\\)(?<![ \t]\\[ \t])(?<![ \t]\\[ \t]{2})(?=\n)`;

const escape = (text) => text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
/** Keywords as an alternation, longest first, their words split by blanks. */
const alternation = (keywords) =>
  [...keywords]
    .sort((a, b) => b.length - a.length)
    .map((keyword) => keyword.split(' ').map(escape).join(String.raw`[ \t]+`))
    .join('|');

function expand(value) {
  if (typeof value === 'string') {
    return value.replace(/\{\{(\w+)\}\}/g, (_, name) => {
      if (name === 'end') return end;
      if (!lists[name]) throw new Error(`no x-wrapp-keywords.${name}`);
      return alternation(lists[name]);
    });
  }
  if (Array.isArray(value)) return value.map(expand);
  if (value && typeof value === 'object') {
    return Object.fromEntries(
      Object.entries(value).map(([key, inner]) => [key, key === 'x-wrapp-keywords' ? inner : expand(inner)]),
    );
  }
  return value;
}

const grammar = {
  $comment: 'Written by Scripts/rebuild-grammar from wrapp.tmLanguage.yaml: edit that instead.',
  ...expand(source),
};
const json = JSON.stringify(grammar, null, 2) + '\n';
const target = here('wrapp.tmLanguage.json');
if (process.argv.includes('--check')) {
  let current = '';
  try {
    current = readFileSync(target, 'utf8');
  } catch {}
  if (current !== json) {
    console.error('editors/grammar/wrapp.tmLanguage.json is stale: run Scripts/regenerate grammar');
    process.exit(1);
  }
} else {
  writeFileSync(target, json);
}
