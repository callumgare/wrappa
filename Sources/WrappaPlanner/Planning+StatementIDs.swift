import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// Every statement the build reads, numbered once, as the plan lists them
// (docs/formats/plan.md § "Statements").
extension Planning {
  // MARK: Statements

  /// Numbers every statement of every file the build reads, once: the built file's, a
  /// module's right after the first `USE` of it, a block's body before the block
  /// (docs/formats/plan.md § "Statements").
  mutating func numberStatements() {
    guard !recorder.numbered else { return }
    recorder.numbered = true
    var done: Set<Int> = []
    var registered: [(id: Int, file: Int, node: Node)] = []
    func number(_ file: Int) {
      done.insert(file)
      let loaded = program.files[file]
      let sharing = Signatures.sharingKeywords(loaded.instructions.keys)
      let displays = Formatter.displays(
        tree: loaded.tree, bound: loaded.bound.nodes,
        signatures: sharing.isEmpty ? Signatures() : Signatures(custom: sharing),
        instructions: loaded.instructions)
      let paths = Formatter.pathWords(in: loaded.bound.nodes)
      var bound: [SourceLocation: BoundStatement] = [:]
      func index(_ nodes: [BoundStatement]) {
        for node in nodes {
          bound[node.syntax.location] = node
          index(node.body ?? [])
          for branch in node.branches { index(branch) }
        }
      }
      index(loaded.bound.nodes)
      func visit(_ node: Node) -> Int {
        var bodies: [[Int]?]?
        if let body = node.body {
          var all: [[Int]?] = [body.map(visit)]
          for branch in node.branches {
            all.append(node.endLocation == branch.location ? nil : branch.body.map(visit))
          }
          if let end = node.endLocation, node.branches.last?.location != end { all.append(nil) }
          bodies = all
        }
        let id = recorder.statements.count + 1
        let texts = Formatter.chunkTexts(of: node, lines: loaded.tree.lines)
        let shown = displays[node.location] ?? []
        let content = texts.enumerated().map { index, chunk in
          let display = index < shown.count ? shown[index] : nil
          return PlanChunk(
            text: chunk.text, at: chunk.at, display: display?.text ?? chunk.text,
            spans: (display?.spans ?? []).map {
              PlanChunk.Span(start: $0.start, end: $0.end, kind: $0.kind.rawValue)
            })
        }
        let keyword = node.keyword.split(separator: " ").first.map { $0.uppercased() } ?? ""
        recorder.statements.append(
          PlanStatement(id: id, instruction: .keyword(keyword), content: content, bodies: bodies))
        recorder.statements[id - 1].detached = node.isDetachedRun
        recorder.ids[node.location] = id
        recorder.fileOf[id] = file
        recorder.pathSources[id] = pathSources(node, bound[node.location], paths[node.location])
        if let meaning = bound[node.location]?.meaning {
          recorder.statements[id - 1].instruction = instruction(of: node, meaning, file: file)
        }
        if node.keywordWords == ["REGISTER", "INSTRUCTION"] {
          registered.append((id, file, node))
        }
        // docs/formats/plan.md § "Statements" - a module's statements right after its
        // first USE's.
        if keyword == "USE", let module = loaded.imports[node.location], !done.contains(module) {
          number(module)
        }
        return id
      }
      recorder.files[loaded.name] = loaded.tree.nodes.map(visit)
    }
    if !program.files.isEmpty { number(0) }
    for file in program.files.indices where !done.contains(file) { number(file) }
    // A registered instruction's REGISTER, by where it is, once every statement has an id.
    for (index, statement) in recorder.statements.enumerated() {
      if case .registered(let keyword, let by) = statement.instruction, by < 0 {
        let location = recorder.registerLocations[-by - 1]
        recorder.statements[index].instruction = .registered(
          keyword: keyword, by: recorder.ids[location] ?? 0)
      }
    }
    recorder.registerLocations = []
    for (id, file, node) in registered {
      recorder.statements[id - 1].registers = registers(node, file: file)
    }
  }

