// The Wrapp extension's client: it starts `wrappa lsp` once a Wrapp document is open, the
// grammar colouring it meanwhile, and alone where there's no wrappa; and it colours a
// `wrapp` block in the Markdown preview, which activates it too.
// docs/language-support.md § "VS Code"
import { accessSync, constants, readFileSync, statSync } from 'node:fs'
import { homedir } from 'node:os'
import { delimiter, isAbsolute, join } from 'node:path'
import * as vscode from 'vscode'
import { LanguageClient } from 'vscode-languageclient/node'
import { type Highlighter, loadHighlighter } from './preview'

let client: LanguageClient | undefined
/** Whether a Wrapp document has been open, so the language server is wanted. */
let wanted = false
const toldKey = 'wrapp.toldHowToInstallWrappa'

/** What of markdown-it the preview's plugin uses. */
interface MarkdownIt {
  options: { highlight?: ((code: string, lang: string, attrs: string) => string) | null }
}

export async function activate(
  context: vscode.ExtensionContext,
): Promise<{ extendMarkdownIt(md: MarkdownIt): MarkdownIt }> {
  const startIfWrapp = (document: vscode.TextDocument) => {
    if (wanted || document.languageId !== 'wrapp') return
    wanted = true
    void start(context)
  }
  vscode.workspace.textDocuments.forEach(startIfWrapp)
  context.subscriptions.push(
    vscode.workspace.onDidOpenTextDocument(startIfWrapp),
    vscode.workspace.onDidGrantWorkspaceTrust(() => restart(context)),
    vscode.workspace.onDidChangeConfiguration((event) => {
      if (event.affectsConfiguration('wrappa.path')) void restart(context)
    }),
  )
  let highlight: Highlighter | undefined
  try {
    highlight = await loadHighlighter(
      readFileSync(join(__dirname, 'wrapp.tmLanguage.json'), 'utf8'),
      readFileSync(join(__dirname, 'onig.wasm')),
    )
  } catch (error) {
    console.error(`Wrapp's blocks in the Markdown preview aren't coloured: ${String(error)}`)
  }
  return {
    // docs/language-support.md § "VS Code" - a `wrapp` block coloured in the preview.
    extendMarkdownIt(md) {
      const other = md.options.highlight
      md.options.highlight = (code, lang, attrs) =>
        highlight && lang?.trim().toLowerCase() === 'wrapp'
          ? highlight(code)
          : (other?.(code, lang, attrs) ?? '')
      return md
    },
  }
}

export async function deactivate(): Promise<void> {
  await stop()
}

async function restart(context: vscode.ExtensionContext): Promise<void> {
  await stop()
  if (wanted) await start(context)
}

async function stop(): Promise<void> {
  const running = client
  client = undefined
  await running?.stop()
}

async function start(context: vscode.ExtensionContext): Promise<void> {
  const setting = vscode.workspace.getConfiguration('wrappa').get<string>('path')?.trim()
  const wrappa = findWrappa(setting)
  if (!wrappa) {
    // docs/language-support.md § "VS Code" - without wrappa, the grammar alone, and a
    // message once saying how to install it.
    if (!context.globalState.get<boolean>(toldKey)) {
      await context.globalState.update(toldKey, true)
      const missing = setting
        ? `the setting wrappa.path names ${setting}, which isn't a program`
        : "wrappa isn't on the PATH"
      void vscode.window.showInformationMessage(
        `Wrapp files are coloured, but not checked or formatted: ${missing}. ` +
          'Install wrappa (https://wrappa.cals.cafe), or name it in the setting wrappa.path.',
      )
    }
    return
  }
  // docs/language-support.md § "In a folder not trusted" - nothing a file names is run.
  const args = vscode.workspace.isTrusted ? ['lsp'] : ['lsp', '--syntax-only']
  // Over stdio; naming the transport would add `--stdio`, which `wrappa lsp` doesn't take.
  const server = { command: wrappa, args }
  client = new LanguageClient(
    'wrapp',
    'Wrapp',
    { run: server, debug: server },
    { documentSelector: [{ language: 'wrapp' }] },
  )
  try {
    await client.start()
  } catch (error) {
    client = undefined
    void vscode.window.showErrorMessage(`wrappa's language server didn't start: ${String(error)}`)
  }
}

/** The setting `wrappa.path`, else the `wrappa` on the `PATH`. */
function findWrappa(setting: string | undefined): string | undefined {
  if (setting) {
    const path = setting.startsWith('~/') ? join(homedir(), setting.slice(2)) : setting
    return isAbsolute(path) ? (isProgram(path) ? path : undefined) : onPath(path)
  }
  return onPath('wrappa')
}

function onPath(name: string): string | undefined {
  for (const folder of (process.env.PATH ?? '').split(delimiter)) {
    if (folder && isProgram(join(folder, name))) return join(folder, name)
  }
  return undefined
}

function isProgram(path: string): boolean {
  try {
    accessSync(path, constants.X_OK)
    return statSync(path).isFile()
  } catch {
    return false
  }
}
