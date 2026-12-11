import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A mount type's signature: its settings, each a schema, where it may be used, and
/// whether it replaces its target (docs/extensions/extension-protocol.md § "Mount types").
struct MountTypeSignature: Sendable {
  /// Each setting's schema, by name.
  var settings: [String: Schema]
  var required: Set<String>
  /// Whether a setting it doesn't list may be given.
  var additional: Bool
  var usedIn: Set<Use>
  var replacesTarget: Bool

  /// The settings wrappa reads itself, which a type can't declare
  /// (docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE").
  static let reserved = ["type", "rebuild-on-contents-change"]

  init(json: JSONValue) throws(SignatureUnreadable) {
    guard json.objectValue != nil else {
      throw SignatureUnreadable("its signature isn't an object")
    }
    let schema = json["settings"] ?? ["type": "object", "properties": [:]]
    if let unsupported = Schema(json: schema).unsupportedKeyword {
      throw SignatureUnreadable("its settings use \(unsupported), which wrappa doesn't support")
    }
    var settings: [String: Schema] = [:]
    for (name, property) in schema["properties"]?.objectValue ?? [:] {
      guard property.objectValue != nil else {
        throw SignatureUnreadable("its setting \(name) has no schema")
      }
      settings[name] = Schema(json: schema).part(property)
    }
    self.settings = settings
    required = Set((schema["required"]?.arrayValue ?? []).compactMap(\.stringValue))
    additional = schema["additionalProperties"] != false
    usedIn = try Self.places(json["used-in"])
    replacesTarget = json["replaces-target"] == true
  }

  /// `used-in`: build, launch or both; anything else is the handler's mistake
  /// (docs/extensions/extension-protocol.md § "Signatures").
  static func places(_ written: JSONValue?) throws(SignatureUnreadable) -> Set<Use> {
    let written = written ?? ["build"]
    let places = (written.arrayValue ?? []).compactMap {
      $0.stringValue.flatMap(Use.init(rawValue:))
    }
    guard !places.isEmpty, places.count == written.arrayValue?.count else {
      throw SignatureUnreadable(
        "its used-in is a list of build and launch, one or both, not \(written.jsonText)")
    }
    return Set(places)
  }
}

/// A watchable's signature: its watcher's arguments, its data's fields, and what its
/// watching needs (docs/extensions/extension-protocol.md § "Watching").
struct WatchableSignature: Sendable {
  /// Each argument's schema, in order, those from `minimum` on optional; `rest`, the
  /// schema of any after them.
  var arguments: [Schema]
  var minimum: Int
  var rest: Schema?
  /// Its data's fields, as the signature gives them (`{"type": "object", "properties":
  /// …}`), and each field's schema.
  var fieldsJSON: JSONValue
  var fields: [(String, Schema)]
  var needs: JSONValue

  init(json: JSONValue) throws(SignatureUnreadable) {
    guard json.objectValue != nil else {
      throw SignatureUnreadable("its signature isn't an object")
    }
    let arguments = json["arguments"] ?? ["type": "array", "maxItems": 0]
    let fixed = arguments["prefixItems"]?.arrayValue ?? []
    var schemas: [JSONValue] = fixed
    if let items = arguments["items"], items.objectValue != nil { schemas.append(items) }
    let fields = json["fields"] ?? ["type": "object", "properties": [:]]
    for schema in schemas + [fields] {
      if let unsupported = Schema(json: schema).unsupportedKeyword {
        throw SignatureUnreadable("it uses \(unsupported), which wrappa doesn't support")
      }
    }
    self.arguments = fixed.map(Schema(json: arguments).part)
    minimum = arguments["minItems"]?.intValue ?? 0
    if let items = arguments["items"], items.objectValue != nil,
      arguments["maxItems"]?.intValue != fixed.count
    {
      rest = Schema(json: arguments).part(items)
    }
    fieldsJSON = fields
    self.fields = (fields["properties"]?.objectValue ?? [:]).keys.sorted().map {
      ($0, Schema(json: fields).part(fields["properties"]![$0]!))
    }
    needs = json["needs"] ?? [:]
    guard needs.objectValue != nil else {
      throw SignatureUnreadable("its needs isn't an object")
    }
  }

  /// How many arguments it takes at most; nil for no limit.
  var maximum: Int? { rest == nil ? arguments.count : nil }
}

/// A `REGISTER MOUNT-TYPE`, `REGISTER WATCHABLE` or `REGISTER TOOL` as the pre-pass read
/// it: its program, and its signature, or why it has none.
enum HandlerRegistration: Sendable {
  case mountType(HandlerImplementation, MountTypeSignature)
  case watchable(HandlerImplementation, WatchableSignature)
  /// A tool's: its options and arguments as a code instruction's are, and `returns`
  /// (docs/extensions/extension-protocol.md § "Tools").
  case tool(HandlerImplementation, CodeSignature)
  /// No signature: the program is missing, or gave none, or one wrappa can't read. A
  /// plan reaching a use of it fails there, with why.
  case unsigned(HandlerImplementation?, Problem)
  /// Its line failed, which was reported there.
  case failed

  var implementation: HandlerImplementation? {
    switch self {
    case .mountType(let implementation, _), .watchable(let implementation, _),
      .tool(let implementation, _):
      implementation
    case .unsigned(let implementation, _): implementation
    case .failed: nil
    }
  }
}

