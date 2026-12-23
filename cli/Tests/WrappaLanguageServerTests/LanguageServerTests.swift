import Foundation
import Synchronization
import Testing
import Wrappa

@testable import WrappaLanguageServer

/// What a server writes, each message as it's read back.
private final class Written: Sendable {
  private let messages = Mutex<[JSONValue]>([])

  func withLock<Result>(_ body: (inout [JSONValue]) -> Result) -> Result {
    messages.withLock { body(&$0) }
  }
}

/// A whole file that lints clean.
private let clean = "APP --default-id=com.example.lsp\nRUN /usr/bin/true\nLAUNCH /usr/bin/true\n"

/// A server driven in-process, and what it writes.
private final class Session: Sendable {
  let server: LanguageServer
  let written = Written()
  let folder: URL

  init(fullCheck: Bool = true, files: [String: String] = [:]) throws {
    folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-lsp-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for (path, text) in files {
      let url = folder.appending(path: path)
      try text.write(to: url, atomically: true, encoding: .utf8)
      if path.hasSuffix(".sh") {
        try FileManager.default.setAttributes(
          [.posixPermissions: 0o755], ofItemAtPath: url.path(percentEncoded: false))
      }
    }
    var wrappa: Wrappa?
    if fullCheck {
      let configuration = Configuration(caches: .isolated(at: folder.appending(path: "caches")))
      wrappa = try Wrappa(configuration: configuration)
    }
    let written = self.written
    server = LanguageServer(wrappa: wrappa, delay: .zero) { data in
      var reader = MessageReader()
      for case .message(let message) in reader.take(data) {
        written.withLock { $0.append(message) }
      }
    }
  }

  deinit { try? FileManager.default.removeItem(at: folder) }

  func uri(_ name: String) -> String { folder.appending(path: name).absoluteString }

  func send(_ method: String, _ params: JSONValue = .null, id: Int? = nil) async {
    var message: [String: JSONValue] = [
      "jsonrpc": "2.0", "method": .string(method), "params": params,
    ]
    if let id { message["id"] = .number(Double(id)) }
    await server.handle(.object(message))
    await server.settled()
  }

  func initialize() async {
    await send(
      "initialize", ["rootUri": .string(folder.absoluteString), "capabilities": [:]], id: 1)
    await send("initialized", [:])
  }

  func open(_ name: String, _ text: String) async {
    await send(
      "textDocument/didOpen",
      [
        "textDocument": [
          "uri": .string(uri(name)), "languageId": "wrapp", "version": 1, "text": .string(text),
        ]
      ])
  }

  func change(_ name: String, _ text: String) async {
    await send(
      "textDocument/didChange",
      [
        "textDocument": ["uri": .string(uri(name)), "version": 2],
        "contentChanges": [["text": .string(text)]],
      ])
  }

  func save(_ name: String) async {
    await send("textDocument/didSave", ["textDocument": ["uri": .string(uri(name))]])
  }

  /// The answer to the request with an id.
  func answer(_ id: Int) -> JSONValue? {
    written.withLock { $0.last { $0["id"]?.intValue == id } }
  }

  /// The last diagnostics published, as each one's link to its check's section.
  var lastLinks: [String] {
    let last = written.withLock {
      $0.last { $0["method"]?.stringValue == "textDocument/publishDiagnostics" }
    }
    return last?["params"]?["diagnostics"]?.arrayValue?.compactMap {
      $0["codeDescription"]?["href"]?.stringValue
    } ?? []
  }

  /// The last diagnostics published, as each one's code.
  var lastCodes: [String] {
    let last = written.withLock {
      $0.last { $0["method"]?.stringValue == "textDocument/publishDiagnostics" }
    }
    return last?["params"]?["diagnostics"]?.arrayValue?.compactMap { $0["code"]?.stringValue }
      ?? []
  }
}

/// @see docs/cli/lsp.md § "wrappa lsp"
@Suite struct LanguageServerProtocolTests {
  @Test func initializeAnswersWithWhatItDoes() async throws {
    let session = try Session()
    await session.initialize()
    let capabilities = try #require(session.answer(1)?["result"]?["capabilities"])
    #expect(capabilities["textDocumentSync"]?["change"]?.intValue == 1)
    #expect(capabilities["semanticTokensProvider"]?["full"]?.boolValue == true)
    #expect(capabilities["documentFormattingProvider"]?.boolValue == true)
  }

  @Test func aRequestBeforeInitializeIsRefused() async throws {
    let session = try Session()
    await session.send(
      "textDocument/semanticTokens/full", ["textDocument": ["uri": "file:///a.wap"]], id: 7)
    #expect(session.answer(7)?["error"]?["code"]?.intValue == -32002)
  }

  @Test func aNotificationBeforeInitializeIsDroppedAndInitializeAnsweredOnce() async throws {
    let session = try Session(fullCheck: false)
    await session.open("app.wap", "RUN \"\n")
    #expect(session.written.withLock { $0.isEmpty })
    await session.initialize()
    await session.send("initialize", ["capabilities": [:]], id: 2)
    #expect(session.answer(2)?["error"]?["code"]?.intValue == -32600)
  }

