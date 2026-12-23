import WrappaExtensionKit
import WrappaSyntax

// What a `RUN` or `START` arms or waits for: `--monitor-process`, `--ready-when`,
// `--fail-when`, `--done-when` (docs/wrapp/states-and-signals.md § "Arming a signal").
extension Planning {
  /// The signals a step's options name, each checked: one given a process must take one,
  /// first, any parameters after it with defaults. `asName` is the `AS` name the step
  /// gives its process, as written. Nil when one's wrong, which is reported.
  mutating func stepSignals(
    _ keyword: String, _ use: InstructionUse, at location: SourceLocation, code: Bool = false,
    asName: String? = nil
  )
    async -> [StepSignal]?
  {
    guard keyword == "RUN" || keyword == "START" || code else { return [] }
    var result: [StepSignal] = []
    var good = true
    for option in use.options {
      guard let role = StepSignal.Role(rawValue: option.name),
        let name = option.value?.stringValue
      else { continue }
      guard let decl = signalDecl(named: name, at: location) else {
        good = false
        continue
      }
      // docs/wrapp/states-and-signals.md § "Arming a signal" - --ready-when, and
      // --fail-when or --done-when, given one with no parameters wait for its next trigger.
      if decl.params.isEmpty && role != .monitor {
        result.append(StepSignal(role: role, key: decl.key, name: decl.name))
        continue
      }
      guard let process = processParam(decl) else {
        problems.append(
          Problem(
            check: "not-a-process-signal",
            message: "\(keyword) --\(role.rawValue)=\(name): the flag gives \(decl.name) one "
              + "process, and \(decl.name) "
              + (decl.params.isEmpty
                ? "takes none, being armed already"
                : "asks for "
                  + decl.params.map { "\($0.name) (\($0.isProcess ? "a process" : "a value"))" }
                  .joined(separator: ", ")
                  + ": it fits a signal whose first parameter is of kind process, and any after "
                  + "it have defaults"),
            location: location))
        good = false
        continue
      }
      guard let watcher = await armedWatcher(decl) else {
        good = false
        continue
      }
      var signal = StepSignal(
        role: role, key: decl.key, name: decl.name, watcher: watcher, processParam: process)
      // The process by the name the plan knows it by: the caller's, through a body's own
      // name for it (docs/wrapp/blocks-and-scope.md § "Lexical scope").
      signal.params = armedParams(decl, process: asName.flatMap(planName))
      // docs/formats/plan.md § "The run order" - a SIGNAL's PARAMs run in each step
      // that arms it, first.
      for index in signal.params.indices {
        signal.params[index].run = recordRun(
          at: signal.params[index].at, result: signal.params[index].result ?? .null)
      }
      result.append(signal)
    }
    return good ? result : nil
  }

  /// The signals a code instruction's use run as a process names by `--monitor-process`,
  /// each by its name as written: armed with the program its execute step marked as the
  /// process starts, until that program ends
  /// (docs/extensions/executable-handlers.md § "Code instructions" - `--monitor-process` is
  /// wrappa's, as for a `RUN`).
  static func monitoredSignals(of node: BoundStatement) -> [String] {
    node.options.compactMap { option in
      guard option.declared, option.name == "monitor-process" else { return nil }
      switch option.value {
      case .literal(.string(let name))?: return name
      case .word(let word)?: return word.literal
      default: return nil
      }
    }
  }

  /// A signal's `PARAM`s as a step arming it gives them: its process, by the handle's
  /// name, or `null` for a `RUN`'s own; the rest their defaults
  /// (docs/formats/events.md § "The builder's events").
  func armedParams(_ decl: SignalDecl, process: String?) -> [PlannedStatement] {
    decl.params.compactMap { param in
      guard let at = param.at else { return nil }
      let result: JSONValue? =
        if param.isProcess {
          process.map(JSONValue.string) ?? .null
        } else if case .value(let value)? = param.value {
          value
        } else {
          nil
        }
      return .planned(
        keyword: "PARAM", written: param.written, at: at, via: decl.context.expansion.via,
        result: result)
    }
  }

  /// The parameter a step gives its process: the first, of kind `process`, with any after it
  /// defaulted; nil when the signal doesn't fit.
  func processParam(_ decl: SignalDecl) -> String? {
    guard let first = decl.params.first, first.isProcess,
      decl.params.dropFirst().allSatisfy({ !$0.isProcess && $0.value != nil })
    else { return nil }
    return first.name
  }

  /// docs/wrapp/states-and-signals.md § "Arming a signal" - arming a signal while it's
  /// armed is an error, naming both causes. A `START`'s `--monitor-process` and
  /// `--fail-when` keep it armed while its process is alive.
  mutating func checkArming(_ step: PlannedStatement, asName: String?) {
    var here: Set<String> = []
    for signal in step.signals where signal.watcher != nil {
      let cause =
        "\(step.keyword) --\(signal.role.rawValue)=\(signal.name)"
        + (asName.map { " … AS \($0)" } ?? "")
      if let armed = processes.armed[signal.key]
        ?? (here.contains(signal.key) ? ArmedBy(cause: "this step", process: nil) : nil)
      {
        problems.append(
          Problem(
            check: "armed-twice",
            message: "\(cause) arms \(signal.name), which \(armed.cause) has armed already"
              + (armed.process.map { ", while \($0) is alive" } ?? "")
              + ": two at once are two signals, each named", location: step.at))
        continue
      }
      here.insert(signal.key)
      if step.keyword == "START" && (signal.role == .monitor || signal.role == .fail) {
        processes.armed[signal.key] = ArmedBy(cause: cause, process: asName)
      }
    }
  }
}
