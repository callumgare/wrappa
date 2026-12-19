// The Markdown injection colours a block fenced as `wrapp` with Wrapp's grammar, and
// nothing else (docs/language-support.md § "VS Code" - a block fenced as `wrapp` is
// coloured in Markdown). VS Code's Markdown grammar isn't a package, so a Markdown
// grammar of no rules stands in for it: the injection's own rules find the fences.
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import oniguruma from 'vscode-oniguruma';
import textmate from 'vscode-textmate';

const require = createRequire(import.meta.url);
const here = (name) => fileURLToPath(new URL(name, import.meta.url));

const wasm = readFileSync(require.resolve('vscode-oniguruma/release/onig.wasm'));
await oniguruma.loadWASM(wasm.buffer.slice(wasm.byteOffset, wasm.byteOffset + wasm.byteLength));
const files = {
  'source.wrapp': '../wrapp.tmLanguage.json',
  'markdown.wrapp.codeblock': '../wrapp-markdown.tmLanguage.json',
};
const registry = new textmate.Registry({
  onigLib: Promise.resolve({
    createOnigScanner: (patterns) => new oniguruma.OnigScanner(patterns),
    createOnigString: (text) => new oniguruma.OnigString(text),
  }),
  loadGrammar: async (scopeName) => {
    if (scopeName === 'text.html.markdown') {
      return textmate.parseRawGrammar(
        JSON.stringify({ scopeName, patterns: [] }),
        'markdown.json',
      );
    }
    const file = files[scopeName];
    return file ? textmate.parseRawGrammar(readFileSync(here(file), 'utf8'), file) : null;
  },
  getInjections: (scopeName) =>
    scopeName === 'text.html.markdown' ? ['markdown.wrapp.codeblock'] : undefined,
});
const grammar = await registry.loadGrammar('text.html.markdown');

/** Each line of `text` with the scopes of its tokens, as VS Code tokenises it. */
function tokenise(text) {
  let stack = textmate.INITIAL;
  return text.split('\n').map((line) => {
    const result = grammar.tokenizeLine(line, stack);
    stack = result.ruleStack;
    return { line, scopes: result.tokens.flatMap((token) => token.scopes) };
  });
}

const failures = [];
function expect(lines, index, wanted, present) {
  const { line, scopes } = lines[index];
  if (scopes.includes(wanted) !== present) {
    failures.push(`line ${index + 1} (${JSON.stringify(line)}) ${present ? 'lacks' : 'has'} ${wanted}`);
  }
}

const instruction = 'keyword.other.instruction.wrapp';
const embedded = 'meta.embedded.block.wrapp';

// A block's first line is Wrapp's, and so is a line inside a block.
const plain = tokenise(['```wrapp', 'RUN true', 'ADD a b', '```', 'RUN prose'].join('\n'));
expect(plain, 0, embedded, false);
expect(plain, 1, instruction, true);
expect(plain, 2, instruction, true);
expect(plain, 3, embedded, false);
expect(plain, 4, instruction, false);

// The closing fence ends a statement a `\` left continuing.
const continued = tokenise(['```wrapp', 'RUN echo \\', '```', 'RUN prose'].join('\n'));
expect(continued, 1, instruction, true);
expect(continued, 2, embedded, false);
expect(continued, 3, embedded, false);

// A block in a list item is indented as the item is.
const indented = tokenise(['- An item:', '', '  ```wrapp', '  LAUNCH MacOS/tool', '  ```'].join('\n'));
expect(indented, 3, instruction, true);
expect(indented, 3, embedded, true);
expect(indented, 4, embedded, false);

// Another language's block isn't Wrapp's.
const other = tokenise(['```text', 'RUN true', '```', '```dockerfile', 'RUN true', '```'].join('\n'));
for (let index = 0; index < 6; index++) expect(other, index, embedded, false);

if (failures.length > 0) {
  console.error(failures.join('\n'));
  process.exit(1);
}
console.log('markdown injection: a `wrapp` block is coloured as Wrapp, and nothing else');
