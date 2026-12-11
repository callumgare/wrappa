import Foundation
@_spi(Testing) import Wrappa
import WrappaRosetta

/// Every core module wrappa ships, as the CLI includes them all
/// (docs/cli.md § "wrappa module"; docs/swift-api.md § "Configuring" - the wrappa CLI gives
/// them all).
let shippedCoreModules: [any CoreModule.Type] = [Rosetta.self]

/// The library, as every command uses it. In a debug build, as the CLI's tests use,
/// `WRAPPA_TEST_ROOT` puts everything wrappa keeps of the account's and the Mac's (its
/// caches, stores, downloads and temporary files) under that folder, so a test never
/// touches the real ones (docs/implementation-notes.md § "Testing the CLI"), and gives the
/// test-only core module `testcore`. A release build ignores it, and it isn't documented
/// for anyone else.
/// docs/implementation-notes.md § "Testing core modules".
func makeWrappa() throws -> Wrappa {
  var configuration = Configuration(coreModules: shippedCoreModules)
  #if DEBUG
    if let root = ProcessInfo.processInfo.environment["WRAPPA_TEST_ROOT"], !root.isEmpty {
      try configuration.isolate(under: URL(fileURLWithPath: root, isDirectory: true))
      configuration.coreModules.append(Testcore.self)
    }
  #endif
  return try Wrappa(configuration: configuration)
}
