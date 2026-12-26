import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A setting of a mount as written: bare, what's after its `=`, or an object's field.
enum MountSettingValue {
  case bare
  case written(BoundValue)
  case value(JSONValue)
}

/// A mount's settings as written, read before anything is worked out, so each setting's
/// value is worked out, or marked unknown, on its own
/// (docs/wrapp/instructions/run.md § "RUN" - it's a word, or an object;
/// docs/wrapp/instructions/mount.md § "MOUNT").
struct WrittenMount {
  var settings: [(name: String, value: MountSettingValue)]

  /// Its `type=`, when it's written out.
  var type: String? {
    guard let first = settings.first(where: { $0.name == "type" }) else { return nil }
    switch first.value {
    case .written(.word(let word)): return word.literal
    case .written(.literal(let value)): return value.stringValue
    case .written(.expression): return nil
    case .value(let value): return value.stringValue
    case .bare: return nil
    }
  }

  /// A word's settings, split at the commas of its text; nil for one whose setting's name
  /// isn't written out, or that has an empty setting.
  static func split(_ word: Word) -> WrittenMount? {
    var groups: [[Piece]] = [[]]
    for piece in word.pieces {
      guard case .text(let text) = piece else {
        groups[groups.count - 1].append(piece)
        continue
      }
      for (index, part) in text.split(separator: ",", omittingEmptySubsequences: false)
        .enumerated()
      {
        if index > 0 { groups.append([]) }
        if !part.isEmpty { groups[groups.count - 1].append(.text(String(part))) }
      }
    }
    var settings: [(String, MountSettingValue)] = []
    for group in groups {
      guard case .text(let first)? = group.first else { return nil }
      guard let equals = first.firstIndex(of: "=") else {
        guard group.count == 1 else { return nil }
        settings.append((first, .bare))
        continue
      }
      let name = String(first[..<equals])
      let rest = String(first[first.index(after: equals)...])
      let pieces = (rest.isEmpty ? [] : [Piece.text(rest)]) + group.dropFirst()
      settings.append(
        (
          name,
          .written(.word(Word(pieces: pieces, text: Self.source(pieces), location: word.location)))
        ))
    }
    return WrittenMount(settings: settings)
  }

  /// An object's settings, each field one, in name order; a list, each item given.
  static func fields(_ object: [String: JSONValue]) -> WrittenMount {
    WrittenMount(
      settings: object.keys.sorted().flatMap { name in
        (object[name]!.arrayValue ?? [object[name]!]).map { (name, .value($0)) }
      })
  }

  /// Text as written, `${…}` and all: what an unknown setting is sent as.
  static func source(_ pieces: [Piece]) -> String {
    pieces.map { piece in
      switch piece {
      case .text(let text): text
      case .value(let expression): "${\(expression.text)}"
      }
    }.joined()
  }
}

/// A mount's settings checked against its type's signature: each value read by its
/// schema, a path in full, a list where the schema is one; what's unknown sent as
/// `{"unknown": "<its source text>"}` (docs/extensions/extension-points.md
/// § "REGISTER MOUNT-TYPE", docs/extensions/protocol/actions.md § "Mount types").
struct CheckedMountSettings {
  var settings: [String: JSONValue] = [:]
  /// Each unknown's expression, by its source text, for its steps' input at launch.
  var unknowns: [String: JSONValue] = [:]
  /// Whether `rebuild-on-contents-change` was given, and as what.
  var rebuild: Bool?
}

extension Planning {
  /// A mount type found by its name as written where the mount is: bare for the file's
  /// own, through the module's namespace for a module's (`type=drives::drive`).
  func mountTypeRegistration(_ written: String) -> Registration? {
    let parts = written.components(separatedBy: "::")
    let key = NameKey.value(Array(parts.dropLast()), "mount-type", parts.last!)
    let module = scope.file == 0 ? nil : instances[scope.file]?.names[key]
    guard let entry = scope.names[key] ?? module else { return nil }
    return visibleRegistrations(.mountType).first { registration in
      registration.file == entry.id.file
        && registration.node.syntax.location.line == entry.id.line
        && registration.node.syntax.location.column == entry.id.column
    }
  }

