// Written by Scripts/rebuild-core-modules. Don't edit.
import WrappaCoreInstructions
import WrappaRosettaHandlers
import WrappaWineHandlers

#if DEBUG
  import WrappaTestcoreHandlers
#endif

/// Every core module's handlers wrappa has, by module: what the launcher serves a
/// plan's core handlers from, and checks their revision against
/// (docs/extensions/executable-handlers.md § "In a launch").
package enum CoreModuleTable {
  package static var handlers: CoreHandlerTable {
    var sets: [CoreHandlerSet] = []
    sets.append(
      CoreHandlerSet(
        module: "rosetta", path: "./Handlers/", revision: "1d8e5f884890aac7",
        handlers: RosettaHandlers.handlers))
    sets.append(
      CoreHandlerSet(
        module: "wine", path: "./Handlers/", revision: "64ab36c218e69b6e",
        handlers: WineHandlers.handlers))
    #if DEBUG
      sets.append(
        CoreHandlerSet(
          module: "testcore", path: "./Handlers/", revision: "7675337a8be3d301",
          handlers: TestcoreHandlers.handlers))
    #endif
    return CoreHandlerTable(sets)
  }
}
