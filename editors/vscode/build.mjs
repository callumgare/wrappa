// Builds the extension into dist/: the client bundled with esbuild, and the grammar, its
// Markdown injection and Oniguruma's WebAssembly copied in beside it (and wrappa's LICENSE beside its manifest),
// as an extension's files are its folder's alone
// (docs/language-support.md § "VS Code").
import { build } from 'esbuild'
import { copyFileSync, mkdirSync } from 'node:fs'
import { createRequire } from 'node:module'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
mkdirSync(join(here, 'dist'), { recursive: true })
for (const grammar of ['wrapp.tmLanguage.json', 'wrapp-markdown.tmLanguage.json']) {
  copyFileSync(join(here, '../grammar', grammar), join(here, 'dist', grammar))
}
// Oniguruma, the grammar's regular expressions, which the Markdown preview's colouring loads.
const require = createRequire(import.meta.url)
copyFileSync(require.resolve('vscode-oniguruma/release/onig.wasm'), join(here, 'dist/onig.wasm'))
// wrappa's licence, which the extension is under, beside its manifest for vsce.
copyFileSync(join(here, '../../LICENSE'), join(here, 'LICENSE'))
await build({
  entryPoints: [join(here, 'src/extension.ts')],
  outfile: join(here, 'dist/extension.js'),
  bundle: true,
  platform: 'node',
  format: 'cjs',
  target: 'node20',
  external: ['vscode'],
  minify: true,
  logLevel: 'warning',
})
