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
        module: "rosetta", path: "./Handlers/", revision: "30426b7c26814cfa",
        handlers: RosettaHandlers.handlers))
    sets.append(
      CoreHandlerSet(
        module: "wine", path: "./Handlers/", revision: "d8c7a50b81e8e0a4",
        handlers: WineHandlers.handlers))
    #if DEBUG
      sets.append(
        CoreHandlerSet(
          module: "testcore", path: "./Handlers/", revision: "32578df73f4eaa22",
          handlers: TestcoreHandlers.handlers))
    #endif
    return CoreHandlerTable(sets)
  }
}
