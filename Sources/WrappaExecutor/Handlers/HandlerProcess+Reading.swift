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
  func outputLine(_ line: String, stream: OutputStream = .stderr) {
    let output = lock.withLock {
      lines.append(line)
      if lines.count > Self.lastLineCount { lines.removeFirst(lines.count - Self.lastLineCount) }
      return self.output
    }
    if let output {
      output(stream, line)
    } else {
      log(line)
    }
  }

  /// A line it sent on descriptor 3. One wrappa doesn't understand, or at the wrong time,
  /// breaks the protocol:
  /// docs/extensions/extension-protocol.md § "Requests and responses"
  ///
  /// `unwritten` holds the handler's own requests whose responses weren't yet being
  /// written when the bytes holding this line were read, by their keys; a request in the
  /// line is added. A response to wrappa's request is sent with them unanswered.
  func protocolLine(_ line: String, unwritten: inout [Int: String]) {
    guard lock.withLock({ broken == nil }) else { return }
    let message: HandlerMessage
    do {
      message = try HandlerMessage(line: line)
    } catch {
      breakProtocol("sent \(error)")
      return
    }
    switch message {
    case .hello(let reply):
      let waiter: CheckedContinuation<HandlerMessage.Hello, any Error>? = lock.withLock {
        guard case .waiting(let continuation) = hello else { return nil }
        hello = .done
        return continuation
      }
      guard let waiter else {
        breakProtocol("sent a hello when it wasn't greeted: \(Self.shown(line))")
        return
      }
      waiter.resume(returning: reply)
    case .response(let response):
      let waiting = lock.withLock { pending[response.id].map { $0.outcome == nil } ?? false }
      let unanswered = unwritten.sorted { $0.key < $1.key }.map(\.value)
      guard waiting else {
        breakProtocol(
          "answered a request wrappa didn't send, \(Self.shown(response.id)): \(Self.shown(line))")
        return
      }
      resolve(
        response.id,
        with: .success(
          HandlerAnswer(
            response: HandlerMessage.response(response).json, lastLines: lastLines,
            unansweredWhenRead: unanswered)))
    case .request(let request):
      guard let responder = lock.withLock({ responder }) else {
        breakProtocol(
          "sent a request of its own, \(Self.shown(request.action)), while it was only asked: "
            + Self.shown(line))
        return
      }
      // Kept until its response is about to be written, so one still being answered when
      // the handler answers wrappa's request can be found, cancelled and waited for.
      let key = lock.withLock {
        let key = nextAnswering
        nextAnswering += 1
        let task = Task { await answer(request, with: responder, key: key) }
        answering[key] = (request.action, task)
        return key
      }
      unwritten[key] = request.action
    }
  }

  /// Answers one of the handler's own requests. Cancelled, it isn't answered: its
  /// process is being ended, or its step is done with.
  private func answer(_ request: HandlerRequest, with responder: any HandlerResponder, key: Int)
    async
  {
    let response: HandlerResponse
    do {
      response = HandlerResponse(id: request.id, properties: try await responder.answer(request))
    } catch {
      response = .error(request.id, "\(error)")
    }
    if Task.isCancelled {
      lock.withLock { answering[key] = nil }
      return
    }
    // Still unanswered until its response is about to be written: an answer the handler
    // sends before then was sent without it.
    let line = HandlerMessage.response(response).line
    writer.async { [self] in
      lock.withLock { answering[key] = nil }
      _ = try? write(line, marking: nil)
    }
  }

  /// Cancels every one of the handler's own requests still being answered, and waits
  /// until each has ended, so nothing it asked for goes on once its step is done with
  /// (docs/extensions/extension-protocol.md § "The handler's requests").
  package func cancelAnswering() async {
    let tasks = lock.withLock { answering.values.map(\.task) }
    for task in tasks { task.cancel() }
    for task in tasks { await task.value }
  }

  /// It broke the protocol: whatever waits for it fails, naming what it did, and it's
  /// sent nothing more.
  func breakProtocol(_ what: String) {
    let failure = HandlerProtocolError(failure(what).message)
    lock.withLock {
      broken = failure
      responder = nil
    }
    failPending(unwritten: failure) { _ in failure }
    failHello(failure)
  }

  /// Its end of descriptor 3 closed (or wrappa's did): nothing more can be sent, and a
  /// request not yet written goes to another process. One it was sent is failed when it
  /// exits, or by `unansweredAfterClose` if it doesn't soon.
  func channelClosed() {
    lock.withLock { peerClosed = true }
    closeSocket()
    failPending(unwritten: HandlerNotRunning(), written: nil)
  }

  /// It closed its end with a request unanswered, and hasn't exited since.
  func unansweredAfterClose() {
    failPending { action in
      self.failure("closed descriptor 3 with its \(action) request unanswered")
    }
  }

  /// It exited: whatever waits for it fails, with what it wrote.
  func exited(_ exit: HandlerExit) {
    lock.withLock {
      exitedWith = exit
      responder = nil
    }
    exitEvent.signal()
    failPending { action in
      self.failure("exited (\(exit)) with its \(action) request unanswered")
    }
    failHello(failure("exited (\(exit)) before it answered hello"))
  }

  /// It's reaped, and what's left of its session ended: done with.
  func finish() {
    lock.withLock { finishedWith = exitedWith }
    try? FileManager.default.removeItem(at: temporary)
    finishEvent.signal()
  }

  /// A line as a message shows it: its first 200 characters.
  static func shown(_ line: String) -> String {
    let head = line.prefix(201)
    return head.count > 200 ? String(head.prefix(200)) + "…" : line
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
  /// When the socket reached its end while the process ran on, and whether what it left
  /// unanswered has been failed since.
  var closedAt: ContinuousClock.Instant?
  var closeReported = false

  /// How long a process that closed its end has to exit before a request it was sent is
  /// failed for being unanswered.
  static let exitAfterClose: Duration = .seconds(2)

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
      var wait: timespec?
      if let closedAt, !closeReported {
        let left = closedAt + Self.exitAfterClose - ContinuousClock.now
        if left <= .zero {
          process.unansweredAfterClose()
          closeReported = true
        } else {
          wait = timespec(
            tv_sec: Int(left.components.seconds),
            tv_nsec: Int(left.components.attoseconds / 1_000_000_000))
        }
      }
      let count =
        wait.map { limit in
          withUnsafePointer(to: limit) {
            kevent(queue, nil, 0, &events, Int32(events.count), $0)
          }
        } ?? kevent(queue, nil, 0, &events, Int32(events.count), nil)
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
    // Its status is read without reaping it, so its pid, its session's id, stays its own
    // while what's left of its session is ended
    // (docs/extensions/extension-protocol.md § "Processes" - the signals go to the
    // process's session, so what it started ends with it).
    process.exited(Self.status(of: process.pid))
    process.endSession()
    process.reap()
    process.finish()
  }

  /// A process's exit, left to be reaped.
  private static func status(of pid: pid_t) -> HandlerExit {
    var info = siginfo_t()
    while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) == -1 && errno == EINTR {}
    switch info.si_code {
    case CLD_KILLED, CLD_DUMPED: return .signalled(info.si_status)
    default: return .exited(info.si_status)
    }
  }

  /// Reads both pipes until they're empty.
  private mutating func drainOutput() {
    for line in Self.drain(&output, into: &outputLines) {
      process.outputLine(line, stream: .stdout)
    }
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

  /// Reads the socket until it's empty, handing on each line. At its end, it's taken out
  /// of the `kqueue` and closed, as a socket at its end is always readable.
  private mutating func drainSocket() {
    guard socketOpen else { return }
    var chunk = [UInt8](repeating: 0, count: 65536)
    while true {
      // docs/extensions/extension-protocol.md § "The handler's requests" - whether a
      // response was sent with one of its own requests unanswered is decided by what
      // wrappa hadn't begun to write before reading it, not by how soon it's answered.
      var unwritten = process.lock.withLock {
        process.answering.mapValues(\.action)
      }
      let (count, error, descriptor) = process.socketLock.withLock {
        () -> (Int, Int32, Int32) in
        guard process.socket >= 0 else { return (0, 0, -1) }
        let count = read(process.socket, &chunk, chunk.count)
        return (count, errno, process.socket)
      }
      if count > 0 {
        do {
          for line in try protocolLines.append(Array(chunk[..<count])) {
            process.protocolLine(line, unwritten: &unwritten)
          }
        } catch {
          process.breakProtocol("sent \(error)")
          endOfSocket(descriptor)
          return
        }
        continue
      }
      if count < 0 && (error == EINTR) { continue }
      if count < 0 && error == EAGAIN { return }
      // Its end closed, or ours: nothing more comes on it.
      endOfSocket(descriptor)
      return
    }
  }

  private mutating func endOfSocket(_ descriptor: Int32) {
    socketOpen = false
    if descriptor >= 0 {
      var change = KEvent(
        ident: UInt(descriptor), filter: Int16(EVFILT_READ), flags: UInt16(EV_DELETE),
        fflags: 0, data: 0, udata: nil)
      var none = KEvent()
      _ = kevent(queue, &change, 1, &none, 0, nil)
    }
    process.channelClosed()
    if !exited { closedAt = .now }
  }

  /// A last line with no line break, once nothing more comes.
  private mutating func flush() {
    for line in outputLines.finish() { process.outputLine(line, stream: .stdout) }
    for line in errorLines.finish() { process.outputLine(line) }
    for descriptor in [output, errors] where descriptor >= 0 { close(descriptor) }
  }

  private static func event(_ descriptor: Int32, filter: Int32) -> KEvent {
    KEvent(
      ident: UInt(descriptor), filter: Int16(filter), flags: UInt16(EV_ADD), fflags: 0, data: 0,
      udata: nil)
  }
}