  /// How a setting's word is worked out: when planned, known or (in lint's plan) unknown;
  /// in a launch, one known only when reached sent unknown, with its expression; by lint,
  /// what's written out known, the rest unknown.
  enum MountReading { case plan, launch, lint }

  /// One setting's value worked out: its value, or `{"unknown": …}` with its expression
  /// when the launch will know it; nil when it failed, which is reported.
  private mutating func settingValue(_ value: BoundValue, _ reading: MountReading) -> (
    JSONValue, JSONValue?
  )? {
    let source: String
    let location: SourceLocation
    switch value {
    case .literal(let known): return (known, nil)
    case .word(let word):
      if reading == .lint, let text = word.literal { return (.string(text), nil) }
      (source, location) = (word.text, word.location)
    case .expression(let expression):
      (source, location) = (expression.text, expression.location)
    }
    if reading == .lint { return (Self.lintValue(value), nil) }
    let unknown: JSONValue = ["unknown": .string(source)]
    switch evaluated(value) {
    case .value(let known): return (known, nil)
    case .unknown: return (unknown, nil)
    case .reached(let expression):
      guard reading == .launch else {
        _ = known(.reached(expression), schema: .any, slot: "a mount's setting", at: location)
        return nil
      }
      return (unknown, expression)
    }
  }

  /// A mount's settings read and checked; nil when one is wrong, which is reported.
  mutating func checkMountSettings(
    _ written: WrittenMount, type: String, signature: MountTypeSignature,
    folder: URL, at location: SourceLocation, reading: MountReading
  ) -> CheckedMountSettings? {
    var checked = CheckedMountSettings()
    guard let (given0, order) = readSettings(written, signature, reading, &checked, at: location)
    else {
      return nil
    }
    var given = given0
    func wrong(_ check: String, _ message: String) -> CheckedMountSettings? {
      problems.append(
        Problem(check: check, message: "mount type \(type): \(message)", location: location))
      return nil
    }
    if let rebuild = given.removeValue(forKey: "rebuild-on-contents-change") {
      guard let flag = rebuildFlag(rebuild, given: given, type: type, at: location) else {
        return nil
      }
      checked.rebuild = flag
    }
    for name in order where given[name] != nil {
      let values = given[name]!
      guard let schema = signature.settings[name] else {
        guard signature.additional else {
          return wrong(
            "unknown-option",
            "the mount type has no setting \(name): its settings are "
              + signature.settings.keys.sorted().joined(separator: ", "))
        }
        checked.settings[name] = values.count == 1 ? values[0] : .array(values)
        continue
      }
      let isList = schema.json["type"] == "array"
      guard isList || values.count == 1 else {
        return wrong("wrong-kind", "\(name) is given \(values.count) times, where it takes one")
      }
      let item = schema.items ?? schema
      var resolved: [JSONValue] = []
      for one in values {
        guard let path = resolvedSetting(one, schema: item, folder: folder) else {
          return wrong("wrong-kind", "\(name)=\(one.stringValue ?? one.jsonText) leaves the app")
        }
        resolved.append(path)
      }
      let made: JSONValue = isList ? .array(resolved) : resolved[0]
      if Self.firstUnknown(in: made) == nil, let problem = schema.problem(with: made) {
        return wrong("wrong-kind", "\(name): \(problem)")
      }
      checked.settings[name] = made
    }
    for name in signature.required.sorted() where checked.settings[name] == nil {
      return wrong("missing-option", "the mount type needs its setting \(name)")
    }
    return checked
  }

