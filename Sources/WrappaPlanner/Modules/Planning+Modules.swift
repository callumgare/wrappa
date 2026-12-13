import WrappaExtensionKit
import WrappaSyntax

// `USE` along the run order: the module's params worked out, its top level run once, and
// its names made the importer's.
// - docs/modules/overview.md § "Importing"
// - docs/modules/overview.md § "Its params"
// - docs/execution-model.md § "A module's top level"
extension Planning {
  mutating func planUse(_ node: BoundStatement) async {
    let syntax = node.syntax
    guard let module = program.files[scope.file].imports[syntax.location] else {
      Self.markUnread(syntax, in: &scope.names)
      return
    }
    let values = paramValues(of: module, given: syntax)
    if let instance = instances[module] {
      // docs/modules/overview.md § "Its params" - one instance in a build: two USEs giving
      // it different values fail the plan, at the second.
      let known = { (values: [String: Evaluated]) in
        values.values.allSatisfy { if case .value = $0 { true } else { false } }
      }
      if known(values), known(instance.values), values != instance.values,
        !checked.valuesDiffer.contains(module)
      {
        checked.valuesDiffer.insert(module)
        let plain = { (values: [String: Evaluated]) in
          values.compactMapValues { if case .value(let value) = $0 { value } else { nil } }
        }
        problems.append(
          valuesDiffer(module, plain(instance.values), instance.at, plain(values), syntax.location))
      }
    } else {
      await runModuleTopLevel(module, values: values, at: syntax.location)
    }
    var brought = instances[module]?.names ?? [:]
    for key in graph.order where key.file == module {
      brought["stage." + key.name] = NameEntry(
        id: DeclID(module, graph.stages[key]!.node.syntax.location), stage: key)
    }
    // docs/extensions/extension-points.md § "Its name and forms" - a scheme's name is
    // global, and so are the unpackers and schemes a module registers: never under its name.
    let global = brought.filter { NameKey.isGlobal($0.key) }
    for (key, entry) in global where scope.names[key] == nil { scope.names[key] = entry }
    brought = brought.filter { !NameKey.isGlobal($0.key) }
    if let name = Program.moduleName(of: syntax) {
      scope.names[NameKey.module(name)] = NameEntry(id: DeclID(scope.file, syntax.location))
      brought = NameKey.prefixed(brought, name + "::")
    } else if !Program.isDirect(syntax) {
      return
    }
    for (key, entry) in brought where scope.names[key] == nil { scope.names[key] = entry }
  }

  /// A module's top level, run once, without a tree, the first time the build reaches a
  /// `USE` of it: its declarations and `SET`s take effect, its steps never run, and its
  /// `APP`s and `LAUNCH`es are its own default build's.
  /// See docs/execution-model.md § "A module's top level".
  private mutating func runModuleTopLevel(
    _ module: Int, values: [String: Evaluated], at location: SourceLocation
  ) async {
    let outside = place
    if atTopLevel {
      topNames = scope.names
      topRecords = (app, launch)
    }
    instances[module] = ModuleInstance(values: values, names: [:], at: location)
    enter(
      PlanningPlace(
        names: [:], params: values, file: module, steps: [], app: AppRecord(), launch: nil,
        hasTree: false, stage: nil, expansion: Expansion()))
    // docs/wrapp/states-and-signals.md § "The builder's events" - a module's PARAMs at
    // its first USE.
    noteParams(of: program.files[module].bound.nodes)
    await planNodes(program.files[module].bound.nodes)
    let names = scope.names
    instances[module]?.names = names
    enter(outside)
  }

  /// The values a `USE` gives its module's `PARAM`s, each worked out where the `USE` is
  /// and checked against its kind, its paths in the importer's folder; one left out is its
  /// default, its paths in the module's (docs/wrapp/types.md § "Text with a meaning" -
  /// resolved where it's given). One the module doesn't declare, or one with no default
  /// left out, the scope check reports.
  private mutating func paramValues(of module: Int, given use: Node) -> [String: Evaluated] {
    let declared = program.files[module].tree.nodes.prefix { $0.keyword.uppercased() == "PARAM" }
    var values: [String: Evaluated] = [:]
    for case .option(let option) in use.items where option.name != "checksum" {
      guard let param = declared.first(where: { ParamLine($0).name == option.name }) else {
        continue
      }
      let schema = kind(of: param, "PARAM", value: nil).schema ?? .text
      let value = optionEvaluated(option, schema)
      values[option.name] = given(value, schema, "--\(option.name)", at: option.location)
    }
    let importer = scope.file
    scope.file = module
    defer { scope.file = importer }
    for param in declared {
      guard let name = ParamLine(param).name, values[name] == nil else { continue }
      let (schema, defaultValue) = kind(of: param, "PARAM", value: nil)
      values[name] = defaultValue ?? (schema?.type == "boolean" ? .value(false) : .unknown)
    }
    return values
  }
}
