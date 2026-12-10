import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A `REGISTER UNPACKER` or `REGISTER PATH-SCHEME` reached while planning: how it matches,
/// and its handler, a block or a program (docs/extensions/extension-points.md
/// § "REGISTER UNPACKER", § "REGISTER PATH-SCHEME").
struct Registration {
  var point: PlannedHandling.Point
  /// Named as the plan names it: `zstd:2`, `Wrappfile:4`
  /// (docs/extensions/extension-points.md § "Which one is used").
  var by: String
  /// Its place in the order registrations were reached: a higher one is newer.
  var seq: Int
  var node: BoundNode
  /// The file it's written in, and its params, where its block's steps are read.
  var file: Int
  var params: [String: Evaluated]
  /// A path scheme's name, in lower case, and its patterns.
  var scheme: String?
  var short: NSRegularExpression?
  var match: NSRegularExpression?
  var to: String?
  var separator: String?
  /// An unpacker's matchers.
  var extensions: [String] = []
  var magic: [[UInt8]] = []
  /// Its program, for one registered with a path.
  var implementation: HandlerImplementation?

  var isBlock: Bool { node.syntax.body != nil }
  var isDeclarative: Bool { match != nil }

  /// What `${handler.…}` gives each extension point's block
  /// (docs/extensions/extension-points.md § "Extension points").
  static func fields(_ keyword: String) -> Set<String> {
    keyword == "REGISTER UNPACKER"
      ? ["source", "destination"] : ["action", "path", "url", "destination"]
  }

  /// The names a scheme can't have: wrappa's own, which can't be registered
  /// (docs/extensions/extension-points.md § "Its name and forms").
  static let reserved: Set<String> = ["stage", "store"]
  /// wrappa's own schemes that registrations stack on.
  static let stacking: Set<String> = ["http", "https"]

  /// The options a `REGISTER` line writes out, by name, in order.
  static func written(_ node: Node) -> [String: [String]] {
    var options: [String: [String]] = [:]
    for case .option(let option) in node.items {
      if case .word(let word)? = option.value, let text = word.literal {
        options[option.name, default: []].append(text)
      } else if option.value == nil {
        options[option.name, default: []].append("")
      }
    }
    return options
  }

  /// A pattern compiled, or nil when it isn't one.
  static func pattern(_ text: String) -> NSRegularExpression? {
    try? NSRegularExpression(pattern: text)
  }

  /// The highest capture `$1`…`$9` a `--to` reads.
  static func highestCapture(in to: String) -> Int {
    var highest = 0
    var previous: Character?
    for character in to {
      if previous == "$", let digit = character.wholeNumberValue { highest = max(highest, digit) }
      previous = character
    }
    return highest
  }

  /// Magic bytes written in hex, or nil when they aren't.
  static func bytes(hex: String) -> [UInt8]? {
    let digits = Array(hex.lowercased())
    guard !digits.isEmpty, digits.count.isMultiple(of: 2) else { return nil }
    var bytes: [UInt8] = []
    for index in stride(from: 0, to: digits.count, by: 2) {
      guard let byte = UInt8(String(digits[index...index + 1]), radix: 16) else { return nil }
      bytes.append(byte)
    }
    return bytes
  }

