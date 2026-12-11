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
        module: "rosetta", path: "./Handlers/", revision: "4937d0447aaa8085",
        handlers: RosettaHandlers.handlers))
    sets.append(
      CoreHandlerSet(
        module: "wine", path: "./Handlers/", revision: "a1d6e0434992a5f7",
        handlers: WineHandlers.handlers))
    #if DEBUG
      sets.append(
        CoreHandlerSet(
          module: "testcore", path: "./Handlers/", revision: "0d059fb2ecf3057d",
          handlers: TestcoreHandlers.handlers))
    #endif
    return CoreHandlerTable(sets)
  }
}
