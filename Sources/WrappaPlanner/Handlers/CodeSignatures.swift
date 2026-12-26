import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A code instruction's registration, `REGISTER INSTRUCTION <name> <path>`, as the
/// pre-pass read it before binding: its program and the signature it gave, or why it has
/// none (docs/extensions/executable-handlers.md § "Its signature").
enum CodeRegistration: Sendable {
  /// Read, and its signature given.
  case signed(HandlerImplementation, CodeSignature)
  /// No signature: the program is missing, can't run on this Mac, or gave none. Its
  /// uses are unchecked, and a plan reaching one fails with why
  /// (docs/extensions/protocol/actions.md § "Signatures" - with no answer).
  case unsigned(HandlerImplementation?, Problem)
  /// Its `REGISTER` line failed, which was reported there; its uses aren't reported again
  /// (docs/extensions/extension-points.md § "REGISTER").
  case failed

  var implementation: HandlerImplementation? {
    switch self {
    case .signed(let implementation, _): implementation
    case .unsigned(let implementation, _): implementation
    case .failed: nil
    }
  }

  var signature: CodeSignature? {
    if case .signed(_, let signature) = self { signature } else { nil }
  }
}

/// A code instruction's signature as wrappa reads it: its slots, where it may be used,
/// and the kind of handle it returns (docs/extensions/protocol/actions.md
/// § "Signatures").
struct CodeSignature: Sendable {
  /// Its options and arguments, as binding reads a use's words into them; wrappa's own
  /// options (`--monitor-process` and the others a step run as a process takes) among them.
  var slots: [SlotDeclaration]
  var usedIn: Set<Use>
  var returns: Schema?
  /// The events its work may trigger, by name: each its data's schema, an object with a
  /// property for each field.
  var events: [String: JSONValue] = [:]

  /// The options wrappa handles on a use, never sent to the handler
  /// (docs/extensions/protocol/actions.md § "The actions" - a use's options).
  static let wrappasOptions: [SlotDeclaration] = [
    SlotDeclaration(
      role: .option, name: "monitor-process", schema: .list(of: .handle(.signal)),
      required: false, repeats: true),
    SlotDeclaration(
      role: .option, name: "ready-when", schema: .list(of: .handle(.signal)), required: false,
      repeats: true),
    SlotDeclaration(
      role: .option, name: "fail-when", schema: .list(of: .handle(.signal)), required: false,
      repeats: true),
    SlotDeclaration(
      role: .option, name: "done-when", schema: .list(of: .handle(.signal)), required: false,
      repeats: true),
    SlotDeclaration(
      role: .option, name: "timeout", schema: .text(.duration), required: false),
  ]