  @Test func anUnknownRequestIsAnErrorAndANotificationIgnored() async throws {
    let session = try Session()
    await session.initialize()
    await session.send("textDocument/hover", [:], id: 2)
    await session.send("$/setTrace", [:])
    #expect(session.answer(2)?["error"]?["code"]?.intValue == -32601)
  }

  @Test func aMessageThatIsntJSONIsAnsweredAndTheServerCarriesOn() async throws {
    let session = try Session()
    let input: [[UInt8]] = [
      Array("Content-Length: 5\r\n\r\n{nope".utf8),
      Array(framed(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": [:]])),
      Array(framed(["jsonrpc": "2.0", "id": 3, "method": "shutdown"])),
      Array(framed(["jsonrpc": "2.0", "method": "exit"])),
    ]
    let code = await session.server.serve(input.async)
    #expect(code == 0)
    #expect(session.written.withLock { $0.first?["error"]?["code"]?.intValue } == -32700)
    #expect(session.answer(1)?["result"]?["capabilities"] != nil)
    #expect(session.answer(3)?["result"] == .null)
  }

  @Test func itExitsOneWithoutShutdown() async throws {
    let exited = try Session()
    #expect(
      await exited.server.serve([Array(framed(["jsonrpc": "2.0", "method": "exit"]))].async) == 1)
    let ended = try Session()
    #expect(await ended.server.serve([[UInt8]]().async) == 1)
  }

  @Test func framesSplitAndJoinedAreRead() {
    var reader = MessageReader()
    let one = Array(framed(["id": 1]))
    let two = Array(framed(["id": 2]))
    #expect(reader.take(one.prefix(5)).isEmpty)
    #expect(reader.take(one.dropFirst(5) + two) == [.message(["id": 1]), .message(["id": 2])])
  }
}

/// @see docs/language-support.md § "The language server"
@Suite struct LanguageServerTests {
  /// @see docs/language-support.md § "What's highlighted"
  @Test func coloursAreSemanticTokensInUTF16() async throws {
    let session = try Session()
    await session.initialize()
    await session.open("app.wap", "RUN echo\nCONST é = \"😀\" AS x")
    await session.send(
      "textDocument/semanticTokens/full",
      ["textDocument": ["uri": .string(session.uri("app.wap"))]], id: 2)
    let data = session.answer(2)?["result"]?["data"]?.arrayValue?.compactMap(\.intValue)
    // RUN (the command is the grammar's); then CONST, =, "😀" (its emoji two UTF-16
    // units), AS, and x, a declaration.
    #expect(
      data == [
        0, 0, 3, 0, 0,
        1, 0, 5, 0, 0,
        0, 8, 1, 6, 0,
        0, 2, 4, 4, 0,
        0, 5, 2, 0, 0,
        0, 3, 1, 2, 1,
      ])
  }

  @Test func theSyntaxsProblemsAreShownAsYouType() async throws {
    let session = try Session(fullCheck: false)
    await session.initialize()
    await session.open("app.wap", "RUN echo\n")
    #expect(session.lastCodes.isEmpty)
    await session.change("app.wap", "ADD \"open\n")
    #expect(session.lastCodes == ["unclosed-quote"])
  }

  @Test func aFullCheckOnOpeningReplacesTheSyntaxs() async throws {
    let session = try Session()
    await session.initialize()
    await session.open("app.wap", "NOT-AN-INSTRUCTION x\n")
    #expect(session.lastCodes == ["unknown-instruction"])
  }

  /// @see docs/language-support.md § "The language server" - its check's id, which links to
  /// the id's section of the website's check ids page
  @Test func aProblemsIDLinksToItsSection() async throws {
    let session = try Session(fullCheck: false)
    await session.initialize()
    await session.open("app.wap", "ADD \"open\n")
    #expect(session.lastLinks == ["https://wrappa.cals.cafe/check-ids/#unclosed-quote"])
  }

  @Test func aChangeShowsTheSyntaxsUntilTheNextSave() async throws {
    let session = try Session()
    await session.initialize()
    await session.open("app.wap", "NOT-AN-INSTRUCTION x\n")
    await session.change("app.wap", "OTHER-UNKNOWN x\n")
    #expect(session.lastCodes.isEmpty)
    await session.save("app.wap")
    #expect(session.lastCodes == ["unknown-instruction"])
  }

  @Test func aFullCheckOfAnOlderTextIsNeverShown() async throws {
    let session = try Session()
    await session.initialize()
    // Opening starts a full check; a change before it's reported makes it stale.
    await session.server.handle([
      "jsonrpc": "2.0", "method": "textDocument/didOpen",
      "params": [
        "textDocument": [
          "uri": .string(session.uri("app.wap")), "version": 1, "text": "NOT-AN-INSTRUCTION x\n",
        ]
      ],
    ])
    await session.change("app.wap", clean)
    await session.save("app.wap")
    #expect(session.lastCodes.isEmpty)
  }