extension Program {
  /// Each `REGISTER MOUNT-TYPE`, `REGISTER WATCHABLE` and `REGISTER TOOL` in the files, at
  /// any depth, whose programs say their signatures.
  func signedRegisters() -> [(file: Int, node: Node, point: String)] {
    var found: [(Int, Node, String)] = []
    func walk(_ nodes: [Node], _ file: Int, _ depth: Int) {
      guard depth <= Binder.deepest else { return }
      for node in nodes {
        let words = node.keyword.split(separator: " ").map { $0.uppercased() }
        if words.count == 2, words[0] == "REGISTER",
          ["MOUNT-TYPE", "WATCHABLE", "TOOL"].contains(words[1])
        {
          found.append((file, node, words[1]))
        }
        walk(node.body ?? [], file, depth + 1)
        for branch in node.branches { walk(branch.body, file, depth + 1) }
      }
    }
    for (index, file) in files.enumerated() { walk(file.tree.nodes, index, 0) }
    return found
  }

  /// Asks each mount type's and watchable's program for its signature, once for each
  /// `REGISTER` (docs/extensions/extension-protocol.md § "The actions" - a mount type's
  /// and a watchable's signature are asked once, as an instruction's is).
  func readHandlerSignatures(_ request: PlanningRequest) async -> CodeSignatures {
    var code = self.code
    for (file, node, point) in signedRegisters() {
      let key = CodeKey(files[file].url, node.location)
      if code.handlers[key] != nil { continue }
      let (registration, problem) = await Self.readSigned(
        node, point: point, in: files[file], request)
      code.handlers[key] = registration
      if let problem { code.problems.append(problem) }
    }
    return code
  }

  /// One `REGISTER MOUNT-TYPE <name> <path>` or `REGISTER WATCHABLE <keyword> <path>`.
  private static func readSigned(
    _ node: Node, point: String, in file: LoadedFile, _ request: PlanningRequest
  ) async -> (HandlerRegistration, Problem?) {
    let words = node.items.compactMap { if case .word(let word) = $0 { word } else { nil } }
    guard words.count == 2 else { return (.failed, nil) }
    for (word, what) in [(words[0], "name"), (words[1], "handler's path")]
    where word.literal == nil {
      return (
        .failed,
        Problem(
          check: "not-written-out",
          message: "REGISTER \(point)'s \(what) is written out, never worked out from a value: "
            + "its signature is asked before the Wrappfile runs", location: word.location)
      )
    }
    guard let written = words[0].literal, let path = words[1].literal else {
      return (.failed, nil)
    }
    let implementation: HandlerImplementation
    do {
      implementation = try HandlerImplementation.read(
        path: path, checksum: Self.checksum(of: node), folder: file.folder,
        access: request.access, arch: request.mac.arch, searchPath: request.searchPath,
        copies: request.handlerCopies, core: request.coreHandlers)
    } catch {
      let problem = Problem(
        check: error.check, message: error.message, location: words[1].location)
      if ["file-missing", "handler-unusable"].contains(error.check) {
        return (.unsigned(nil, problem), nil)
      }
      return (.failed, problem)
    }
    return await askSignature(
      implementation, point: point, written: written, at: node.location, request)
  }

  /// The signature asked of a program that was read.
  private static func askSignature(
    _ implementation: HandlerImplementation, point: String, written: String,
    at location: SourceLocation, _ request: PlanningRequest
  ) async -> (HandlerRegistration, Problem?) {
    let isMount = point == "MOUNT-TYPE"
    let isTool = point == "TOOL"
    let name = isMount || isTool ? written : written.uppercased()
    let what =
      isMount ? "the mount type \(name)" : isTool ? "the tool \(name)" : "the watchable \(name)"
    guard let handlers = request.handlers else {
      return (
        .unsigned(
          implementation,
          Problem(
            check: "handler-failed",
            message: "nothing asks executable handlers here, so \(what)'s signature isn't "
              + "known", location: location)), nil
      )
    }
    do {
      let answer = try await handlers.ask(
        implementation, provider: isMount ? .mountType : isTool ? .tool : .watchable,
        action: "signature", phase: .lint, name: name, properties: [:])
      guard let json = answer["signature"] else {
        throw SignatureUnreadable("it answered with no signature")
      }
      if isTool {
        return toolRegistration(implementation, json, what: what, at: location)
      }
      if isMount {
        let signature = try MountTypeSignature(json: json)
        // docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE" - a signature
        // declaring type or rebuild-on-contents-change as a setting fails the REGISTER line.
        let reserved = MountTypeSignature.reserved.filter { signature.settings[$0] != nil }
        if !reserved.isEmpty {
          return (
            .failed,
            Problem(
              check: "reserved-option",
              message: "\(what)'s signature declares "
                + reserved.joined(separator: " and ")
                + ", which is wrappa's own: a type's settings can't be type= or "
                + "rebuild-on-contents-change", location: location)
          )
        }
        return (.mountType(implementation, signature), nil)
      }
      return (.watchable(implementation, try WatchableSignature(json: json)), nil)
    } catch let failure as HandlerFailure {
      return (
        .unsigned(
          implementation,
          Problem(check: failure.check, message: failure.message, location: location)), nil
      )
    } catch let unreadable as SignatureUnreadable {
      return (
        .unsigned(
          implementation,
          Problem(
            check: "refused",
            message: "the handler \(implementation.shown)'s signature for \(what) can't be "
              + "read: \(unreadable.message)", location: location)), nil
      )
    } catch {
      return (
        .unsigned(
          implementation,
          Problem(
            check: "handler-failed",
            message: "the handler \(implementation.shown) couldn't be asked: \(error)",
            location: location)), nil
      )
    }
  }
}