  /// Reads a `signature` answer; what it can't read is said, as the handler's mistake.
  init(json: JSONValue) throws(SignatureUnreadable) {
    guard let signature = json.objectValue else {
      throw SignatureUnreadable("its signature isn't an object")
    }
    var slots: [SlotDeclaration] = []
    let options = signature["options"] ?? ["type": "object", "properties": [:]]
    try Self.checkKeywords(signature)
    let required = Set((options["required"]?.arrayValue ?? []).compactMap(\.stringValue))
    let properties = options["properties"]?.objectValue ?? [:]
    for name in properties.keys.sorted() {
      let property = properties[name]!
      guard property.objectValue != nil else {
        throw SignatureUnreadable("its option \(name) has no schema")
      }
      let repeats = property["wrappa:repeat"] == true
      let schema = Schema(json: options).part(
        .object(property.objectValue!.filter { $0.key != "wrappa:repeat" }))
      slots.append(
        SlotDeclaration(
          role: .option, name: name, schema: schema,
          required: required.contains(name) && schema.type != "boolean", repeats: repeats,
          defaultValue: property["default"]))
    }
    for own in Self.wrappasOptions where properties[own.name] == nil {
      slots.append(own)
    }
    let arguments = signature["arguments"] ?? ["type": "array", "maxItems": 0]
    let fixed = arguments["prefixItems"]?.arrayValue ?? []
    let minimum = arguments["minItems"]?.intValue ?? 0
    for (index, item) in fixed.enumerated() {
      slots.append(
        SlotDeclaration(
          role: .argument, name: "argument \(index + 1)",
          schema: Schema(json: arguments).part(item),
          required: index < minimum))
    }
    if let items = arguments["items"], items != false,
      arguments["maxItems"]?.intValue != fixed.count
    {
      slots.append(
        SlotDeclaration(
          role: .argument, name: "arguments",
          schema: .list(of: Schema(json: arguments).part(items)),
          required: false, variadic: true))
    }
    self.slots = slots
    // docs/extensions/protocol/actions.md § "Signatures" - used-in says build, launch or
    // both; anything else is the handler's mistake, never read as somewhere it may be used.
    let written = signature["used-in"] ?? ["build"]
    let places = (written.arrayValue ?? []).compactMap {
      $0.stringValue.flatMap(Use.init(rawValue:))
    }
    guard !places.isEmpty, places.count == written.arrayValue?.count else {
      throw SignatureUnreadable(
        "its used-in is a list of build and launch, one or both, not \(written.jsonText)")
    }
    usedIn = Set(places)
    returns = signature["returns"].map(Schema.init(json:))
    events = try Self.events(signature["events"])
  }

  /// Its events, each named so that an `ON` can be written for it, by a word nothing else
  /// an `ON` hears has.
  private static func events(_ json: JSONValue?) throws(SignatureUnreadable) -> [String: JSONValue]
  {
    guard let json, json != .null else { return [:] }
    guard let events = json.objectValue else {
      throw SignatureUnreadable("its events aren't an object with a schema for each")
    }
    for (name, schema) in events.sorted(by: { $0.key < $1.key }) {
      let first = name.unicodeScalars.first
      let isWord = name.unicodeScalars.allSatisfy {
        ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "-"
      }
      guard let first, ("A"..."Z").contains(first), isWord else {
        throw SignatureUnreadable(
          "its event \(name) isn't named in upper-case letters, digits and -, as DOWNLOADED")
      }
      guard !WatcherWords.reserved.contains(name) else {
        throw SignatureUnreadable("its event \(name) has a name wrappa's own ON has")
      }
      guard schema["type"] == "object" else {
        throw SignatureUnreadable(
          "its event \(name)'s schema isn't an object's, with a property for each field")
      }
    }
    return events
  }

  /// Fails on the first keyword wrappa doesn't support in the signature's schemas. An
  /// argument list is checked item by item: `prefixItems` is how a signature lists its
  /// arguments, not a schema a value is checked against.
  private static func checkKeywords(_ signature: [String: JSONValue]) throws(SignatureUnreadable) {
    var checked: [(String, Schema)] = []
    // docs/extensions/protocol/actions.md § "Signatures" - `wrappa:repeat` marks an
    // option's own property, so it's taken there and nowhere else in the schema.
    if var schema = signature["options"]?.objectValue {
      if let properties = schema["properties"]?.objectValue {
        schema["properties"] = .object(
          properties.mapValues { property in
            property.objectValue.map { .object($0.filter { $0.key != "wrappa:repeat" }) }
              ?? property
          })
      }
      checked.append(("options", Schema(json: .object(schema))))
    } else if let schema = signature["options"] {
      checked.append(("options", Schema(json: schema)))
    }
    if let schema = signature["returns"] { checked.append(("returns", Schema(json: schema))) }
    if let arguments = signature["arguments"] {
      let whole = Schema(json: arguments)
      for item in arguments["prefixItems"]?.arrayValue ?? [] {
        checked.append(("arguments", whole.part(item)))
      }
      if let items = arguments["items"], items.objectValue != nil {
        checked.append(("arguments", whole.part(items)))
      }
    }
    for (_, schema) in (signature["events"]?.objectValue ?? [:]).sorted(by: { $0.key < $1.key }) {
      checked.append(("events", Schema(json: schema)))
    }
    for (keyword, schema) in checked {
      if let unsupported = schema.unsupportedKeyword {
        throw SignatureUnreadable("its \(keyword) use \(unsupported), which wrappa doesn't support")
      }
    }
  }
}

