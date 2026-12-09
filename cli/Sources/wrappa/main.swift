import ArgumentParser
import Foundation

// argument-parser exits 64 (EX_USAGE) when the command line is wrong, and prints
// `Error:`; wrappa's code for that is 2, and a failure prints `error:`
// (docs/cli.md § "The `wrappa` CLI").
do {
  var command = try WrappaCommand.parseAsRoot()
  if let runnable = command as? any WrappaRunnable {
    try await runnable.execute()
  } else {
    try command.run()
  }
} catch {
  let code = WrappaCommand.exitCode(for: error)
  if code == .validationFailure {
    var message = WrappaCommand.fullMessage(for: error)
    if message.hasPrefix("Error: ") {
      message = "error: " + message.dropFirst("Error: ".count)
    }
    FileHandle.standardError.write(Data((message.isEmpty ? "" : message + "\n").utf8))
    exit(ExitCodes.usage)
  }
  WrappaCommand.exit(withError: error)
}
