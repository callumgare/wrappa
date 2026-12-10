import Foundation
@_spi(Testing) import Wrappa

/// The library, as every command uses it. `WRAPPA_TEST_ROOT`, which only the CLI's tests
/// set, puts everything wrappa keeps of the account's and the Mac's (its caches, stores,
/// downloads and temporary files) under that folder, so a test never touches the real
/// ones (docs/implementation-notes.md § "Testing the CLI"). It isn't documented for anyone
/// else.
func makeWrappa() throws -> Wrappa {
  var configuration = Configuration()
  if let root = ProcessInfo.processInfo.environment["WRAPPA_TEST_ROOT"], !root.isEmpty {
    try configuration.isolate(under: URL(fileURLWithPath: root, isDirectory: true))
  }
  return try Wrappa(configuration: configuration)
}
