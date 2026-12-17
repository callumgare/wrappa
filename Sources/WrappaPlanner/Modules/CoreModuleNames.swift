// Written by Scripts/rebuild-core-modules. Don't edit.

/// Every core module's name this wrappa has, whether or not the program using wrappa
/// includes it: a `USE` of any other bare name is of no core module
/// (docs/modules/overview.md § "Importing").
package enum CoreModuleNames {
  package static var all: Set<String> {
    var names: Set<String> = ["rosetta", "wine"]
    #if DEBUG
      names.formUnion(["testcore"])
    #endif
    return names
  }
}
