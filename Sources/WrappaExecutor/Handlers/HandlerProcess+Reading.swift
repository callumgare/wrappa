import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

extension HandlerProcess {
  /// Starts its reader thread: one for each process
  /// (docs/implementation-notes.md § "A handler's socket").
  func startReading(output: Int32, errors: Int32) {
    Thread.detachNewThread { [self] in
      var reader = Reader(process: self, output: output, errors: errors)
      reader.run()
    }
  }

  /// A line it wrote to its standard output or error: logged, and kept among its last.
  func outputLine(_ line: String) {
    lock.withLock {
      lines.append(line)
      if lines.count > Self.lastLineCount { lines.removeFirst(lines.count - Self.lastLineCount) }
    }
    log(line)
  }

  /// A line it sent on descriptor 3. One wrappa doesn't understand, or at the wrong time,
  /// breaks the protocol:
  /// docs/extensions/extension-protocol.md § "Requests and responses"
  func protocolLine(_ line: String) {
    guard lock.withLock({ broken == nil }) else { return }
    let message: HandlerMessage
    do {
      message = try HandlerMessage(line: line)
    } catch {
      breakProtocol("sent \(error)")
      return
    }
    switch message {
    case .hello(let hello):
      let waiter = lock.withLock {
        defer { helloWaiter = nil }
        return helloWaiter
      }
      guard let waiter else {
        breakProtocol("sent a hello when it wasn't greeted: \(line)")
        return
      }
      waiter.resume(returning: hello)
    case .response(let response):
      guard lock.withLock({ pending[response.id] != nil }) else {
        breakProtocol(
          "answered a request wrappa didn't send, \(response.id): \(Self.shown(line))")
        return
      }
      resolve(
        response.id,
        with: .success(
          HandlerAnswer(response: HandlerMessage.response(response).json, lastLines: lastLines)))
    case .request(let request):
      guard let responder = lock.withLock({ responder }) else {
        breakProtocol(
          "sent a request of its own, \(request.action), while it was only asked: "
            + Self.shown(line))
        return
      }
      Task { await answer(request, with: responder) }
    }
  }

  /// Answers one of the handler's own requests.
  private func answer(_ request: HandlerRequest, with responder: any HandlerResponder) async {
    let response: HandlerResponse
    do {
      response = HandlerResponse(id: request.id, properties: try await responder.answer(request))
    } catch {
      response = .error(request.id, "\(error)")
    }
    try? write(HandlerMessage.response(response).line)
  }

  /// It broke the protocol: whatever waits for it fails, naming what it did, and it's
  /// sent nothing more.
  func breakProtocol(_ what: String) {
    let failure = HandlerProtocolError(failure(what).message)
    let (waiting, hello) = lock.withLock {
      broken = failure
      defer {
        pending = [:]
        helloWaiter = nil
        responder = nil
      }
      return (pending.values.map(\.continuation), helloWaiter)
    }
    for continuation in waiting { continuation.resume(throwing: failure) }
    hello?.resume(throwing: failure)
  }

  /// It exited: whatever waits for it fails, with what it wrote.
  func exited(_ exit: HandlerExit) {
    let (waiting, hello) = lock.withLock {
      exitedWith = exit
      defer {
        pending = [:]
        helloWaiter = nil
        responder = nil
      }
      return (pending.values.map { ($0.action, $0.continuation) }, helloWaiter)
    }
    for (action, continuation) in waiting {
      continuation.resume(
        throwing: failure("exited (\(exit)) with its \(action) request unanswered"))
    }
    hello?.resume(throwing: failure("exited (\(exit)) before it answered hello"))
    try? FileManager.default.removeItem(at: temporary)
  }

  static func shown(_ line: String) -> String {
    line.count > 300 ? String(line.prefix(300)) + "…" : line
  }
}

/// The reader thread's state: a `kqueue` watching the socket, the output pipes and the
/// process's exit.
private struct Reader {
  let process: HandlerProcess
  let queue: Int32
  var output: Int32
  var errors: Int32
  var outputLines = LineSplitter()
  var errorLines = LineSplitter()
  var protocolLines = WrappaExtensionKit.LineReader()
  var socketOpen = true
  var exited = false

  init(process: HandlerProcess, output: Int32, errors: Int32) {
    self.process = process
    self.output = output
    self.errors = errors
    queue = kqueue()
  }

