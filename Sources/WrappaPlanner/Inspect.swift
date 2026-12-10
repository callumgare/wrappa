import Foundation
import WrappaExtensionKit
import WrappaSyntax

/// What a Wrappfile offers, read without its inputs: its targets, its inputs and the
/// targets that may read each, and its signals with their data's schemas, so a caller can
/// ask only for what a target reads (docs/swift-api.md § "Checking and planning").
public struct Inspection: Sendable, Hashable {
  /// Each target: `nil` for the default build (when the top level has steps), then each
  /// stage of the Wrappfile's own, in the order written.
  public var targets: [String?]
  /// Each `INPUT` the Wrappfile declares, in the order written.
  public var inputs: [Input]
  /// Each signal the targets declare, by name, with its data's schema, in the order first
  /// planned.
  public var signals: [Signal]
  /// Each target that couldn't be planned without its inputs, and the problems that
  /// stopped it, in the order of `targets`: its signals aren't in `signals`, and its
  /// inputs are those it reached before it stopped.
  public var unplanned: [Unplanned] = []

  /// An input: its name, its kind as a schema, its default, and the targets that may read
  /// it (planning without inputs, where an `IF` only a plan decides may still not).
  public struct Input: Sendable, Hashable {
    public var name: String
    public var kind: JSONValue?
    public var defaultValue: JSONValue?
    public var readBy: [String?]
  }

  /// A target that couldn't be planned without its inputs, and why.
  public struct Unplanned: Sendable, Hashable {
    public var target: String?
    public var problems: [Problem]
  }

  /// A signal, and its data's schema, as the plan gives it.
  public struct Signal: Sendable, Hashable {
    public var name: String
    public var schema: JSONValue
  }
}

extension Planner {
  /// Parses and binds a Wrappfile, then plans each of its targets as `lint` does, with no
  /// inputs, noting the inputs each reaches and the signals it declares. Problems found
  /// parsing or binding are thrown; a target that fails to plan without its inputs still
  /// counts what it reached.
  package static func inspect(_ request: PlanningRequest) async throws(PlanningFailed)
    -> Inspection
  {
    let text: String
    do {
      text = try String(contentsOf: request.wrappfile, encoding: .utf8)
    } catch {
      throw PlanningFailed(
        problems: [
          Problem(
            check: "file-missing",
            message:
              "can't read \(request.wrappfile.path(percentEncoded: false)): \(error.localizedDescription)",
            location: nil)
        ], warnings: [])
    }
    var given = request
    given.inputs = [:]
    given.target = nil
    let program = Program.load(request.wrappfile, text: text, access: request.access)
    var base = Planning(request: given, lint: true)
    base.prepare(program)
    if !base.problems.isEmpty {
      throw PlanningFailed(problems: base.problems, warnings: base.warnings)
    }
    var targets: [String?] = Planning.hasSteps(base.program.files[0].bound.nodes) ? [nil] : []
    targets += base.graph.order.filter { $0.file == 0 }.map { base.graph.stages[$0]!.display }
    var inputs = base.declaredInputs()
    var signals: [Inspection.Signal] = []
    var unplanned: [Inspection.Unplanned] = []
    for target in targets {
      var one = given
      one.target = target
      var planning = Planning(request: one, lint: true)
      planning.prepare(program)
      do {
        let plan = try await planning.plan()
        for signal in plan.signals where !signals.contains(where: { $0.name == signal.name }) {
          signals.append(.init(name: signal.name, schema: signal.schema))
        }
      } catch {
        // Recorded, not dropped, so a caller knows the target's signals may be missing.
        unplanned.append(.init(target: target, problems: error.problems))
      }
      for index in inputs.indices where planning.scope.inputsReached.contains(inputs[index].name) {
        inputs[index].readBy.append(target)
      }
    }
    return Inspection(targets: targets, inputs: inputs, signals: signals, unplanned: unplanned)
  }
}

extension Planning {
  /// The `INPUT`s the built Wrappfile declares, each once, with its kind and default,
  /// in the order written: at its top level, in its stages, in the plain blocks of
  /// either (an `IF`'s branches, a `LAYER-HINT`), and in its `REGISTER` blocks, where
  /// it's declared in the stage using it (docs/wrappfile/input.md § "Declaring one").
  mutating func declaredInputs() -> [Inspection.Input] {
    var found: [Inspection.Input] = []
    func walk(_ nodes: [Node]) -> [Node] {
      nodes.flatMap { node in
        [node] + walk(node.body ?? []) + node.branches.flatMap { walk($0.body) }
      }
    }
    for node in walk(program.files[0].tree.nodes) where node.keyword.uppercased() == "INPUT" {
      guard let name = Self.name(of: node), !found.contains(where: { $0.name == name }) else {
        continue
      }
      let (schema, defaultValue) = kind(of: node, "INPUT", value: nil)
      var known: JSONValue?
      if case .value(let value)? = defaultValue { known = value }
      found.append(.init(name: name, kind: schema?.json, defaultValue: known, readBy: []))
    }
    return found
  }
}
