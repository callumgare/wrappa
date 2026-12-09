import ArgumentParser
import Foundation

// argument-parser exits 64 (EX_USAGE) when the command line is wrong; wrappa's code
// for that is 2 (docs/cli.md § "The `wrappa` CLI").
do {
  var command = try WrappaCommand.parseAsRoot()
  try command.run()
} catch {
  let code = WrappaCommand.exitCode(for: error)
  if code == .validationFailure {
    let message = WrappaCommand.fullMessage(for: error)
    FileHandle.standardError.write(Data((message.isEmpty ? "" : message + "\n").utf8))
    exit(ExitCodes.usage)
  }
  WrappaCommand.exit(withError: error)
}