/// Splits output into lines, as UTF-8, lossily. A line longer than `limit` bytes is cut
/// into pieces of that length, each marked, so a handler writing without line breaks
/// can't grow it without bound.
struct LineSplitter {
  static let limit = 65536
  static let cutMarker = " [cut at 64 KiB]"
  var buffer: [UInt8] = []
  /// How far `buffer` is known to hold no line break.
  var scanned = 0

  mutating func append(_ bytes: ArraySlice<UInt8>) -> [String] {
    buffer.append(contentsOf: bytes)
    var lines: [String] = []
    var start = 0
    while true {
      let end = min(buffer.count, start + Self.limit)
      if let newline = buffer[max(scanned, start)..<end].firstIndex(of: UInt8(ascii: "\n")) {
        lines.append(String(decoding: buffer[start..<newline], as: UTF8.self))
        start = newline + 1
      } else if end - start >= Self.limit {
        lines.append(String(decoding: buffer[start..<end], as: UTF8.self) + Self.cutMarker)
        start = end
      } else {
        scanned = end
        break
      }
    }
    buffer.removeFirst(start)
    scanned -= start
    return lines
  }

  mutating func finish() -> [String] {
    defer {
      buffer = []
      scanned = 0
    }
    return buffer.isEmpty ? [] : [String(decoding: buffer, as: UTF8.self)]
  }
}

/// The `kevent` structure, as against the function.
private typealias KEvent = Darwin.kevent
