import Foundation
import WrappaExtensionKit
import WrappaSyntax

/// A plan: what building a target will run, and what it records, worked out before
/// anything runs (docs/building/planning.md).
public struct Plan: Sendable {
  /// The stage built, or `nil` for the default build.
  public var target: String?
  /// What the app is.
  public var app: PlannedApp
  /// The inputs the target read, each with the value it was read as: given, or its
  /// default; of its kind; a `host-relative-path` in full.
  /// See docs/building/planning.md § "Its schema".
  public var inputs: [String: JSONValue]
  /// The stages, in the run order.
  public var stages: [PlannedStage]
  /// What the app runs when it's opened, or `nil` for one with `APP --executable`.
  public var launch: PlannedLaunch?
  /// Warnings: worth knowing, not errors.
  public var warnings: [Problem]
  /// The revision of wrappa that planned it.
  public var wrappa: String
  /// What the build may reach because its inputs name it, besides what the caller
  /// allowed (docs/wrappfile/input.md § "What it allows").
  package var inputAccess = Access()

  /// Every step, in the run order.
  public var steps: [PlannedStep] { stages.flatMap(\.steps) }
}

/// What the plan records of the app (docs/wrappfile/instructions.md § "APP").
public struct PlannedApp: Sendable, Hashable {
  /// Its bundle id; `nil` when nothing gives one, which fails a build.
  public var id: String?
  public var name: String?
  /// Its icon, a path in the app, or `nil` for wrappa's generic icon.
  public var icon: String?
  /// The launcher's revision, for an app whose executable is wrappa's launcher.
  public var launcherRevision: String
  /// The entitlements its `APP`s add up to, sorted.
  public var entitlements: [String]
}

/// A stage as planned.
public struct PlannedStage: Sendable {
  /// Its name as its `STAGE` declares it, a module's through the module's name as the
  /// built Wrappfile calls it (`engine::base`); `nil` for the default build's top level.
  public var name: String?
  /// What it's built `FROM`: another stage, or a folder of the Mac's; `nil` for an empty
  /// tree.
  public var from: From?
  public var steps: [PlannedStep]

  /// What a stage starts from (docs/wrappfile/instructions.md § "STAGE").
  public enum From: Sendable, Hashable {
    /// Another stage, by its name as `name` gives one.
    case stage(String)
    /// A folder of the Mac's, its path in full, cloned as the stage's tree.
    case path(String)

    var json: JSONValue {
      switch self {
      case .stage(let name): ["stage": .string(name)]
      case .path(let path): ["path": .string(path)]
      }
    }
  }
}

/// A step as it will run, every value known (docs/building/planning.md § "Its schema").
public struct PlannedStep: Sendable, Hashable {
  /// Its keyword, in upper case.
  public var keyword: String
  /// Its options as written, each value read by its kind.
  public var options: [Option]
  /// Its arguments, as planned: paths in full.
  public var arguments: [JSONValue]
  /// Where it was written.
  public var at: SourceLocation

  public struct Option: Sendable, Hashable {
    public var name: String
    public var value: JSONValue?
  }

  /// The use its instruction is given, for running it.
  package var use: InstructionUse {
    InstructionUse(
      options: options.map { .init(name: $0.name, value: $0.value) }, arguments: arguments)
  }
}

/// What a `LAUNCH` records: one program and its arguments, in M1
/// (docs/wrappfile/instructions.md § "LAUNCH").
public struct PlannedLaunch: Sendable, Hashable {
  /// A path in the app, from `Contents/`, or an absolute path of the Mac's.
  public var program: String
  /// Its arguments, each tagged as a launch's values are: `{"value": <text>}`, or
  /// `{"expression": …}` for one worked out when the app is opened
  /// (docs/building/planning.md § "Its schema").
  public var arguments: [JSONValue]
  public var at: SourceLocation
}

/// Something wrong with a Wrappfile, or with what it was given: the check that found
/// it (docs/cli.md § "Check ids"), a message, and where.
public struct Problem: Error, Sendable, Hashable, CustomStringConvertible {
  public var check: String
  public var message: String
  public var location: SourceLocation?

  public init(check: String, message: String, location: SourceLocation?) {
    self.check = check
    self.message = message
    self.location = location
  }

  public var description: String {
    guard let location else { return message }
    return "\(location.file):\(location.line):\(location.column): \(message)"
  }
}

extension SourceLocation {
  /// `at` in the plan's JSON.
  var json: JSONValue {
    ["file": .string(file), "line": .number(Double(line)), "column": .number(Double(column))]
  }
}