  @Test func aFileNotEndingWapIsWarned() async throws {
    let session = try Session()
    await session.initialize()
    await session.open("app.txt", "RUN true\n")
    #expect(session.lastCodes.contains("not-a-wap-file"))
  }

  @Test func aProblemsRangeRunsToTheEndOfItsWord() {
    let lines = DocumentLines("RUN x\nFOO-BAR baz")
    let range = lines.range(of: SourceLocation(file: "app.wap", line: 2, column: 1))
    #expect(range["end"]?["character"]?.intValue == 7)
    let atEnd = lines.range(of: SourceLocation(file: "app.wap", line: 1, column: 4))
    #expect(atEnd["end"]?["character"]?.intValue == 5)
  }

  /// @see docs/wrapp/syntax.md § "Places in a file"
  @Test func aScalarColumnIsSentInUTF16() {
    // `e` and a combining accent are two scalars and two units; the emoji is one scalar
    // and two units.
    let lines = DocumentLines("ADD e\u{301}🎮 b")
    #expect(lines.utf16(line: 0, column: 6) == 6)
    #expect(lines.utf16(line: 0, column: 7) == 8)
    let range = lines.range(of: SourceLocation(file: "app.wap", line: 1, column: 9))
    #expect(range["start"]?["character"]?.intValue == 9)
    #expect(range["end"]?["character"]?.intValue == 10)
    let tokens = lines.semanticTokens([
      HighlightSpan(line: 1, column: 5, length: 3, scope: .string)
    ])
    #expect(tokens == [0, 4, 4, 4, 0])
  }

  @Test func crlfLineEndsAreLinesAsTheParserReadsThem() {
    let lines = DocumentLines("RUN a\r\nRUN bc\r\n")
    #expect(lines.lines.count == 3)
    #expect(lines.whole["end"]?["line"]?.intValue == 2)
    #expect(lines.utf16(line: 1, column: 6) == 6)
  }

  @Test func formattingIsTheWholeFileAsFmtWritesIt() async throws {
    let session = try Session()
    await session.initialize()
    await session.open("app.wap", "run   echo\n")
    let params: JSONValue = [
      "textDocument": ["uri": .string(session.uri("app.wap"))], "options": [:],
    ]
    await session.send("textDocument/formatting", params, id: 2)
    let edits = session.answer(2)?["result"]?.arrayValue
    #expect(edits?.count == 1)
    #expect(edits?.first?["newText"]?.stringValue == "RUN echo\n")
    await session.change("app.wap", "ADD \"open\n")
    await session.send("textDocument/formatting", params, id: 3)
    #expect(session.answer(3)?["result"] == .null)
  }

  @Test func aModuleOpenedAloneIsCheckedAsLintChecksIt() async throws {
    let module = "PARAM account\nCONST greeting = \"hi ${param.account}\"\n"
    let session = try Session(files: ["platform.wap": module])
    await session.initialize()
    await session.open("platform.wap", module)
    let configuration = Configuration(
      caches: .isolated(at: session.folder.appending(path: "lint")))
    var request = BuildRequest(file: session.folder.appending(path: "platform.wap"))
    request.access = .init(paths: [session.folder])
    let report = try await Wrappa(configuration: configuration).lint(request)
    #expect(session.lastCodes == (report.problems + report.warnings).map(\.check))
  }
}

/// @see docs/language-support.md § "In a folder not trusted"
@Suite struct SyntaxOnlyTests {
  static let app = "REGISTER INSTRUCTION mark ./mark.sh\nMARK x\n"
  /// A program that says it was started, which a full check shows in its problem.
  static let files = [
    "app.wap": app,
    "mark.sh": "#!/bin/sh\necho mark was started >&2\nexit 1\n",
  ]

  fileprivate func session(fullCheck: Bool) async throws -> Session {
    let session = try Session(fullCheck: fullCheck, files: Self.files)
    await session.initialize()
    await session.open("app.wap", Self.app)
    await session.save("app.wap")
    let document: JSONValue = ["textDocument": ["uri": .string(session.uri("app.wap"))]]
    await session.send("textDocument/semanticTokens/full", document, id: 2)
    await session.send("textDocument/formatting", document, id: 3)
    return session
  }

  fileprivate func started(_ session: Session) -> Bool {
    session.written.withLock { messages in
      messages.contains { $0.jsonText.contains("mark was started") }
    }
  }

  @Test func nothingAFileNamesIsRun() async throws {
    let session = try await session(fullCheck: false)
    #expect(
      session.answer(1)?["result"]?["capabilities"]?["documentFormattingProvider"] == false)
    #expect(session.answer(2)?["result"]?["data"] != nil)
    #expect(session.answer(3)?["result"] == .null)
    #expect(!started(session))
  }

  /// The fixture's program says it was started, as a full check starts it.
  @Test func aFullCheckRunsIt() async throws {
    let session = try await session(fullCheck: true)
    #expect(started(session))
  }
}

extension Array where Element == [UInt8] {
  /// The chunks as a server's input.
  var async: AsyncStream<[UInt8]> {
    AsyncStream { continuation in
      for chunk in self { continuation.yield(chunk) }
      continuation.finish()
    }
  }
}