  /// A statement's instruction: wrappa's own by its first keyword, or a registered one,
  /// its `REGISTER` found once every statement is numbered.
  mutating func instruction(of node: Node, _ meaning: BoundStatement.Meaning, file: Int)
    -> PlanStatement.Instruction
  {
    let keyword = node.keyword.split(separator: " ").first.map { $0.uppercased() } ?? ""
    let name: String
    switch meaning {
    case .custom(let used), .unchecked(let used): name = used
    case .keyword(let found):
      guard KeywordTable.keyword(startingWith: found.words) == nil else {
        return .keyword(keyword)
      }
      name = found.name
    case .unknown: return .keyword(keyword)
    }
    guard let location = program.files[file].instructions[name.uppercased()]?.location else {
      return .keyword(keyword)
    }
    recorder.registerLocations.append(location)
    return .registered(keyword: node.keyword.uppercased(), by: -recorder.registerLocations.count)
  }

  /// What a `REGISTER INSTRUCTION` registers: its keyword as the file that uses it names it,
  /// the body context it's used in, its signature, and a code instruction's handler
  /// (docs/formats/plan.md § "Statements").
  func registers(_ node: Node, file: Int) -> JSONValue? {
    let loaded = program.files[file]
    guard let word = node.firstPlainWord, let name = word.literal?.uppercased(),
      let instruction = loaded.instructions[name]
    else { return nil }
    let prefix = loaded.isModule ? loaded.prefix.uppercased() : ""
    // docs/formats/plan.md § "Statements" - registers: "any" where either body context
    // takes it.
    let context: String =
      switch instruction.mode {
      case .build?: "stage"
      case .launch?: "launch"
      case nil: "any"
      }
    var json: [String: JSONValue] = [
      "keyword": .string(prefix + name), "context": .string(context),
    ]
    let own = Set(CodeSignature.wrappasOptions.map(\.name))
    let slots = (instruction.slots ?? []).filter { !($0.role == .option && own.contains($0.name)) }
    func slotJSON(_ slot: SlotDeclaration) -> JSONValue {
      ["name": .string(slot.name), "schema": slot.schema.json]
    }
    json["signature"] = [
      "arguments": .array(slots.filter { $0.role == .argument }.map(slotJSON)),
      "options": .array(slots.filter { $0.role == .option }.map(slotJSON)),
      "block": false,
    ]
    // A code instruction's: its program's path as the REGISTER names it.
    if node.body == nil {
      let words = node.items.compactMap { item -> Word? in
        if case .word(let word) = item { word } else { nil }
      }
      if words.count > 1 { json["handler"] = .string(words[1].literal ?? words[1].text) }
    }
    return .object(json)
  }

  /// What a node's path spans hold, in the order they're written.
  func pathSources(_ node: Node, _ bound: BoundStatement?, _ words: [PathWord]?)
    -> [PathSource]
  {
    guard let bound, let words, !words.isEmpty else { return [] }
    var found: [PathSource] = []
    for word in words {
      let location = SourceLocation(
        file: node.location.file, line: word.row + 1, column: word.column + 1)
      if node.keyword.uppercased() == "USE", let use = node.firstPlainWord, use.location == location
      {
        let value: BoundValue = use.literal.map { .literal(.string($0)) } ?? .word(use)
        found.append(PathSource(location: location, value: value, meaning: nil, isUse: true))
      } else if let argument = bound.arguments.first(where: { $0.location == location }) {
        let schema =
          argument.slot.variadic ? (argument.slot.schema.items ?? .any) : argument.slot.schema
        found.append(PathSource(location: location, value: argument.value, meaning: schema.meaning))
      } else if let option = bound.options.first(where: { $0.location == location }) {
        let slot = bound.form?.slots.first { $0.role == .option && $0.name == option.name }
        let schema = slot.map { $0.repeats ? ($0.schema.items ?? .any) : $0.schema }
        found.append(PathSource(location: location, value: option.value, meaning: schema?.meaning))
      }
    }
    return found.sorted {
      ($0.location.line, $0.location.column) < ($1.location.line, $1.location.column)
    }
  }