extension Plan {
  /// The plan's JSON form, `wrappa-plan/1` (docs/building/planning.md § "Its schema").
  public var json: JSONValue {
    var stagesJSON: [JSONValue] = []
    var number = 0
    var unknown: [JSONValue] = []
    for stage in stages {
      var stepsJSON: [JSONValue] = []
      for (position, step) in stage.steps.enumerated() {
        number += 1
        stepsJSON.append(step.json)
        // Nothing is counted yet, so every step's writes are unknown (M3 estimates).
        unknown.append([
          "number": .number(Double(number)),
          "stage": stage.name.map(JSONValue.string) ?? .null,
          "position": .number(Double(position + 1)), "of": .number(Double(stage.steps.count)),
          "keyword": .string(step.keyword), "at": step.at.json,
        ])
      }
      stagesJSON.append([
        "name": stage.name.map(JSONValue.string) ?? .null, "from": stage.from?.json ?? .null,
        "steps": .array(stepsJSON),
      ])
    }
    return [
      "format": "wrappa-plan/1",
      "wrappa": .string(wrappa),
      "target": target.map(JSONValue.string) ?? .null,
      "app": app.json,
      "inputs": .object(inputs),
      "stores": [],
      "signals": [],
      "stages": .array(stagesJSON),
      "build-end": ["steps": []],
      "space": ["volumes": [], "unknown": .array(unknown)],
      "launch": launch?.json ?? .null,
      "warnings": .array(warnings.map(\.json)),
    ]
  }

  /// What the app keeps as `Contents/Resources/wrappa/launch.json`: the parts of the plan
  /// the launcher reads (docs/building/planning.md § "Its schema").
  public var launchJSON: JSONValue {
    [
      "format": "wrappa-plan/1",
      "launch": launch?.json ?? .null,
      "stores": [],
      "app": app.json,
    ]
  }

  /// The plan as JSON text, pretty-printed with sorted keys.
  public func jsonData() throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(json)
  }

  /// The plan as text, a step a line, each with where it was written
  /// (docs/building/planning.md).
  public var text: String {
    var lines: [String] = []
    for stage in stages {
      let indent = stage.name == nil ? "" : "  "
      if let name = stage.name {
        switch stage.from {
        case .stage(let parent)?: lines.append("STAGE \(name) FROM \(parent)")
        case .path(let path)?:
          lines.append("STAGE \(name) FROM \(PlannedStep.wordText(.string(path)))")
        case nil: lines.append("STAGE \(name)")
        }
      }
      for step in stage.steps {
        lines.append(indent + step.text + "    # \(step.at.file):\(step.at.line)")
      }
    }
    if let launch {
      let arguments = launch.arguments.map { tagged in
        tagged["value"].map(PlannedStep.wordText) ?? "${\(tagged["expression"]?.jsonText ?? "")}"
      }.joined(separator: " ")
      lines.append(
        "LAUNCH \(launch.program)\(arguments.isEmpty ? "" : " " + arguments)    # \(launch.at.file):\(launch.at.line)"
      )
    }
    lines.append("needs at least what \(steps.count) step\(steps.count == 1 ? "" : "s") write")
    return lines.joined(separator: "\n") + "\n"
  }
}

extension PlannedApp {
  var json: JSONValue {
    [
      "id": id.map(JSONValue.string) ?? .null,
      "name": name.map(JSONValue.string) ?? .null,
      "icon": icon.map(JSONValue.string) ?? .null,
      "executable": ["launcher": .string(launcherRevision)],
      "entitlements": .array(entitlements.map(JSONValue.string)),
    ]
  }
}

extension PlannedStep {
  var json: JSONValue {
    [
      "keyword": .string(keyword),
      "options": .array(
        options.map { option in
          var json: [String: JSONValue] = ["name": .string(option.name)]
          if let value = option.value { json["value"] = value }
          return .object(json)
        }),
      "arguments": .array(arguments),
      "as": .null,
      "body": .null,
      "at": at.json,
    ]
  }

  /// The step as a line of text.
  public var text: String {
    var words = [keyword]
    for option in options {
      words.append("--\(option.name)" + (option.value.map { "=" + Self.wordText($0) } ?? ""))
    }
    for argument in arguments {
      if let command = WrappaExtensionKit.RawCommand(json: argument) {
        words.append((try? command.shellText()) ?? argument.jsonText)
      } else {
        words.append(Self.wordText(argument))
      }
    }
    return words.joined(separator: " ")
  }

  /// A value written as a word: text as it is, quoted if it has a space; anything else
  /// as JSON.
  static func wordText(_ value: JSONValue) -> String {
    guard let text = value.stringValue else { return value.jsonText }
    if text.isEmpty || text.contains(where: { $0 == " " || $0 == "\t" || $0 == "\"" }) {
      return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
    return text
  }
}

extension PlannedLaunch {
  /// In a launch, every value is tagged: `{"value": …}` for one known when planned.
  var json: JSONValue {
    [
      "program": [
        "path": .string(program),
        "arguments": .array(arguments),
      ]
    ]
  }
}

extension Problem {
  var json: JSONValue {
    ["check": .string(check), "message": .string(message), "at": location?.json ?? .null]
  }
}
