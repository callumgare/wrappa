// Builds the extension into dist/: the client bundled with esbuild, and the grammar
// copied in beside it, as an extension's files are its folder's alone
// (docs/language-support.md § "VS Code").
import { build } from 'esbuild'
import { copyFileSync, mkdirSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
mkdirSync(join(here, 'dist'), { recursive: true })
copyFileSync(join(here, '../grammar/wrapp.tmLanguage.json'), join(here, 'dist/wrapp.tmLanguage.json'))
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
