import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner

/// A module, as `USE` names one: a core module by its name, or any other by its file
/// (docs/swift-api.md § "Modules' tools").
public enum ModuleReference: Sendable, Hashable {
  /// A module's file, and the paths it and its handlers may be read from, as a build's
  /// `access` gives them.
  case path(URL, access: BuildRequest.Access = .init())
  /// A core module, by its name (`wine`).
  case core(String)
}

/// A module's tool: its name and signature (docs/swift-api.md § "Modules' tools").
public struct ModuleTool: Sendable, Hashable {
  public var name: String
  /// Its options: an object schema, a property for each.
  public var options: JSONValue
  /// Its arguments: a list schema, `prefixItems` for each in order.
  public var arguments: JSONValue
  /// The schema of the value it returns; nil for any.
  public var returns: JSONValue?

  /// Its signature as `wrappa module <module> <tool> --help` prints it.
  public var help: String {
    var lines = ["usage: \(name)" + usage]
    let properties = options["properties"]?.objectValue ?? [:]
    let required = Set((options["required"]?.arrayValue ?? []).compactMap(\.stringValue))
    if !properties.isEmpty {
      lines.append("")
      lines.append("options:")
      for name in properties.keys.sorted() {
        let schema = Schema(json: properties[name]!)
        var line = "  --\(name)"
        if schema.type != "boolean" { line += "=<\(Schema.kindName(of: schema))>" }
        if required.contains(name) && schema.type != "boolean" { line += " (required)" }
        if let value = properties[name]!["default"] { line += " (default: \(value.jsonText))" }
        lines.append(line)
      }
    }
    if let returns {
      lines.append("")
      lines.append("returns: \(Schema.kindName(of: Schema(json: returns)))")
    }
    return lines.joined(separator: "\n")
  }

  private var usage: String {
    let fixed = arguments["prefixItems"]?.arrayValue ?? []
    let minimum = arguments["minItems"]?.intValue ?? 0
    var parts = (options["properties"]?.objectValue ?? [:]).isEmpty ? [] : [" [options]"]
    for (index, item) in fixed.enumerated() {
      let kind = Schema.kindName(of: Schema(json: item))
      parts.append(index < minimum ? " <\(kind)>" : " [<\(kind)>]")
    }
    if let items = arguments["items"], items.objectValue != nil,
      arguments["maxItems"]?.intValue != fixed.count
    {
      parts.append(" [<\(Schema.kindName(of: Schema(json: items)))>…]")
    }
    return parts.joined()
  }
}

extension Wrappa {
  /// Modules' tools: listed, and run (docs/swift-api.md § "Modules' tools").
  public var modules: Modules { Modules(wrappa: self) }
}

/// Modules' tools, run outside any build, unsandboxed
/// (docs/extensions/extension-points.md § "REGISTER TOOL").
public struct Modules: Sendable {
  let wrappa: Wrappa

  /// A module's tools, in the order its file registers them: their names and signatures,
  /// needing none of its params.
  public func tools(of module: ModuleReference) async throws -> [ModuleTool] {
    try await read(module, params: [:]).tools.map(Self.described)
  }

  /// Runs a tool, given the module's params and the tool's arguments and options, each
  /// checked against its signature before it runs; returns the value it gives back,
  /// checked against its `returns`. What doesn't match its signature fails with
  /// `invalid-request`; the tool's own failure, or a value that doesn't match, with
  /// `tool-failed`.
  public func runTool(
    _ name: String, of module: ModuleReference, params: [String: BuildRequest.InputValue] = [:],
    arguments: [BuildRequest.InputValue], options: [String: BuildRequest.InputValue]
  ) async throws -> JSONValue {
    let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let given = ToolCommandLine(
      options: options.keys.sorted().map { ($0, options[$0]!) },
      arguments: arguments)
    return try await run(name, of: module, params: params, given: given, folder: folder)
  }

  /// Runs a tool with what follows its name on a command line, parsed by its signature
  /// as `wrappa module` parses it: `--<name>=<value>`, one of kind `bool` bare for true,
  /// anything else an argument, each value read by its kind, a path's made absolute from
  /// `currentFolder` (docs/cli.md § "wrappa module").
  public func runTool(
    _ name: String, of module: ModuleReference, params: [String: BuildRequest.InputValue] = [:],
    commandLine: [String], currentFolder: URL
  ) async throws -> JSONValue {
    let given = try ToolCommandLine(parsing: commandLine)
    return try await run(name, of: module, params: params, given: given, folder: currentFolder)
  }

