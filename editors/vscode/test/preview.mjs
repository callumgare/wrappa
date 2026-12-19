// The Markdown preview's colouring: a `wrapp` block's Wrapp as HTML, each token in the
// highlight.js class the preview's stylesheet colours, and the rest escaped
// (docs/language-support.md § "VS Code" - a `wrapp` block coloured in the preview).
// src/preview.ts is bundled with esbuild and run here, with no VS Code.
import { build } from 'esbuild'
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { fileURLToPath } from 'node:url'

const require = createRequire(import.meta.url)
const here = (name) => fileURLToPath(new URL(name, import.meta.url))

const bundle = await build({
  entryPoints: [here('../src/preview.ts')],
  bundle: true,
  platform: 'node',
  format: 'esm',
  write: false,
  logLevel: 'warning',
})
const { loadHighlighter } = await import(
  `data:text/javascript;base64,${Buffer.from(bundle.outputFiles[0].text).toString('base64')}`
)
const highlight = await loadHighlighter(
  readFileSync(here('../../grammar/wrapp.tmLanguage.json'), 'utf8'),
  readFileSync(require.resolve('vscode-oniguruma/release/onig.wasm')),
)

const failures = []
function expectIn(code, wanted) {
  const html = highlight(code)
  if (!html.includes(wanted)) failures.push(`${JSON.stringify(code)} → ${html}\n  lacks ${wanted}`)
}

expectIn('RUN true', '<span class="hljs-keyword">RUN</span>')
expectIn('ADD --chmod=755 a b', '<span class="hljs-attr">--chmod')
expectIn('# A comment', '<span class="hljs-comment"># A comment</span>')
expectIn('CONST name = "a <b> & c"', '<span class="hljs-string">"a &lt;b&gt; &amp; c"</span>')
expectIn('IF ${const.x == 1}\nEND', '<span class="hljs-number">1</span>')
// A statement continued onto the next line is still read as one.
expectIn('RUN echo \\\n  "two"\nSTAGE game\nEND', '\n<span class="hljs-keyword">STAGE</span>')
// A block's text keeps its lines, without the newline markdown-it ends it with.
const lines = highlight('RUN a\nRUN b\n')
if (lines.split('\n').length !== 2) failures.push(`two lines became ${JSON.stringify(lines)}`)
// Nothing outside a tag is left unescaped.
if (/<(?!\/?span)/.test(highlight('RUN echo <x>'))) failures.push('a < was left unescaped')

if (failures.length > 0) {
  console.error(failures.join('\n'))
  process.exit(1)
}
console.log("markdown preview: a `wrapp` block's Wrapp is coloured, and escaped")
