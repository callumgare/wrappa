import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// A module's tools: `REGISTER TOOL <name> <path>`, its signature asked by the pre-pass as a
// code instruction's is, and read from the module's top level without a tree.
// - docs/extensions/extension-points.md § "REGISTER TOOL"
// - docs/extensions/extension-protocol.md § "Tools"
// - docs/cli.md § "wrappa module"
extension Program {
  /// What `wrappa module` takes itself, which no tool may declare
  /// (docs/cli.md § "wrappa module" - --format, --help and --allow-path are wrappa's).
  static let wrappaModuleOptions = ["format", "help", "allow-path"]

  /// A tool's signature, read: its options as written (none of a step's own), its
  /// arguments, and `returns`. One declaring an option `wrappa module` takes fails the
  /// `REGISTER` line (`reserved-option`).
  static func toolRegistration(
    _ implementation: HandlerImplementation, _ json: JSONValue, what: String,
    at location: SourceLocation
  ) -> (HandlerRegistration, Problem?) {
    var signature: CodeSignature
    do {
      signature = try CodeSignature(json: json)
    } catch {
      return (
        .unsigned(
          implementation,
          Problem(
            check: "refused",
            message: "the handler \(implementation.shown)'s signature for \(what) can't be "
              + "read: \(error.message)", location: location)), nil
      )
    }
    let declared = Set(json["options"]?["properties"]?.objectValue?.keys.map { $0 } ?? [])
    // A step's own options (`--timeout`, …) are a code instruction's, never a tool's.
    signature.slots.removeAll { $0.role == .option && !declared.contains($0.name) }
    let reserved = wrappaModuleOptions.filter(declared.contains)
    if !reserved.isEmpty {
      return (
        .failed,
        Problem(
          check: "reserved-option",
          message: "\(what)'s signature declares "
            + reserved.map { "--" + $0 }.joined(separator: " and ")
            + ", which wrappa module takes itself", location: location)
      )
    }
    return (.tool(implementation, signature), nil)
  }
}

/// A module's tool, as its file's top level registers it.
package struct ModuleToolEntry: Sendable {
  package var name: String
  package var implementation: HandlerImplementation
  /// Its options and arguments, as a code instruction's are.
  package var slots: [SlotDeclaration]
  /// Its signature as the handler gave it: `options`, `arguments`, `returns`.
  package var returns: Schema?
  package var at: SourceLocation
}

/// A module's tools, and its params' values: given, or their defaults; nil for one with
/// no default that wasn't given.
package struct ModuleTools: Sendable {
  package var tools: [ModuleToolEntry]
  package var params: [String: JSONValue?]
  /// What's wrong with the params given: the caller's mistake, not the module's.
  package var paramProblems: [Problem] = []
}

/// A module whose tools can't be found: its problems.
package struct ModuleToolsFailed: Error, Sendable {
  package var problems: [Problem]
}

extension Planner {
  /// A module's tools: its file read as a Wrappfile given to `wrappa lint` is, its
  /// handlers asked their signatures, and each `REGISTER TOOL` at its top level, in order;
  /// and its params, from what's given (docs/cli.md § "wrappa module").
  package static func tools(_ request: PlanningRequest, params given: [String: GivenInput])
    async throws(ModuleToolsFailed) -> ModuleTools
  {
    let text: String
    do {
      // docs/modules/overview.md § "Core modules" - a core module's file is wrappa's own.
      if let core = request.coreModules.values.first(where: { $0.url == request.wrappfile }) {
        text = core.wrappfile
      } else {
        text = try String(contentsOf: request.wrappfile, encoding: .utf8)
      }
    } catch {
      throw ModuleToolsFailed(problems: [
        Problem(
          check: "file-missing",
          message: "can't read \(request.wrappfile.path(percentEncoded: false)): "
            + error.localizedDescription, location: nil)
      ])
    }
    var planning = Planning(request: request, lint: true)
    let program = await Program.load(request.wrappfile, text: text, request: request)
    planning.prepare(program)
    let tools = planning.moduleTools()
    let (params, paramProblems) = planning.moduleParams(given)
    // What a build needs and a module's file needn't have (a target, a LAUNCH) isn't
    // looked for: only what reading it found wrong.
    let problems = Planning.once(planning.problems).filter { $0.check != "nothing-to-build" }
    if !problems.isEmpty { throw ModuleToolsFailed(problems: problems) }
    return ModuleTools(tools: tools, params: params, paramProblems: paramProblems)
  }
}

extension Planning {
  /// Each `REGISTER TOOL` at the module's top level, in order, with what the pre-pass
  /// read of it; one without a signature is a problem.
  mutating func moduleTools() -> [ModuleToolEntry] {
    var tools: [ModuleToolEntry] = []
    guard let file = program.files.first else { return [] }
    for node in file.tree.nodes where node.keyword.uppercased() == "REGISTER TOOL" {
      guard let name = node.firstPlainWord?.literal else { continue }
      switch program.code.handler(in: file.url, at: node.location) {
      case .tool(let implementation, let signature)?:
        tools.append(
          ModuleToolEntry(
            name: name, implementation: implementation, slots: signature.slots,
            returns: signature.returns, at: node.location))
      case .unsigned(_, let problem)?:
        problems.append(problem)
      default:
        break
      }
    }
    return tools
  }

  /// The module's params: each its value given, read by its kind as `--input` reads one,
  /// or its default; nil for one with neither. What's wrong with what was given (a value
  /// not of its param's kind, a param the module doesn't declare) is the caller's, and
  /// comes back on its own; what's wrong with a `PARAM` line itself (a default not of
  /// its kind) is the module's, among `problems`.
  mutating func moduleParams(_ given: [String: GivenInput]) -> (
    values: [String: JSONValue?], givenProblems: [Problem]
  ) {
    guard let file = program.files.first else { return ([:], []) }
    scope.file = 0
    let declared = file.tree.nodes.prefix { $0.keyword.uppercased() == "PARAM" }
    var values: [String: JSONValue?] = [:]
    var givenProblems: [Problem] = []
    for param in declared {
      guard let name = ParamLine(param).name else { continue }
      let (schema, defaultValue) = kind(of: param, "PARAM", value: nil)
      if let value = given[name] {
        let before = problems.count
        let read = readGiven(
          value, name: name, schema: schema ?? .text, at: param.location, keyword: "PARAM")
        givenProblems += problems[before...]
        problems.removeSubrange(before...)
        // One given that can't be read is declared all the same: its problem is enough.
        if case .value(let read) = read { values[name] = read } else { values[name] = .some(nil) }
      } else if case .value(let value)? = defaultValue {
        values[name] = value
      } else if schema?.type == "boolean" {
        values[name] = .bool(false)
      } else {
        values[name] = .some(nil)
      }
    }
    for name in given.keys.sorted() where values[name] == nil {
      givenProblems.append(
        Problem(
          check: "unknown-option",
          message: "the module declares no PARAM \(name)", location: nil))
    }
    return (values, givenProblems)
  }
}