  /// What's wrong with a `REGISTER PATH-SCHEME` or `REGISTER UNPACKER` line as written,
  /// each a check id and a message; found whether or not anything uses it.
  static func problems(_ keyword: String, _ node: Node) -> [(check: String, message: String)] {
    let options = written(node)
    var found: [(String, String)] = []
    if keyword == "REGISTER UNPACKER" {
      // docs/extensions/extension-points.md § "REGISTER UNPACKER" - a block needs at least
      // one matcher.
      if node.body != nil && options["extension"] == nil && options["magic"] == nil {
        found.append(
          (
            "missing-option",
            "REGISTER UNPACKER's block matches no archive: give it --extension=<suffix> or "
              + "--magic=<hex>; only a program may be asked whether an archive is its own"
          ))
      }
      for magic in options["magic"] ?? [] where bytes(hex: magic) == nil {
        found.append(("wrong-kind", "--magic=\(magic) isn't bytes written in hex: 28b52ffd"))
      }
      return found
    }
    // docs/extensions/extension-points.md § "Its name and forms"
    if let name = node.firstPlainWord?.literal {
      if name.count < 2
        || !name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
      {
        found.append(
          (
            "bad-name",
            "a scheme's name is letters, digits and -, at least two characters, so a drive "
              + "letter (C:) is never read as one: not \(name)"
          ))
      } else if reserved.contains(name.lowercased()) {
        found.append(
          (
            "reserved-name",
            "\(name):// is wrappa's own, and can't be registered: stage:// and store:// are "
              + "wrappa's schemes"
          ))
      }
    }
    for option in ["short", "match"] {
      for text in options[option] ?? [] {
        if pattern(text) == nil {
          found.append(("bad-pattern", "--\(option)=\(text) isn't a regular expression"))
        }
      }
    }
    // docs/extensions/extension-points.md § "Resolving" - a `$` and digit naming no group
    // is an error when the `REGISTER` is checked.
    if let match = options["match"]?.first, let regex = pattern(match),
      let to = options["to"]?.first
    {
      let highest = highestCapture(in: to)
      if highest > regex.numberOfCaptureGroups {
        found.append(
          (
            "bad-capture",
            "--to=\(to) reads $\(highest), but --match=\(match) captures "
              + "\(regex.numberOfCaptureGroups) group\(regex.numberOfCaptureGroups == 1 ? "" : "s")"
          ))
      }
    }
    if let separator = options["separator"]?.first, separator.count != 1 {
      found.append(("wrong-kind", "--separator is one character, not \(separator)"))
    }
    return found
  }
}

// `REGISTER UNPACKER` and `REGISTER PATH-SCHEME`, checked and planned.
// - docs/extensions/extension-points.md § "REGISTER"
// - docs/extensions/extension-points.md § "Which one is used"
extension Planning {
  /// The scope check's part: what's wrong with the line, and a scheme's name declared, as
  /// it's global, so two in what a stage has are declared twice; `http` and `https`
  /// stack instead (docs/extensions/extension-points.md § "Its name and forms").
  mutating func checkRegistration(
    _ keyword: Keyword, _ node: BoundNode, file: Int, names: inout NameTable
  ) {
    let syntax = node.syntax
    let found = Registration.problems(keyword.name, syntax)
    for (check, message) in found {
      problems.append(Problem(check: check, message: message, location: syntax.location))
    }
    guard keyword.name == "REGISTER PATH-SCHEME", found.isEmpty,
      let name = syntax.firstPlainWord?.literal?.lowercased(),
      !Registration.stacking.contains(name)
    else { return }
    declare(
      "scheme." + name, file: file, at: syntax.location, names: &names,
      what: "the path scheme \(name)://")
  }