  /// A mount's settings as written, read into values by name, in the order first given;
  /// nil when one can't be read, which is reported.
  private mutating func readSettings(
    _ written: WrittenMount, _ signature: MountTypeSignature, _ reading: MountReading,
    _ checked: inout CheckedMountSettings, at location: SourceLocation
  ) -> ([String: [JSONValue]], [String])? {
    var given: [String: [JSONValue]] = [:]
    var order: [String] = []
    for (name, written) in written.settings where name != "type" {
      let schema = signature.settings[name].map { $0.items ?? $0 } ?? .any
      var read: JSONValue
      switch written {
      case .bare: read = true
      case .value(let known): read = known
      case .written(let value):
        guard let (known, expression) = settingValue(value, reading) else { return nil }
        if signature.settings[name]?.items != nil, let source = known["unknown"]?.stringValue,
          let expression
        {
          if let items = expression["list"]?.arrayValue {
            if given[name] == nil { order.append(name) }
            given[name, default: []] += Self.items(items, of: source, &checked)
            continue
          }
          if readsAList(expression) {
            problems.append(
              Problem(
                check: "wrong-kind",
                message: "\(name): \(source) is a list only a launch knows, so how many it holds "
                  + "isn't known: give each item by itself", location: location))
            return nil
          }
        }
        read = known
        if let expression, let source = known["unknown"]?.stringValue {
          checked.unknowns[source] = expression
        }
        if let text = read.stringValue { read = Kinds.read(text, as: schema) }
        // A list given to a setting that takes one is its items, as if each were given.
        if signature.settings[name]?.items != nil, let items = read.arrayValue {
          if given[name] == nil { order.append(name) }
          given[name, default: []] += items
          continue
        }
      }
      if given[name] == nil { order.append(name) }
      given[name, default: []].append(read)
    }
    return (given, order)
  }

  /// The items of a list some of which only a launch knows: each known, or unknown, by
  /// itself, as if each were given.
  private static func items(
    _ items: [JSONValue], of source: String, _ checked: inout CheckedMountSettings
  ) -> [JSONValue] {
    items.enumerated().map { index, item in
      if let known = item["value"] { return known }
      let text = "\(source)[\(index)]"
      checked.unknowns[text] = item
      return ["unknown": .string(text)]
    }
  }

  /// Whether an expression reads a state that's a list, whole.
  private func readsAList(_ expression: JSONValue) -> Bool {
    guard let read = expression["read"]?.stringValue, read.hasPrefix("state."),
      let id = scope.declaration([], "state", String(read.dropFirst("state.".count)))
    else { return false }
    return scope.states[id]?.schema?.json["type"] == "array"
  }

  /// `rebuild-on-contents-change`, wrappa's: given once, true or false, on a mount with a
  /// setting that's a `store://` path; nil when it isn't, which is reported.
  private mutating func rebuildFlag(
    _ rebuild: [JSONValue], given: [String: [JSONValue]], type: String,
    at location: SourceLocation
  ) -> Bool? {
    guard rebuild.count == 1, let flag = rebuild[0].boolValue else {
      problems.append(
        Problem(
          check: "wrong-kind",
          message: "mount type \(type): rebuild-on-contents-change is given once, true or false",
          location: location))
      return nil
    }
    let stores = given.values.joined().contains { value in
      value.stringValue?.hasPrefix("store://") == true || value["unknown"] != nil
    }
    guard stores else {
      problems.append(
        Problem(
          check: "rebuild-without-store",
          message: "mount type \(type): rebuild-on-contents-change says whether a store's contents "
            + "are in the step's key, and no setting of this mount is a store:// path",
          location: location))
      return nil
    }
    return flag
  }

  /// A setting's value of a path's kind, in full: one of the Mac's absolute, one in the
  /// app from `Contents/`; anything else as given. Nil for a path in the app that leaves
  /// it.
  private func resolvedSetting(_ value: JSONValue, schema: Schema, folder: URL) -> JSONValue? {
    guard let text = value.stringValue else { return value }
    switch schema.meaning {
    case .hostRelativePath where !text.contains("://"):
      return .string(HostPath.full(text, folder: folder))
    case .appRelativePath:
      return (try? AppPath.normalize(text)).map(JSONValue.string)
    default:
      return value
    }
  }
}
