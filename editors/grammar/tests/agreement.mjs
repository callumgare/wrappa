// The grammar agrees with wrappa's own colouring: every case of expected-spans.json (the
// docs' examples, the core modules, a sample of fixtures, as HighlightSpansTests writes
// them) is tokenised as VS Code tokenises it, and the grammar's scopes at the start of
// each of wrappa's spans must include the span's (docs/documentation-tooling.md
// § "Keeping it current").
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import oniguruma from 'vscode-oniguruma';
import textmate from 'vscode-textmate';

const require = createRequire(import.meta.url);
const here = (name) => fileURLToPath(new URL(name, import.meta.url));

const wasm = readFileSync(require.resolve('vscode-oniguruma/release/onig.wasm'));
await oniguruma.loadWASM(wasm.buffer.slice(wasm.byteOffset, wasm.byteOffset + wasm.byteLength));
const registry = new textmate.Registry({
  onigLib: Promise.resolve({
    createOnigScanner: (patterns) => new oniguruma.OnigScanner(patterns),
    createOnigString: (text) => new oniguruma.OnigString(text),
  }),
  loadGrammar: async () =>
    textmate.parseRawGrammar(readFileSync(here('../wrapp.tmLanguage.json'), 'utf8'), 'wrapp.json'),
});
const grammar = await registry.loadGrammar('source.wrapp');

/** Each Unicode scalar's UTF-16 offset in a line: wrappa counts columns in scalars. */
const offsets = (line) => {
  const result = [];
  let index = 0;
  for (const scalar of line) {
    result.push(index);
    index += scalar.length;
  }
  return result;
};

const cases = JSON.parse(readFileSync(here('expected-spans.json'), 'utf8'));
let compared = 0;
const failures = [];
for (const item of cases) {
  const lines = item.text.split('\n').map((line) => line.replace(/\r$/, ''));
  let stack = textmate.INITIAL;
  const tokens = lines.map((line) => {
    const result = grammar.tokenizeLine(line, stack, 1000);
    if (result.stoppedEarly) failures.push(`${item.name}: tokenising stopped early`);
    stack = result.ruleStack;
    return result.tokens;
  });
  for (const [line, column, , scope] of item.spans) {
    const text = lines[line - 1];
    const start = offsets(text)[column - 1] ?? text.length;
    const token = tokens[line - 1].find((t) => t.startIndex <= start && start < t.endIndex);
    compared += 1;
    if (!token?.scopes.includes(scope)) {
      failures.push(
        `${item.name}:${line}:${column}: wrappa has ${scope}, the grammar ${token?.scopes.slice(1).join(' ') || 'nothing'}\n    ${text}\n    ${' '.repeat(start)}^`,
      );
    }
  }
}
if (failures.length > 0) {
  console.error(failures.join('\n'));
  console.error(`\n${failures.length} of ${compared} spans disagree, in ${cases.length} cases`);
  process.exit(1);
}
console.log(`the grammar agrees with wrappa: ${compared} spans in ${cases.length} cases`);
