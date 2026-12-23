// Written by Scripts/rebuild-core-modules from Tests/CoreModules/testcore. Don't edit.
#if DEBUG
  import WrappaExtensionKit
  import WrappaTestcoreHandlers

  /// testcore: a core module only tests have, in debug builds
  /// (docs/testing.md § "testcore and the modules' stand-ins").
  @_spi(Testing) public enum Testcore: CoreModule {
    public static let source = CoreModuleSource(
      name: "testcore", fileText: fileText, revision: "9607df56296e9e97",
      handlers: TestcoreHandlers.handlers, uses: [])

    static let fileText = ###"""
      # testcore: a core module only tests have, its handlers in
      # Tests/WrappaTestcoreHandlers (docs/testing.md § "testcore and the modules' stand-ins").
      REGISTER INSTRUCTION stamp ./Handlers/
      REGISTER INSTRUCTION peek ./Handlers/
      REGISTER INSTRUCTION fetch ./Handlers/
      REGISTER COMMAND-RUNNER --match=^tc\s ./Handlers/
      REGISTER PATH-SCHEME tc ./Handlers/
      REGISTER EDITOR --option=shout ./Handlers/
      REGISTER MOUNT-TYPE scratch ./Handlers/
      REGISTER WATCHABLE TICKS ./Handlers/
      REGISTER WATCHABLE REACHES ./Handlers/
      REGISTER TOOL echo ./Handlers/
      REGISTER TOOL fail ./Handlers/
      # Embedded as written, whatever a raw string would make of it: \#n, \#(x), """# and \##t.
      """###
  }
#endif
