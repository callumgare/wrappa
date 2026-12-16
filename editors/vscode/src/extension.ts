// The Wrapp extension's client: it starts `wrappa lsp` for `.wap` files, the grammar
// colouring them meanwhile, and alone where there's no wrappa.
// docs/language-support.md § "VS Code"
import { accessSync, constants, statSync } from 'node:fs'
import { homedir } from 'node:os'
import { delimiter, isAbsolute, join } from 'node:path'
import * as vscode from 'vscode'
import { LanguageClient } from 'vscode-languageclient/node'

let client: LanguageClient | undefined
const toldKey = 'wrapp.toldHowToInstallWrappa'

export async function activate(context: vscode.ExtensionContext): Promise<void> {
  await start(context)
  context.subscriptions.push(
    vscode.workspace.onDidGrantWorkspaceTrust(() => restart(context)),
    vscode.workspace.onDidChangeConfiguration((event) => {
      if (event.affectsConfiguration('wrappa.path')) void restart(context)
    }),
  )
}

export async function deactivate(): Promise<void> {
  await stop()
}

async function restart(context: vscode.ExtensionContext): Promise<void> {
  await stop()
  await start(context)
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
