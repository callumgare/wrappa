// Written by Scripts/rebuild-core-modules. Don't edit.
import WrappaCoreInstructions

#if DEBUG
  import WrappaTestcoreHandlers
#endif

/// Every core module's handlers wrappa has, by module: what the launcher serves a
/// plan's core handlers from, and checks their revision against
/// (docs/extensions/executable-handlers.md § "In a launch").
package enum CoreModuleTable {
  package static var handlers: CoreHandlerTable {
    var sets: [CoreHandlerSet] = []
    #if DEBUG
      sets.append(
        CoreHandlerSet(
          module: "testcore", path: "./Handlers/", revision: "bc765b6436980c70",
          handlers: TestcoreHandlers.handlers))
    #endif
    return CoreHandlerTable(sets)
  }
}
