import Foundation
import Wrappa

/// `wrappa lsp`: a language server for Wrapp, over the Language Server Protocol. It
/// colours a `.wap` file (semantic tokens), shows its problems (diagnostics) and formats
/// it (docs/language-support.md § "The language server", docs/cli/lsp.md § "wrappa lsp").
public actor LanguageServer {
  /// What runs a full check and formats; nil in syntax-only mode, so nothing a `.wap`
  /// file names can be run (docs/language-support.md § "In a folder not trusted").
  private let wrappa: Wrappa?
  private let write: @Sendable (Data) -> Void
  /// How long after a change the syntax is checked, and after a save the full check
  /// starts, so typing doesn't start one a keystroke.
  private let delay: Duration
  private var documents: [String: Document] = [:]
  /// The folders open in the editor, which a full check may read.
  private var folders: [URL] = []
  private var initialized = false
  private var shutDown = false
  private var exitCode: Int32?

  struct Document {
    var text: String
    var version: JSONValue = .null
    var syntax: [JSONValue] = []
    /// The full check's diagnostics, and the text they're of.
    var lint: (text: String, diagnostics: [JSONValue])?
    var syntaxTask: Task<Void, Never>?
    var lintTask: Task<Void, Never>?
  }

  /// A server writing its messages with `write`, already framed. With no `wrappa`, it
  /// colours and reports the syntax's problems only.
  public init(
    wrappa: Wrappa?, delay: Duration = .milliseconds(200),
    write: @escaping @Sendable (Data) -> Void
  ) {
    self.wrappa = wrappa
    self.delay = delay
    self.write = write
  }

  /// Serves the messages read from `input`, until `exit`; the code to exit with: 0 after
  /// `shutdown`, 1 without one (docs/cli/lsp.md § "wrappa lsp").
  public func serve<Input: AsyncSequence>(_ input: Input) async -> Int32
  where Input.Element == [UInt8] {
    var reader = MessageReader()
    do {
      for try await chunk in input {
        for frame in reader.take(chunk) {
          switch frame {
          case .message(let message): await handle(message)
          case .malformed: respond(error: -32700, "The message isn't JSON-RPC's JSON.", to: .null)
          }
          if let exitCode { return finish(exitCode) }
        }
      }
    } catch {}
    return finish(shutDown ? 0 : 1)
  }

  private func finish(_ code: Int32) -> Int32 {
    for document in documents.values {
      document.syntaxTask?.cancel()
      document.lintTask?.cancel()
    }
    return code
  }

  /// Standard input, as it's read, a chunk at a time.
  public static func standardInput() -> AsyncStream<[UInt8]> {
    AsyncStream { continuation in
      Thread.detachNewThread {
        while true {
          let data = FileHandle.standardInput.availableData
          guard !data.isEmpty else { break }
          continuation.yield([UInt8](data))
        }
        continuation.finish()
      }
    }
  }

  func handle(_ message: JSONValue) async {
    // A response to a request of the server's own: it sends none.
    guard let method = message["method"]?.stringValue else { return }
    let id = message["id"]
    let params = message["params"] ?? .null
    // Before `initialize` and after `shutdown`, a request is refused and a notification
    // other than `exit` dropped; `initialize` is answered once.
    let refused =
      shutDown || (initialized ? method == "initialize" : method != "initialize")
    if refused && method != "exit" {
      guard let id else { return }
      let (code, reason) =
        shutDown
        ? (-32600, "The server is shut down.")
        : initialized
          ? (-32600, "The server is already initialized.")
          : (-32002, "The server is not initialized.")
      return respond(error: code, reason, to: id)
    }
    switch method {
    case "initialize": respond(initialize(params), to: id)
    case "shutdown":
      shutDown = true
      respond(.null, to: id)
    case "exit": exitCode = shutDown ? 0 : 1
    case "textDocument/didOpen": open(params["textDocument"])
    case "textDocument/didChange": change(params)
    case "textDocument/didSave": save(params["textDocument"]?["uri"]?.stringValue)
    case "textDocument/didClose": close(params["textDocument"]?["uri"]?.stringValue)
    case "textDocument/semanticTokens/full":
      respond(semanticTokens(params["textDocument"]?["uri"]?.stringValue), to: id)
    case "textDocument/formatting":
      respond(await formatting(params["textDocument"]?["uri"]?.stringValue), to: id)
    default:
      if let id { respond(error: -32601, "wrappa lsp doesn't handle \(method).", to: id) }
    }
  }

  private func initialize(_ params: JSONValue) -> JSONValue {
    initialized = true
    let uris =
      params["workspaceFolders"]?.arrayValue?.compactMap { $0["uri"]?.stringValue }
      ?? params["rootUri"]?.stringValue.map { [$0] } ?? []
    folders = uris.compactMap(Self.fileURL)
    return [
      "capabilities": [
        "positionEncoding": "utf-16",
        "textDocumentSync": ["openClose": true, "change": 1, "save": ["includeText": false]],
        "semanticTokensProvider": [
          "legend": [
            "tokenTypes": .array(SemanticToken.types.map { .string($0) }),
            "tokenModifiers": .array(SemanticToken.modifiers.map { .string($0) }),
          ],
          "full": true,
        ],
        "documentFormattingProvider": .bool(wrappa != nil),
      ],
      "serverInfo": ["name": "wrappa", "version": .string(Wrappa.version)],
    ]
  }

  private func open(_ document: JSONValue?) {
    guard let uri = document?["uri"]?.stringValue, let text = document?["text"]?.stringValue
    else { return }
    documents[uri] = Document(text: text, version: document?["version"] ?? .null)
    checkSyntax(uri)
    scheduleLint(uri)
  }

  private func change(_ params: JSONValue) {
    guard let uri = params["textDocument"]?["uri"]?.stringValue, documents[uri] != nil,
      let text = params["contentChanges"]?.arrayValue?.last?["text"]?.stringValue
    else { return }
    documents[uri]?.text = text
    documents[uri]?.version = params["textDocument"]?["version"] ?? .null
    documents[uri]?.syntaxTask?.cancel()
    let delay = self.delay
    documents[uri]?.syntaxTask = Task {
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled else { return }
      self.checkSyntax(uri, ifStill: text)
    }
  }

  private func save(_ uri: String?) {
    guard let uri, documents[uri] != nil else { return }
    scheduleLint(uri)
  }

  private func close(_ uri: String?) {
    guard let uri, let document = documents.removeValue(forKey: uri) else { return }
    document.syntaxTask?.cancel()
    document.lintTask?.cancel()
    notify("textDocument/publishDiagnostics", ["uri": .string(uri), "diagnostics": []])
  }

  /// The syntax's problems, which read nothing but the text
  /// (docs/language-support.md § "The language server" - problems as you type).
  private func checkSyntax(_ uri: String, ifStill text: String? = nil) {
    guard let document = documents[uri], text == nil || document.text == text else { return }
    let name = Self.name(of: uri)
    let report = Wrappa.lintSyntax(document.text, file: name)
    documents[uri]?.syntax = Self.diagnostics(report, in: document.text, file: name)
    publish(uri)
  }

  /// A full check, `wrappa lint` of the document's file as it is in the editor, a moment
  /// after it's opened or saved; a newer one stops one still running
  /// (docs/language-support.md § "The language server" - a full check).
  private func scheduleLint(_ uri: String) {
    guard let wrappa, let url = Self.fileURL(uri), let document = documents[uri] else { return }
    document.lintTask?.cancel()
    let (text, folders, delay, name) = (document.text, folders, delay, Self.name(of: uri))
    documents[uri]?.lintTask = Task {
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled else { return }
      var request = BuildRequest(file: url)
      request.text = text
      request.access = .init(paths: folders)
      let report: LintReport
      do {
        report = try await wrappa.lint(request)
      } catch {
        self.notify(
          "window/logMessage", ["type": 1, "message": .string("wrappa lint failed: \(error)")])
        return
      }
      guard !Task.isCancelled else { return }
      self.linted(uri, text: text, Self.diagnostics(report, in: text, file: name))
    }
  }

  private func linted(_ uri: String, text: String, _ diagnostics: [JSONValue]) {
    guard documents[uri]?.text == text else { return }
    documents[uri]?.lint = (text, diagnostics)
    publish(uri)
  }

  /// The full check's diagnostics while they're of the text as it is, else the syntax's.
  private func publish(_ uri: String) {
    guard let document = documents[uri] else { return }
    let diagnostics =
      document.lint.flatMap { $0.text == document.text ? $0.diagnostics : nil }
      ?? document.syntax
    notify(
      "textDocument/publishDiagnostics",
      ["uri": .string(uri), "version": document.version, "diagnostics": .array(diagnostics)])
  }

  private func semanticTokens(_ uri: String?) -> JSONValue {
    guard let uri, let text = documents[uri]?.text else { return .null }
    let data = DocumentLines(text).semanticTokens(Wrappa.highlight(text, as: .file))
    return ["data": .array(data.map { .number(Double($0)) })]
  }

  /// The whole file as `wrappa fmt` writes it, one edit; none for a file that doesn't
  /// parse, its problems already shown.
  private func formatting(_ uri: String?) async -> JSONValue {
    guard let wrappa, let uri, let text = documents[uri]?.text else { return .null }
    let file = Self.fileURL(uri)?.path(percentEncoded: false) ?? Self.name(of: uri)
    guard let result = try? await wrappa.format(text, file: file, access: .init(paths: folders))
    else { return .null }
    guard result.text != text else { return [] }
    return [["range": DocumentLines(text).whole, "newText": .string(result.text)]]
  }

  /// Whether every check started has ended: for tests.
  func settled() async {
    for document in documents.values {
      await document.syntaxTask?.value
      await document.lintTask?.value
    }
  }
}

