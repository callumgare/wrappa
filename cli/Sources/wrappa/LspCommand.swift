import ArgumentParser
import Foundation
import Wrappa
import WrappaLanguageServer

/// docs/cli/lsp.md § "wrappa lsp"
struct Lsp: WrappaRunnable {
  static let configuration = CommandConfiguration(
    abstract: "A language server for code editors, on standard input and output.")

  @Flag(
    help:
      "Colours and the syntax's problems only: no full check and no formatting, so nothing a .wap file names is run."
  )
  var syntaxOnly = false

  func execute() async throws {
    let wrappa = syntaxOnly ? nil : try makeWrappa()
    let server = LanguageServer(wrappa: wrappa) { data in
      FileHandle.standardOutput.write(data)
    }
    let code = await server.serve(LanguageServer.standardInput())
    throw ExitCode(code)
  }
}