  mutating func run() {
    let socket = process.socketLock.withLock { process.socket }
    var changes = [
      Self.event(socket, filter: EVFILT_READ), Self.event(output, filter: EVFILT_READ),
      Self.event(errors, filter: EVFILT_READ),
      KEvent(
        ident: UInt(process.pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD),
        fflags: NOTE_EXIT, data: 0, udata: nil),
    ]
    var none = KEvent()
    for index in changes.indices {
      // A process that's gone already can't be watched: it's exited.
      if kevent(queue, &changes[index], 1, &none, 0, nil) != 0
        && changes[index].filter == Int16(EVFILT_PROC)
      {
        exited = true
      }
    }
    var events = [KEvent](repeating: KEvent(), count: 8)
    while !exited {
      let count = kevent(queue, nil, 0, &events, Int32(events.count), nil)
      if count < 0 && errno != EINTR { break }
      for event in events.prefix(Int(max(count, 0))) where event.filter == Int16(EVFILT_PROC) {
        exited = true
      }
      drainOutput()
      drainSocket()
    }
    // What it wrote before it exited is read; anything later isn't waited for.
    drainOutput()
    drainSocket()
    process.closeSocket()
    flush()
    close(queue)
    var status: Int32 = 0
    while waitpid(process.pid, &status, 0) == -1 && errno == EINTR {}
    let signal = status & 0x7f
    process.exited(signal == 0 ? .exited((status >> 8) & 0xff) : .signalled(signal))
  }

  /// Reads both pipes until they're empty.
  private mutating func drainOutput() {
    for line in Self.drain(&output, into: &outputLines) { process.outputLine(line) }
    for line in Self.drain(&errors, into: &errorLines) { process.outputLine(line) }
  }

  /// Reads a pipe until it's empty, closing it at its end.
  private static func drain(_ descriptor: inout Int32, into splitter: inout LineSplitter)
    -> [String]
  {
    guard descriptor >= 0 else { return [] }
    var lines: [String] = []
    var chunk = [UInt8](repeating: 0, count: 65536)
    while true {
      let count = read(descriptor, &chunk, chunk.count)
      if count > 0 {
        lines += splitter.append(chunk[..<count])
        continue
      }
      if count < 0 && errno == EINTR { continue }
      if count == 0 {
        close(descriptor)
        descriptor = -1
        lines += splitter.finish()
      }
      return lines
    }
  }

  /// Reads the socket until it's empty, handing on each line.
  private mutating func drainSocket() {
    guard socketOpen else { return }
    var chunk = [UInt8](repeating: 0, count: 65536)
    while true {
      let (count, error) = process.socketLock.withLock { () -> (Int, Int32) in
        guard process.socket >= 0 else { return (0, 0) }
        let count = read(process.socket, &chunk, chunk.count)
        return (count, errno)
      }
      if count > 0 {
        do {
          for line in try protocolLines.append(Array(chunk[..<count])) {
            process.protocolLine(line)
          }
        } catch {
          process.breakProtocol("sent \(error)")
          socketOpen = false
          return
        }
        continue
      }
      if count < 0 && (error == EINTR) { continue }
      if count < 0 && error == EAGAIN { return }
      // Its end closed, or ours: nothing more comes on it.
      socketOpen = false
      return
    }
  }

  /// A last line with no line break, once nothing more comes.
  private mutating func flush() {
    for line in outputLines.finish() + errorLines.finish() { process.outputLine(line) }
    for descriptor in [output, errors] where descriptor >= 0 { close(descriptor) }
  }

  private static func event(_ descriptor: Int32, filter: Int32) -> KEvent {
    KEvent(
      ident: UInt(descriptor), filter: Int16(filter), flags: UInt16(EV_ADD), fflags: 0, data: 0,
      udata: nil)
  }
}

/// Splits output into lines, as UTF-8, lossily.
private struct LineSplitter {
  var buffer: [UInt8] = []

  mutating func append(_ bytes: ArraySlice<UInt8>) -> [String] {
    buffer += bytes
    var lines: [String] = []
    while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
      lines.append(String(decoding: buffer[..<newline], as: UTF8.self))
      buffer.removeSubrange(...newline)
    }
    return lines
  }

  mutating func finish() -> [String] {
    defer { buffer = [] }
    return buffer.isEmpty ? [] : [String(decoding: buffer, as: UTF8.self)]
  }
}

/// The `kevent` structure, as against the function.
private typealias KEvent = Darwin.kevent
