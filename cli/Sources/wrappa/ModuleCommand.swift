import ArgumentParser
import Foundation
import Wrappa

/// `wrappa module`: a module's tools listed, described or run (docs/cli/module.md § "wrappa module").
/// Its arguments pass through untouched: the module's params come before the tool's
/// name, and what follows is parsed by the tool's own signature.
struct Module: WrappaRunnable {
  static let configuration = CommandConfiguration(
    abstract: "Runs a module's tool, or lists its tools.",
    usage: """
      wrappa module <module> [--allow-path <path>]… [--<param>=<value>]… <tool> [<arguments and options>…] [--format text|json]
      wrappa module <module> [--allow-path <path>]… <tool> --help
      wrappa module <module> [--allow-path <path>]…
      """)
  @Argument(parsing: .captureForPassthrough) var arguments: [String] = []

  /// The command line, read: wrappa's own options taken out wherever they are, the
  /// params before the tool, and what follows the tool kept for its signature.
  struct Read {
    var module: ModuleReference
    var params: [String: BuildRequest.InputValue] = [:]
    var tool: String?
    var toolWords: [String] = []
    var help = false
    var json = false

    /// A module's param, `--<name>=<value>`, given before the tool's name; or `--<name>`
    /// bare, `true`, for one of kind `bool`, as `USE` takes it
    /// (docs/wrapp/types.md § "Booleans given bare"). The library reads it by the
    /// param's kind, so one of another kind given bare is refused there.
    mutating func param(_ word: String) throws {
      let body = word.dropFirst(2)
      guard !body.isEmpty, body.first != "=" else {
        throw ValidationError("a module's param is --<name>=<value>, not \(word)")
      }
      guard let equals = body.firstIndex(of: "=") else {
        let name = String(body)
        guard params[name] == nil else { throw ValidationError("--\(name) is given twice") }
        params[name] = .value(.bool(true))
        return
      }
      let name = String(body[..<equals])
      guard params[name] == nil else { throw ValidationError("--\(name) is given twice") }
      params[name] = .text(String(body[body.index(after: equals)...]))
    }
  }

  func execute() async throws {
    // Passing everything through swallows `--help`, so `wrappa module --help` is
    // answered here; a tool's own `--help` comes after the module and the tool.
    if let first = arguments.first, first == "--help" || first == "-h" {
      print(Module.helpMessage())
      return
    }
    let read = try Self.read(arguments)
    let wrappa = try makeWrappa()
    guard let tool = read.tool else {
      let tools = try await reportingFailure { try await wrappa.modules.tools(of: read.module) }
      for tool in tools { print(tool.name) }
      return
    }
    if read.help {
      let tools = try await reportingFailure { try await wrappa.modules.tools(of: read.module) }
      guard let found = tools.first(where: { $0.name.lowercased() == tool.lowercased() }) else {
        throw ValidationError("the module has no tool \(tool)")
      }
      print(found.help)
      return
    }
    let value = try await reportingFailure {
      do {
        return try await wrappa.modules.runTool(
          tool, of: read.module, params: read.params, commandLine: read.toolWords,
          currentFolder: URL.currentDirectory())
      } catch let error as WrappaError where error.code == .invalidRequest {
        // docs/cli/module.md § "wrappa module" - refused with exit code 2, before the tool runs.
        FileHandle.standardError.write(Data("error: \(error.summary)\n".utf8))
        throw ExitCode(ExitCodes.usage)
      }
    }
    print(Self.shown(value, json: read.json))
  }

  /// As text, a string as it is, and any other value as JSON indented by two spaces; or
  /// as JSON, with `--format json` (docs/cli/module.md § "wrappa module").
  static func shown(_ value: JSONValue, json: Bool) -> String {
    if !json, case .string(let text) = value { return text }
    if json { return value.jsonText }
    guard
      let object = try? JSONSerialization.jsonObject(
        with: Data(value.jsonText.utf8), options: .fragmentsAllowed),
      let data = try? JSONSerialization.data(
        withJSONObject: object,
        options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])
    else { return value.jsonText }
    return String(decoding: data, as: UTF8.self)
  }

  static func read(_ words: [String]) throws -> Read {
    guard let first = words.first else { throw ValidationError("missing module") }
    guard !first.hasPrefix("-") else {
      throw ValidationError("the module comes first: wrappa module <module> …")
    }
    var access = BuildRequest.Access()
    var read = Read(module: .core(first))
    var index = 1
    func value(of word: String, _ name: String) throws -> String {
      if word.hasPrefix("--\(name)=") { return String(word.dropFirst(name.count + 3)) }
      index += 1
      guard index < words.count else { throw ValidationError("--\(name) needs a value") }
      return words[index]
    }
    while index < words.count {
      let word = words[index]
      defer { index += 1 }
      if word == "--allow-path" || word.hasPrefix("--allow-path=") {
        guard read.tool == nil else {
          throw ValidationError("--allow-path comes before the tool's name")
        }
        let path = try value(of: word, "allow-path")
        if path == "*" { access.anyPath = true } else { access.paths.append(absolute(path)) }
      } else if word == "--format" || word.hasPrefix("--format=") {
        switch try value(of: word, "format") {
        case "text": read.json = false
        case "json": read.json = true
        case let other: throw ValidationError("--format is text or json, not \(other)")
        }
      } else if word == "--help" || word == "-h", read.tool != nil {
        read.help = true
      } else if read.tool != nil {
        read.toolWords.append(word)
      } else if word.hasPrefix("--") {
        // docs/cli/module.md § "wrappa module" - the module's params come before the tool's name.
        try read.param(word)
      } else {
        read.tool = word
      }
    }
    // docs/cli/module.md § "wrappa module" - a module is named as USE names one: by its path, with
    // ./, ../ or /, or a core module by its name.
    if ["./", "../", "/"].contains(where: first.hasPrefix) {
      read.module = .path(absolute(first), access: access)
    }
    return read
  }
}
