import Foundation

/// The handler's end of one conversation with wrappa, in lines: what the kit's `main`
/// drives over descriptor 3, and what drives a server in-process, so both say the same
/// (docs/implementation-notes.md § "Code instructions" - two transports, one protocol
/// type).
///
/// Lines from wrappa are given to ``receive(_:)``: `hello` is answered at once; a request
/// is answered on a task of its own, as answering may need responses to the handler's own
/// requests, which come as later lines. Lines to wrappa go to `send`.
package final class HandlerConnection: @unchecked Sendable {
  private let server: HandlerServer
  private let send: @Sendable (String) -> Void
  private let lock = NSLock()
  private var waiting: [String: CheckedContinuation<HandlerResponse, any Error>] = [:]
  private var nextID = 1
  private var ended = false
  /// What runs a core module's work's programs, when it serves one in-process
  /// (docs/isolation.md § "Executable handlers' sandbox").
  private let host: (any CoreWorkHost)?

  package init(
    server: HandlerServer, host: (any CoreWorkHost)? = nil,
    send: @escaping @Sendable (String) -> Void
  ) {
    self.server = server
    self.host = host
    self.send = send
  }

  /// A line from wrappa. One that isn't a message is written to standard error, as the
  /// handler's log, and otherwise ignored.
  package func receive(_ line: String) {
    let message: HandlerMessage
    do {
      message = try HandlerMessage(line: line)
    } catch {
      log("wrappa-extension: \(error)")
      return
    }
    switch message {
    case .hello(.offer(let offered)):
      send(HandlerMessage.hello(server.hello(offered: offered)).line)
    case .hello:
      log("wrappa-extension: a hello that isn't an offer: \(HandlerMessage.shown(line))")
    case .request(let request):
      let server = server
      let peer: any HandlerPeer =
        host.map { HostedPeer(connection: self, host: $0) } ?? Peer(connection: self)
      Task {
        let response = await server.answer(request, peer: peer)
        self.send(HandlerMessage.response(response).line)
        server.didSend(responseTo: response.id)
      }
    case .response(let response):
      let continuation = lock.withLock { waiting.removeValue(forKey: response.id) }
      guard let continuation else {
        log(
          "wrappa-extension: a response to no request of the handler's: \(HandlerMessage.shown(line))"
        )
        return
      }
      continuation.resume(returning: response)
    }
  }

  /// wrappa closed its end: whatever waits for an answer gets none.
  package func end() {
    let all = lock.withLock {
      ended = true
      defer { waiting = [:] }
      return waiting.values
    }
    for continuation in all {
      continuation.resume(throwing: Refusal("wrappa closed its end of the protocol"))
    }
  }

  /// Sends one of the handler's own requests, and waits for wrappa's response.
  fileprivate func request(_ action: String, _ properties: [String: JSONValue]) async throws
    -> HandlerResponse
  {
    try await withCheckedThrowingContinuation { continuation in
      let id: String? = lock.withLock {
        guard !ended else { return nil }
        defer { nextID += 1 }
        let id = "h\(nextID)"
        waiting[id] = continuation
        return id
      }
      guard let id else {
        continuation.resume(throwing: Refusal("wrappa closed its end of the protocol"))
        return
      }
      send(
        HandlerMessage.request(
          HandlerRequest(
            id: id, provider: nil, action: action, phase: nil, name: nil,
            properties: properties)
        ).line)
    }
  }

  private func log(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
  }

  /// The handler's requests, through this connection, for a core module's work.
  private struct HostedPeer: HostingPeer {
    let connection: HandlerConnection
    let host: any CoreWorkHost

    func request(_ action: String, _ properties: [String: JSONValue]) async throws
      -> [String: JSONValue]
    {
      try await Peer(connection: connection).request(action, properties)
    }
  }

  /// The handler's requests, through this connection.
  private struct Peer: HandlerPeer {
    let connection: HandlerConnection

    func request(_ action: String, _ properties: [String: JSONValue]) async throws
      -> [String: JSONValue]
    {
      let response = try await connection.request(action, properties)
      if let error = response.error, action != "call" {
        throw Refusal("wrappa refused \(action): \(error)")
      }
      return response.properties
    }
  }
}

/// The kit's `main`: serves over the protocol's descriptor, `WRAPPA_PROTOCOL_FD` (3),
/// until wrappa closes it, then exits (docs/extensions/extension-protocol.md
/// § "Processes").
package enum HandlerMain {
  package static func serve(_ server: HandlerServer) async -> Never {
    let descriptor =
      ProcessInfo.processInfo.environment["WRAPPA_PROTOCOL_FD"].flatMap(Int32.init) ?? 3
    // What the handler starts doesn't inherit it
    // (docs/extensions/extension-protocol.md § "Messages").
    _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
    let writing = NSLock()
    let connection = HandlerConnection(server: server) { line in
      writing.withLock { writeAll(descriptor, Array((line + "\n").utf8)) }
    }
    let lines = AsyncStream<String> { continuation in
      Thread.detachNewThread {
        readLines(descriptor) { continuation.yield($0) }
        continuation.finish()
      }
    }
    for await line in lines {
      connection.receive(line)
    }
    connection.end()
    exit(0)
  }

  /// Reads lines until the end, or a line too long, which ends it too.
  private static func readLines(_ descriptor: Int32, _ each: (String) -> Void) {
    var reader = LineReader()
    var chunk = [UInt8](repeating: 0, count: 65536)
    while true {
      let count = read(descriptor, &chunk, chunk.count)
      if count < 0 && errno == EINTR { continue }
      guard count > 0 else { return }
      do {
        for line in try reader.append(Array(chunk[..<count])) { each(line) }
      } catch {
        FileHandle.standardError.write(Data("wrappa-extension: \(error)\n".utf8))
        return
      }
    }
  }

  private static func writeAll(_ descriptor: Int32, _ bytes: [UInt8]) {
    var written = 0
    while written < bytes.count {
      let count = bytes[written...].withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
      if count < 0 {
        if errno == EINTR { continue }
        return
      }
      written += count
    }
  }
}
