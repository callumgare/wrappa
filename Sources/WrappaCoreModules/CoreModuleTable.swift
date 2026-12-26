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
        module: "rosetta", path: "./Handlers/", revision: "18d8a006a0d3d019",
        handlers: RosettaHandlers.handlers))
    sets.append(
      CoreHandlerSet(
        module: "wine", path: "./Handlers/", revision: "c6252b3dbf90a9b7",
        handlers: WineHandlers.handlers))
    #if DEBUG
      sets.append(
        CoreHandlerSet(
          module: "testcore", path: "./Handlers/", revision: "0b30346b927f105e",
          handlers: TestcoreHandlers.handlers))
    #endif
    return CoreHandlerTable(sets)
  }
}