  private func run(
    _ name: String, of module: ModuleReference, params: [String: BuildRequest.InputValue],
    given: ToolCommandLine, folder: URL
  ) async throws -> JSONValue {
    let read = try await read(module, params: params)
    guard let tool = read.tools.first(where: { $0.name.lowercased() == name.lowercased() }) else {
      let names = read.tools.map(\.name)
      throw WrappaError(
        code: .invalidRequest,
        summary: "the module has no tool \(name)"
          + (names.isEmpty ? ": it has none" : "; its tools are " + names.joined(separator: ", ")))
    }
    if !read.paramProblems.isEmpty {
      throw WrappaError(
        code: .invalidRequest,
        summary: read.paramProblems.map(\.message).joined(separator: "\n"),
        problems: read.paramProblems)
    }
    // docs/cli.md § "wrappa module" - running a tool needs every param without a default.
    let missing = read.params.keys.sorted().filter { read.params[$0]! == nil }
    if !missing.isEmpty {
      throw WrappaError(
        code: .invalidRequest,
        summary: "running \(name) needs the module's "
          + missing.map { "--\($0)" }.joined(separator: ", ") + ", which has no default")
    }
    let request = try given.request(for: tool, folder: folder)
    return try await wrappa.runTool(
      tool, options: request.options, arguments: request.arguments,
      params: read.params.compactMapValues { $0 })
  }

  /// A module's tools and params, its file read, its handlers asked their signatures.
  private func read(_ module: ModuleReference, params: [String: BuildRequest.InputValue])
    async throws -> ModuleTools
  {
    let (file, access): (URL, BuildRequest.Access)
    switch module {
    case .core(let name):
      // docs/modules/overview.md § "Core modules" - a core module this wrappa doesn't
      // have fails, saying so, as a USE of it does (and, for what looks like a file, how
      // a file is written).
      let file = name.contains("/") || name.lowercased().hasSuffix(".wrappfile")
      throw WrappaError.problems([
        Problem(
          check: "unknown-module",
          message: "\(name) is a core module's name, and this wrappa has no core module \(name)"
            + (file ? ": a module's file is written ./\(name)" : ""),
          location: nil)
      ])
    case .path(let url, let given):
      (file, access) = (url, given)
    }
    var build = BuildRequest(wrappfile: file)
    build.access = access
    return try await wrappa.handlers.operation { asking in
      let planning = try wrappa.planningRequest(build, handlers: asking)
      do {
        return try await Planner.tools(planning, params: params.mapValues(\.given))
      } catch let failed as ModuleToolsFailed {
        throw WrappaError.problems(failed.problems)
      }
    }
  }

  static func described(_ tool: ModuleToolEntry) -> ModuleTool {
    let signature = Signature(slots: tool.slots)
    return ModuleTool(
      name: tool.name, options: signature.optionsSchema, arguments: signature.argumentsSchema,
      returns: tool.returns?.json)
  }
}

/// What follows a tool's name, before its signature reads it: options, in order, each a
/// value or bare, and arguments.
struct ToolCommandLine {
  var options: [(String, BuildRequest.InputValue?)]
  var arguments: [BuildRequest.InputValue]

  init(options: [(String, BuildRequest.InputValue?)], arguments: [BuildRequest.InputValue]) {
    self.options = options
    self.arguments = arguments
  }

  /// `--<name>=<value>` or `--<name>`, and arguments, each text as written.
  init(parsing words: [String]) throws {
    options = []
    arguments = []
    for word in words {
      if word.hasPrefix("--"), word.count > 2 {
        let body = word.dropFirst(2)
        if let equals = body.firstIndex(of: "=") {
          options.append(
            (String(body[..<equals]), .text(String(body[body.index(after: equals)...]))))
        } else {
          options.append((String(body), nil))
        }
      } else {
        arguments.append(.text(word))
      }
    }
  }

  /// The `run` request's options and arguments, each checked against the tool's
  /// signature and read by its kind.
  func request(for tool: ModuleToolEntry, folder: URL) throws -> (
    options: [JSONValue], arguments: [JSONValue]
  ) {
    func refuse(_ message: String) -> WrappaError {
      WrappaError(code: .invalidRequest, summary: "\(tool.name): \(message)")
    }
    let declared = tool.slots.filter { $0.role == .option }
    var sent: [JSONValue] = []
    var seen: Set<String> = []
    for (name, value) in options {
      guard let slot = declared.first(where: { $0.name == name }) else {
        throw refuse("it has no option --\(name)")
      }
      if seen.contains(name) && !slot.repeats { throw refuse("--\(name) may be given once") }
      seen.insert(name)
      let schema = slot.repeats ? (slot.schema.items ?? .any) : slot.schema
      guard let value else {
        // docs/wrappfile/types.md § "Booleans given bare" - one of kind bool given bare is true.
        guard schema.type == "boolean" else { throw refuse("--\(name) needs a value") }
        sent.append(["name": .string(name)])
        continue
      }
      let read = try Self.read(value, schema, folder: folder) { refuse("--\(name): \($0)") }
      sent.append(["name": .string(name), "value": read])
    }
    for slot in declared where slot.required && !seen.contains(slot.name) {
      throw refuse("it needs --\(slot.name)")
    }
    let slots = tool.slots.filter { $0.role != .option }
    var given = arguments[...]
    var sentArguments: [JSONValue] = []
    for slot in slots {
      if slot.variadic {
        let schema = slot.schema.items ?? .any
        while let value = given.popFirst() {
          sentArguments.append(
            try Self.read(value, schema, folder: folder) { refuse("\(slot.name): \($0)") })
        }
        continue
      }
      guard let value = given.popFirst() else {
        if slot.required { throw refuse("it needs \(slot.name)") }
        continue
      }
      sentArguments.append(
        try Self.read(value, slot.schema, folder: folder) { refuse("\(slot.name): \($0)") })
    }
    if !given.isEmpty {
      throw refuse(
        "it takes \(slots.count) argument\(slots.count == 1 ? "" : "s"), given \(arguments.count)")
    }
    return (sent, sentArguments)
  }