/// A signature wrappa can't read.
struct SignatureUnreadable: Error {
  var message: String
  init(_ message: String) { self.message = message }
}

/// Where a `REGISTER` line is: its file's real path and its place in it.
struct CodeKey: Hashable, Sendable {
  var path: String
  var line: Int
  var column: Int

  init(_ file: URL, _ location: SourceLocation) {
    path = file.path(percentEncoded: false)
    line = location.line
    column = location.column
  }
}

/// Every code instruction's registration the pre-pass read, by where its `REGISTER` is,
/// and the problems their `REGISTER` lines have.
struct CodeSignatures: Sendable {
  var registrations: [CodeKey: CodeRegistration] = [:]
  /// Each mount type's and watchable's registration, by where its `REGISTER` is.
  var handlers: [CodeKey: HandlerRegistration] = [:]
  var problems: [Problem] = []

  func handler(in file: URL, at location: SourceLocation) -> HandlerRegistration? {
    handlers[CodeKey(file, location)]
  }

  func registration(in file: URL, at location: SourceLocation) -> CodeRegistration? {
    registrations[CodeKey(file, location)]
  }
}

extension Program {
  /// Each `REGISTER INSTRUCTION <name> <path>` in the files, at any depth: a code
  /// instruction's, whose program says its signature.
  func codeRegisters() -> [(file: Int, node: Node)] {
    var found: [(Int, Node)] = []
    func walk(_ nodes: [Node], _ file: Int, _ depth: Int) {
      guard depth <= Binder.deepest else { return }
      for node in nodes {
        let words = node.keyword.split(separator: " ").map { $0.uppercased() }
        if words == ["REGISTER", "INSTRUCTION"], node.body == nil { found.append((file, node)) }
        walk(node.body ?? [], file, depth + 1)
        for branch in node.branches { walk(branch.body, file, depth + 1) }
      }
    }
    for (index, file) in files.enumerated() { walk(file.tree.nodes, index, 0) }
    return found
  }

  /// Reads the `.wap` file and its modules, then asks each code instruction's program for
  /// its signature, and binds them again with what they said, so the binder stays
  /// synchronous (docs/extensions/executable-handlers.md § "When it's asked" - a code
  /// instruction's signature is asked once, in advance).
  static func load(
    _ wapFile: URL, text: String, request: PlanningRequest
  ) async -> Program {
    var first = load(wapFile, text: text, access: request.access, cores: request.coreModules)
    let registers = first.codeRegisters()
    // docs/extensions/protocol/actions.md § "The actions" - a mount type's and a
    // watchable's signatures are asked once, before anything uses them.
    let signed = await first.readHandlerSignatures(request)
    guard !registers.isEmpty else {
      first.code = signed
      first.problems += signed.problems
      return first
    }
    var code = signed
    for (file, node) in registers {
      let key = CodeKey(first.files[file].url, node.location)
      if code.registrations[key] != nil { continue }
      let (registration, problem) = await Self.read(node, in: first.files[file], request)
      code.registrations[key] = registration
      if let problem { code.problems.append(problem) }
    }
    var program = load(
      wapFile, text: text, access: request.access, code: code, cores: request.coreModules)
    program.problems += code.problems
    return program
  }

