// Written by Scripts/rebuild-core-modules from Modules/rosetta. Don't edit.
import Wrappa
import WrappaRosettaHandlers

/// The core module rosetta (docs/modules/rosetta.md).
public enum Rosetta: CoreModule {
  /// The module, as wrappa reads it: its Wrappfile, its handlers and the modules it uses.
  public static let source = CoreModuleSource(
    name: "rosetta", wrappfile: wrappfile, revision: "62a400faf863fd15",
    handlers: RosettaHandlers.handlers,
    uses: [])

  static let wrappfile = #"""
    # rosetta: x86_64 code on Apple silicon, through Rosetta (docs/modules/rosetta.md). Its
    # handlers are Sources/WrappaRosettaHandlers, its library Sources/RosettaKit.

    # Whether a build's ROSETTA::REQUIRE has put the helper in the app, which a launch's reads
    # when it's planned: the module's own, set only by its handlers.
    STATE helper-added = false

    REGISTER INSTRUCTION require ./Handlers/
    """#
}