extension LanguageServer {
  private func respond(_ result: JSONValue, to id: JSONValue?) {
    guard let id else { return }
    write(framed(["jsonrpc": "2.0", "id": id, "result": result]))
  }

  private func respond(error code: Int, _ message: String, to id: JSONValue) {
    write(
      framed([
        "jsonrpc": "2.0", "id": id,
        "error": ["code": .number(Double(code)), "message": .string(message)],
      ]))
  }

  private func notify(_ method: String, _ params: JSONValue) {
    write(framed(["jsonrpc": "2.0", "method": .string(method), "params": params]))
  }

  static func fileURL(_ uri: String) -> URL? {
    guard let url = URL(string: uri), url.isFileURL else { return nil }
    return url
  }

  /// The document's file name, which its problems' locations carry.
  static func name(of uri: String) -> String {
    fileURL(uri)?.lastPathComponent ?? URL(string: uri)?.lastPathComponent ?? uri
  }

  /// A check id's section on the website's page of check ids, which the editor links the id
  /// to (docs/language-support.md § "The language server").
  static func checkPage(_ check: String) -> String {
    "https://wrappa.cals.cafe/check-ids/#\(check)"
  }

  /// A report's problems and warnings as diagnostics. One in another file (a module the
  /// document uses) is shown at the document's start, saying where it is.
  static func diagnostics(_ report: LintReport, in text: String, file: String) -> [JSONValue] {
    let lines = DocumentLines(text)
    func diagnostic(_ problem: Problem, severity: Int) -> JSONValue {
      var message = problem.message
      var location = problem.location
      if let place = location, place.file != file {
        message = "\(place.file):\(place.line): \(message)"
        location = nil
      }
      return [
        "range": lines.range(of: location), "severity": .number(Double(severity)),
        "code": .string(problem.check),
        "codeDescription": ["href": .string(checkPage(problem.check))],
        "source": "wrappa", "message": .string(message),
      ]
    }
    return report.problems.map { diagnostic($0, severity: 1) }
      + report.warnings.map { diagnostic($0, severity: 2) }
  }
}