  /// A code instruction's `REGISTER`: its program read as the build may read it, then
  /// asked its signature. A path it can't read fails the line; a program that gives no
  /// signature leaves its uses unchecked.
  private static func read(_ node: Node, in file: LoadedFile, _ request: PlanningRequest) async
    -> (CodeRegistration, Problem?)
  {
    let words = node.items.compactMap { if case .word(let word) = $0 { word } else { nil } }
    guard words.count == 2 else { return (.failed, nil) }
    // docs/extensions/executable-handlers.md § "Registering one" - the path is read as
    // `USE`'s is, written out, never worked out from a value, as the signature is known
    // without running the `.wap` file; and so is the name its uses are bound by.
    for (word, what) in [(words[0], "name"), (words[1], "handler's path")]
    where word.literal == nil {
      return (
        .failed,
        Problem(
          check: "not-written-out",
          message: "REGISTER INSTRUCTION's \(what) is written out, never worked out from a "
            + "value: its signature is asked before the .wap file runs",
          location: word.location)
      )
    }
    guard let name = words[0].literal, let path = words[1].literal else { return (.failed, nil) }
    let implementation: HandlerImplementation
    do {
      implementation = try HandlerImplementation.read(
        path: path, checksum: Self.checksum(of: node), folder: file.folder,
        access: request.access, arch: request.mac.arch, searchPath: request.searchPath,
        copies: request.handlerCopies, core: request.coreHandlers)
    } catch {
      let problem = Problem(
        check: error.check, message: error.message, location: words[1].location)
      // docs/extensions/protocol/actions.md § "Signatures" - a program that's missing, or
      // built for another kind of Mac, gives no answer: its uses are unchecked, not its
      // line failed. A path the build may not read, or a wrong checksum, fails the line.
      if ["file-missing", "handler-unusable"].contains(error.check) {
        return (.unsigned(nil, problem), nil)
      }
      return (.failed, problem)
    }
    guard let handlers = request.handlers else {
      return (
        .unsigned(
          implementation,
          Problem(
            check: "handler-failed",
            message: "nothing asks executable handlers here, so \(name.uppercased())'s "
              + "signature isn't known", location: node.location)), nil
      )
    }
    do {
      let answer = try await handlers.ask(
        implementation, provider: .instruction, action: "signature", phase: .lint,
        name: name.uppercased(), properties: [:])
      guard let json = answer["signature"] else {
        throw SignatureUnreadable("it answered with no signature")
      }
      return (.signed(implementation, try CodeSignature(json: json)), nil)
    } catch let failure as HandlerFailure {
      return (
        .unsigned(
          implementation,
          Problem(check: failure.check, message: failure.message, location: node.location)), nil
      )
    } catch let unreadable as SignatureUnreadable {
      return (
        .unsigned(
          implementation,
          Problem(
            check: "refused",
            message: "the handler \(implementation.shown)'s signature for \(name.uppercased()) "
              + "can't be read: \(unreadable.message)", location: node.location)), nil
      )
    } catch {
      return (
        .unsigned(
          implementation,
          Problem(
            check: "handler-failed",
            message: "the handler \(implementation.shown) couldn't be asked: \(error)",
            location: node.location)), nil
      )
    }
  }
}

extension Planning {
  /// A code instruction's `REGISTER` reached: registered in the stage, its program read
  /// and asked its signature already; one whose line failed is registered with no
  /// definition, so its uses aren't reported again
  /// (docs/extensions/extension-points.md § "REGISTER").
  mutating func planCodeRegister(_ node: BoundStatement) {
    let syntax = node.syntax
    if declaresInLoop("REGISTER INSTRUCTION", at: syntax.location) { return }
    guard let name = syntax.firstPlainWord?.literal else { return }
    let id = declID(syntax.location)
    let key = NameKey.instruction(name)
    if let existing = scope.names[key], existing.id != id {
      problems.append(
        Problem(
          check: "declared-twice",
          message: "the instruction \(name.uppercased()) is registered already here",
          location: syntax.location))
      return
    }
    scope.names[key] = NameEntry(id: id)
    let registration = program.code.registration(
      in: program.files[scope.file].url, at: syntax.location)
    guard let registration else { return }
    if case .failed = registration { return }
    flow.definitions[id] = Definition(
      name: name.uppercased(), node: node, file: scope.file, names: scope.names,
      params: scope.params, code: registration)
  }
}