  /// A statement a handler answered with, listed once for each use it came from and each
  /// text it has (docs/formats/plan.md § "Statements" - origin).
  mutating func originStatement(_ node: BoundStatement, written: String) -> Int? {
    guard let code = recorder.codeUses.last else { return nil }
    let (use, handler) = (code.use, code.handler)
    let key = AnswerKey(use: use, execute: false, text: written)
    if let found = reuseAnswered(key) { return found }
    let file = recorder.fileOf[use] ?? scope.file
    let shown = try? Formatter.displays(
      of: written + "\n", file: "", instructions: program.files[file].instructions)
    let chunk = shown?.min { ($0.key.line, $0.key.column) < ($1.key.line, $1.key.column) }?.value
      .first
    let id = recorder.statements.count + 1
    let keyword = node.syntax.keyword.split(separator: " ").first.map { $0.uppercased() } ?? ""
    var statement = PlanStatement(
      id: id, instruction: .keyword(keyword),
      content: [
        PlanChunk(
          text: written, at: nil, display: chunk?.text ?? written,
          spans: (chunk?.spans ?? []).map {
            PlanChunk.Span(start: $0.start, end: $0.end, kind: $0.kind.rawValue)
          })
      ])
    statement.origin = PlanStatement.Origin(use: use, handler: handler)
    statement.detached = node.syntax.isDetachedRun
    if case .custom(let name) = node.meaning,
      let location = program.files[file].instructions[name.uppercased()]?.location,
      let by = recorder.ids[location]
    {
      statement.instruction = .registered(keyword: node.syntax.keyword.uppercased(), by: by)
    }
    recorder.statements.append(statement)
    recorder.fileOf[id] = file
    noteAnswered(id, key)
    // docs/formats/plan.md § "Values" - a path span's value is the path in full, an
    // answered statement's as a file's: its paths read from the node it was planned as.
    recorder.pathSources[id] = pathSources(
      node.syntax, node, Formatter.pathWords(in: [node])[node.syntax.location])
    return id
  }

  /// An execute step's statement: the use's instruction, its display the handler's name
  /// for it and its label (docs/formats/plan.md § "Statements" - an execute step).
  mutating func executeStatement(name: String, label: String?) -> Int? {
    guard let code = recorder.codeUses.last else { return nil }
    let (use, handler) = (code.use, code.handler)
    let display = name.lowercased() + (label.map { ": " + $0 } ?? "")
    let key = AnswerKey(use: use, execute: true, text: display)
    if let found = reuseAnswered(key) { return found }
    let id = recorder.statements.count + 1
    var statement = PlanStatement(
      id: id, instruction: recorder.statements[use - 1].instruction,
      content: [PlanChunk(text: nil, at: nil, display: display, spans: [])])
    statement.origin = PlanStatement.Origin(use: use, handler: handler)
    statement.execute = true
    recorder.statements.append(statement)
    recorder.fileOf[id] = recorder.fileOf[use]
    noteAnswered(id, key)
    return id
  }

  /// An answered statement listed for an earlier run of the use, with the same text, that
  /// this run hasn't listed yet: two alike in one answer are two statements
  /// (docs/formats/plan.md § "Statements" - origin).
  private mutating func reuseAnswered(_ key: AnswerKey) -> Int? {
    guard let last = recorder.codeUses.indices.last,
      let found = recorder.answered[key]?.first(where: {
        !recorder.codeUses[last].listed.contains($0)
      })
    else { return nil }
    recorder.codeUses[last].listed.insert(found)
    return found
  }

  private mutating func noteAnswered(_ id: Int, _ key: AnswerKey) {
    recorder.answered[key, default: []].append(id)
    if let last = recorder.codeUses.indices.last { recorder.codeUses[last].listed.insert(id) }
  }

  // MARK: Runs
}
