// Colours a Markdown block fenced as `wrapp` in VS Code's Markdown preview with Wrapp's
// grammar (docs/language-support.md § "VS Code"). The preview colours code with
// highlight.js, not TextMate grammars, so each token's scopes are given the highlight.js
// class the preview's own stylesheet colours for the theme. No `vscode` here, so a test
// runs it in Node.
import * as oniguruma from 'vscode-oniguruma'
import * as textmate from 'vscode-textmate'

/**
 * The highlight.js class for a scope, by its prefix; a token takes its innermost scope's
 * that has one, so a string's escape is the escape's.
 */
const classes: [string, string][] = [
  ['comment', 'hljs-comment'],
  ['constant.character.escape', 'hljs-meta'],
  ['string', 'hljs-string'],
  ['constant.numeric', 'hljs-number'],
  ['constant.language', 'hljs-literal'],
  ['punctuation.section.interpolation', 'hljs-meta'],
  ['keyword.operator', 'hljs-operator'],
  ['keyword', 'hljs-keyword'],
  ['entity.name.namespace', 'hljs-title'],
  ['entity.name.variable', 'hljs-variable'],
  ['variable.parameter.option', 'hljs-attr'],
  ['support.type.property-name', 'hljs-attr'],
  ['variable.language', 'hljs-built_in'],
  ['variable', 'hljs-variable'],
]

function classOf(scopes: string[]): string | undefined {
  for (let index = scopes.length - 1; index >= 0; index--) {
    const scope = scopes[index]
    const found = classes.find(([prefix]) => scope === prefix || scope.startsWith(`${prefix}.`))
    if (found) return found[1]
  }
  return undefined
}

function escape(text: string): string {
  return text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
}

/** A block's Wrapp as the preview's HTML: each coloured token a `<span>`, the rest escaped. */
export type Highlighter = (code: string) => string

/** Loads the grammar (its JSON) on Oniguruma (its `onig.wasm`), and returns its highlighter. */
export async function loadHighlighter(grammarJSON: string, onigWasm: Uint8Array): Promise<Highlighter> {
  await oniguruma.loadWASM(
    onigWasm.buffer.slice(onigWasm.byteOffset, onigWasm.byteOffset + onigWasm.byteLength) as ArrayBuffer,
  )
  const registry = new textmate.Registry({
    onigLib: Promise.resolve({
      createOnigScanner: (patterns: string[]) => new oniguruma.OnigScanner(patterns),
      createOnigString: (text: string) => new oniguruma.OnigString(text),
    }),
    loadGrammar: async (scopeName: string) =>
      scopeName === 'source.wrapp' ? textmate.parseRawGrammar(grammarJSON, 'wrapp.tmLanguage.json') : null,
  })
  const grammar = await registry.loadGrammar('source.wrapp')
  if (!grammar) throw new Error("Wrapp's grammar didn't load")
  return (code) => {
    let stack = textmate.INITIAL
    return code
      .replace(/\n$/, '')
      .split('\n')
      .map((line) => {
        const result = grammar.tokenizeLine(line, stack)
        stack = result.ruleStack
        // Neighbouring tokens of one class are one span: a string's quotes and its text.
        const runs: { name: string | undefined; text: string }[] = []
        for (const token of result.tokens) {
          const name = classOf(token.scopes)
          const text = line.slice(token.startIndex, token.endIndex)
          const last = runs[runs.length - 1]
          if (last && last.name === name) last.text += text
          else runs.push({ name, text })
        }
        return runs
          .map(({ name, text }) => (name ? `<span class="${name}">${escape(text)}</span>` : escape(text)))
          .join('')
      })
      .join('\n')
  }
}