  /// A value read by its kind, as `--input` reads one: text as written, anything else as
  /// its kind reads it; a path absolute (docs/cli.md § "wrappa module").
  static func read(
    _ value: BuildRequest.InputValue, _ schema: Schema, folder: URL,
    refuse: (String) -> WrappaError
  ) throws -> JSONValue {
    let json: JSONValue
    switch value {
    case .text(let text): json = schema.takesText ? .string(text) : Kinds.read(text, as: schema)
    case .value(let given): json = given
    case .hostRelativePath(let url):
      json = .string(url.standardizedFileURL.path(percentEncoded: false))
    case .url(let url): json = .string(url.absoluteString)
    }
    if let problem = schema.problem(with: json) { throw refuse(problem) }
    return absolute(json, schema, folder: folder)
  }

  /// A value with every path of the Mac's in it written in full from `folder`: the value
  /// itself, a list's items and an object's fields, at any depth, as their schemas say
  /// (docs/extensions/extension-protocol.md § "Tools" - paths absolute).
  static func absolute(_ json: JSONValue, _ schema: Schema, folder: URL) -> JSONValue {
    switch json {
    case .string(let path):
      guard [.hostRelativePath, .anyPath].contains(schema.meaning), !path.contains("://")
      else { return json }
      return .string(HostPath.full(path, folder: folder))
    case .array(let items):
      guard let itemSchema = schema.items else { return json }
      return .array(items.map { absolute($0, itemSchema, folder: folder) })
    case .object(let fields):
      let properties = schema.json["properties"]?.objectValue ?? [:]
      let additional = schema.json["additionalProperties"].flatMap {
        $0.objectValue != nil ? Schema(json: $0) : nil
      }
      return .object(
        fields.reduce(into: [:]) { result, field in
          let fieldSchema = properties[field.key].map(Schema.init(json:)) ?? additional
          result[field.key] =
            fieldSchema.map { absolute(field.value, $0, folder: folder) } ?? field.value
        })
    default:
      return json
    }
  }
}

extension Wrappa {
  /// Runs a tool in a process of its own, unsandboxed, as a launch's steps are, with no
  /// time limit, given a temporary folder removed after it; its value checked against
  /// its `returns` (docs/extensions/extension-protocol.md § "Tools").
  func runTool(
    _ tool: ModuleToolEntry, options: [JSONValue], arguments: [JSONValue],
    params: [String: JSONValue]
  ) async throws -> JSONValue {
    let temporary = configuration.roots.temporary.appending(
      path: "wrappa-tool-\(UUID().uuidString.lowercased())", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temporary) }
    let shown = tool.implementation.shown
    let log = configuration.log
    let process: HandlerProcess
    do {
      process = try await HandlerProcess.start(
        implementation: tool.implementation, sandbox: nil,
        // It finds an app's stores as the launcher does, from the account's home
        // (docs/extensions/extension-points.md § "REGISTER TOOL").
        environment: ["HOME": configuration.roots.home.path(percentEncoded: false)],
        log: { line in
          log?(
            LogEntry(build: nil, level: .info, category: "handlers", message: "\(shown): \(line)"))
        },
        temporaryRoot: configuration.roots.temporary, helloTimeLimit: handlers.limits.hello)
    } catch {
      throw WrappaError(
        code: .toolFailed, summary: "the tool \(tool.name) couldn't start: \(error)")
    }
    let answer: HandlerAnswer
    do {
      answer = try await process.send(
        provider: .tool, action: "run", phase: .tool, name: tool.name,
        properties: [
          "options": .array(options), "arguments": .array(arguments),
          "params": .object(params), "temp": .string(temporary.path(percentEncoded: false)),
        ])
    } catch {
      await process.end()
      throw WrappaError(code: .toolFailed, summary: "the tool \(tool.name) failed: \(error)")
    }
    await process.end()
    if let error = answer.error {
      throw WrappaError(code: .toolFailed, summary: "the tool \(tool.name) failed: \(error)")
    }
    let value = answer.response["value"] ?? .null
    if let returns = tool.returns, let problem = returns.problem(with: value) {
      throw WrappaError(
        code: .toolFailed,
        summary: "the tool \(tool.name) gave back a value its signature doesn't say: \(problem)")
    }
    return value
  }
}

extension WrappaError.Code {
  /// A module's tool failed, or gave back a value that doesn't match its `returns`
  /// (docs/swift-api.md § "Failing").
  public static let toolFailed = Self(rawValue: "tool-failed")
}