  /// A registration reached along the run order: recorded, newest last, where the stage
  /// has it; one whose line is wrong was reported by the scope check, and isn't used.
  mutating func planHandlerRegister(_ node: BoundNode, _ keyword: Keyword) async {
    let syntax = node.syntax
    if declaresInLoop(keyword.name, at: syntax.location) { return }
    guard Registration.problems(keyword.name, syntax).isEmpty else { return }
    let options = Registration.written(syntax)
    let point: PlannedHandling.Point =
      keyword.name == "REGISTER UNPACKER" ? .unpacker : .pathScheme
    flow.registrationCount += 1
    var registration = Registration(
      point: point, by: registrationName(file: scope.file, line: syntax.location.line),
      seq: flow.registrationCount, node: node, file: scope.file, params: scope.params)
    let id = declID(syntax.location)
    if point == .pathScheme {
      guard let name = syntax.firstPlainWord?.literal?.lowercased() else { return }
      registration.scheme = name
      if !Registration.stacking.contains(name) {
        if let existing = scope.names["scheme." + name], existing.id != id { return }
        scope.names["scheme." + name] = NameEntry(id: id)
      }
      registration.short = options["short"]?.first.flatMap(Registration.pattern)
      if let regex = options["match"]?.first.flatMap(Registration.pattern) {
        registration.match = regex
        registration.to = options["to"]?.first
        registration.separator = options["separator"]?.first
      }
    } else {
      registration.extensions = options["extension"] ?? []
      registration.magic = (options["magic"] ?? []).compactMap(Registration.bytes(hex:))
    }
    // A program, on one line: read as the build may read it, its line failed when it
    // can't be (docs/extensions/executable-handlers.md § "Registering one").
    if syntax.body == nil && registration.match == nil {
      let words = syntax.items.compactMap { if case .word(let word) = $0 { word } else { nil } }
      guard let pathWord = words.last, let path = pathWord.literal else {
        problems.append(
          Problem(
            check: "not-written-out",
            message: "\(keyword.name)'s handler's path is written out, never worked out from a "
              + "value", location: syntax.location))
        return
      }
      do {
        registration.implementation = try HandlerImplementation.read(
          path: path, checksum: options["checksum"]?.first, folder: folder,
          access: request.access, arch: request.mac.arch, searchPath: request.searchPath,
          copies: request.handlerCopies)
      } catch {
        problems.append(
          Problem(check: error.check, message: error.message, location: pathWord.location))
        return
      }
    }
    scope.names["handler.\(point.rawValue).\(registration.seq)"] = NameEntry(id: id)
    flow.registrations[registration.seq] = registration
  }

  /// A registration's name: a module's by the module's name and the line, the Wrappfile's
  /// own by its file as the plan's `at` names it (docs/extensions/extension-points.md
  /// § "Which one is used").
  func registrationName(file: Int, line: Int) -> String {
    guard file != 0, program.files.indices.contains(file) else { return "\(fileName):\(line)" }
    let base = URL(fileURLWithPath: program.files[file].name).lastPathComponent
    return "\(Program.fileModuleName(base) ?? base):\(line)"
  }

  /// The registrations of an extension point the step being planned can use, newest
  /// first: its stage's own above it, then up its `FROM` chain, then the top level's, the
  /// last written first (docs/extensions/extension-points.md § "Which one is used").
  func visibleRegistrations(_ point: PlannedHandling.Point) -> [Registration] {
    let prefix = "handler.\(point.rawValue)."
    let module = scope.file == 0 ? [] : [instances[scope.file]?.names ?? [:]]
    var seqs: Set<Int> = []
    for names in [scope.names] + module + expansion.useSites {
      for key in names.keys where key.hasPrefix(prefix) {
        if let seq = Int(key.dropFirst(prefix.count)) { seqs.insert(seq) }
      }
    }
    return seqs.sorted(by: >).compactMap { flow.registrations[$0] }
  }

  /// A block handler's steps, planned where it's used, as if written there, given its
  /// `${handler.…}`: kept apart from the stage's, with what planning them found wrong.
  mutating func plannedBlock(_ registration: Registration, values: [String: JSONValue]) async
    -> (steps: [PlannedStep], problems: [Problem])
  {
    let saved = (steps, signals, processes, scope.handler, scope.file, scope.params)
    let problemsBefore = problems.count
    steps = []
    scope.handler = values
    scope.file = registration.file
    scope.params = registration.params
    await planNodes(registration.node.body ?? [])
    let made = steps
    (steps, signals, processes, scope.handler, scope.file, scope.params) = saved
    let found = Array(problems[problemsBefore...])
    problems.removeSubrange(problemsBefore...)
    return (made, found)
  }
}
