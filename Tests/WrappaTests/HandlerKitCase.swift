import Foundation
import Testing
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaRosetta
import WrappaTestHandlerTypes
import WrappaTestSupport
import WrappaTestcoreHandlers

@_spi(Testing) @testable import Wrappa

/// A `"do": "kit"` case: the exchange played with the test handler's kit types, as a
/// program and in-process, matching the same lines either way. A `"do": "core"` case
/// plays it with testcore's handlers: `wrappa-testcore-handler`, and in-process as a core
/// module's are served, through its held context, its programs unsandboxed
/// (docs/implementation-notes.md § "Testing core modules"); with `case.json`'s `module`,
/// another core module's handlers (`rosetta`: `wrappa-rosetta-handler`).
struct HandlerKitCase {
  let original: FixtureCase
  let info: WrappaTestSupport.JSONValue
  var testcore = false

  func run() async throws {
    let work = try temporaryFolder("kit")
    defer { FixtureTree.remove(work) }
    for folder in ["tree", "temp"] {
      try FileManager.default.createDirectory(
        at: work.appending(path: folder), withIntermediateDirectories: true)
    }
    let placeholders = ["$WORK": work.path(percentEncoded: false).trimmingSuffix("/")]
    let exchange = try Exchange.read(original.file("exchange.jsonl"))
      .map { $0.replacing(placeholders) }
    var transports = ["program", "in-process"]
    if case .array? = info["transports"] { transports = info["transports"]!.strings }

    let module = info["module"]?.stringValue ?? "testcore"
    if transports.contains("program") {
      let program =
        testcore
        ? try builtProductsFolder().appending(path: "wrappa-\(module)-handler")
        : try testHandlerProgram()
      let handler = try HandlerDriver(program: program.path(percentEncoded: false))
      let difference = try handler.play(exchange)
      #expect(difference == nil, "as a program: \(difference!)\n\(handler.standardError)")
      if case .string(let status)? = info["exit-status"] {
        #expect(handler.waitForExit() == status, "\(handler.standardError)")
      }
    }
    if transports.contains("in-process") {
      // M5a: the kit's HandlerServer serving the same types directly (D5), with a peer
      // that answers the handler's own requests from the exchange.
      var exchanged = InProcessExchange(program: TestHandlerProgram.self)
      if testcore {
        let set = (module == "rosetta" ? Rosetta.source : Testcore.source).handlerSet
        exchanged = InProcessExchange(
          server: set.server,
          host: try CoreHandlerSession(
            set: set, implementation: .core(set), sandbox: nil, environment: [:], log: { _ in },
            output: nil, temporaryRoot: work.appending(path: "temp")))
      }
      let difference = try await exchanged.play(exchange)
      #expect(difference == nil, "in-process: \(difference!)")
    }
  }
}

/// Plays an exchange with `HandlerServer` in-process, as `HandlerDriver.play` does with
/// a program: `hello` given to its handshake, requests to it, the handler's own requests
/// matched against the exchange's `←` lines and answered from its `→` lines.
struct InProcessExchange {
  let server: HandlerServer
  /// What runs a core module's work's programs, when it serves one.
  var host: (any CoreWorkHost)?

  init(program: any WrappaHandlerProgram.Type) {
    server = HandlerServer(program: program)
  }

  init(server: HandlerServer, host: any CoreWorkHost) {
    self.server = server
    self.host = host
  }

  func play(_ exchange: [WrappaTestSupport.JSONValue]) async throws -> String? {
    // M5a: a server and a peer whose sent messages come back as lines, so the exchange
    // reads the same as over descriptor 3.
    let channel = InProcessChannel(server: server, host: host)
    var captures: [String: WrappaTestSupport.JSONValue] = [:]
    for (index, line) in exchange.enumerated() {
      if let message = line["→"] {
        try await channel.send(Exchange.replacingRefs(message, captures))
      } else if let pattern = line["←"] {
        guard let message = try await channel.receive() else {
          return "line \(index + 1): nothing more came; expected \(pattern)"
        }
        let expected = Exchange.capturing(pattern, from: message, into: &captures)
        if let difference = JSONSubset.difference(
          expected: Exchange.replacingRefs(expected, captures), actual: message)
        {
          return "line \(index + 1): \(difference); got \(message)"
        }
      } else if line["→end"] != nil {
        await channel.close()
      }
    }
    return nil
  }
}

extension WrappaTestSupport.JSONValue {
  var stringValue: String? { if case .string(let text) = self { text } else { nil } }
  var numberValue: Double? { if case .number(let number) = self { number } else { nil } }
  var strings: [String] {
    if case .array(let items) = self { items.compactMap(\.stringValue) } else { [] }
  }
}

extension String {
  fileprivate func trimmingSuffix(_ suffix: String) -> String {
    hasSuffix(suffix) && count > suffix.count ? String(dropLast(suffix.count)) : self
  }
}
