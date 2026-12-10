import Foundation
@_spi(Testing) import Wrappa

/// The library, as every command uses it. In a debug build, as the CLI's tests use,
/// `WRAPPA_TEST_ROOT` puts everything wrappa keeps of the account's and the Mac's (its
/// caches, stores, downloads and temporary files) under that folder, so a test never
/// touches the real ones (docs/implementation-notes.md § "Testing the CLI"). A release
/// build ignores it, and it isn't documented for anyone else.
func makeWrappa() throws -> Wrappa {
  var configuration = Configuration()
  #if DEBUG
    if let root = ProcessInfo.processInfo.environment["WRAPPA_TEST_ROOT"], !root.isEmpty {
      try configuration.isolate(under: URL(fileURLWithPath: root, isDirectory: true))
    }
  #endif
  return try Wrappa(configuration: configuration)
}
