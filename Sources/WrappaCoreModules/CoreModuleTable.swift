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
        module: "rosetta", path: "./Handlers/", revision: "e0722b7bf69ccc6f",
        handlers: RosettaHandlers.handlers))
    sets.append(
      CoreHandlerSet(
        module: "wine", path: "./Handlers/", revision: "1f5f6278ebd7a9ba",
        handlers: WineHandlers.handlers))
    #if DEBUG
      sets.append(
        CoreHandlerSet(
          module: "testcore", path: "./Handlers/", revision: "896cbcf25d8c91f4",
          handlers: TestcoreHandlers.handlers))
    #endif
    return CoreHandlerTable(sets)
  }
}
