import Foundation
import Testing
import WineHostProtocol
import WrappaTestSupport

/// `wine-host-test-driver`, Wine's Mac driver played in a process of its own: what the host
/// is left holding shows only across two rights spaces. Commands go to its input a line at
/// a time, and each is answered with a line (Tests/WineHostTestDriver/main.c).
final class OutsideDriver: @unchecked Sendable {
  let process = Process()
  private let input = Pipe()
  private let output = Pipe()
  private let lock = NSLock()
  private var lines: [String] = []
  private var partial = Data()

  /// The program, built beside the test bundles.
  static func program() throws -> URL {
    try testHelper().deletingLastPathComponent().appending(path: "wine-host-test-driver")
  }

  /// The folder it's in: Wine's, for a service that should take it.
  static func folder() throws -> URL { try program().deletingLastPathComponent() }

  /// Starts it against `service`; `forgingServiceNotice` names a right the test holds, for
  /// a forged dead-name notice sent to the service before its hello.
  init(service: String, forgingServiceNotice victim: mach_port_t? = nil) throws {
    process.executableURL = try Self.program()
    process.arguments = [service] + (victim.map { ["--forge-service", String($0)] } ?? [])
    process.standardInput = input
    process.standardOutput = output
    output.fileHandleForReading.readabilityHandler = { [weak self] handle in
      self?.take(handle.availableData)
    }
    try process.run()
  }

  /// Its input closed, which ends it: one the test didn't finish isn't waited for.
  deinit { try? input.fileHandleForWriting.close() }

  private func take(_ data: Data) {
    lock.withLock {
      partial.append(data)
      while let end = partial.firstIndex(of: UInt8(ascii: "\n")) {
        lines.append(String(decoding: partial[partial.startIndex..<end], as: UTF8.self))
        partial.removeSubrange(partial.startIndex...end)
      }
    }
  }

  /// The next line it printed, waiting up to `limit` without blocking the main actor. The
  /// limit is only a backstop: the driver is freshly built, and macOS's first-run check of
  /// it can take many seconds on a loaded Mac.
  func line(within limit: Duration = .seconds(60)) async -> String? {
    let deadline = ContinuousClock.now + limit
    while ContinuousClock.now < deadline {
      if let line = lock.withLock({ lines.isEmpty ? nil : lines.removeFirst() }) { return line }
      try? await Task.sleep(for: .milliseconds(5))
    }
    return nil
  }

  /// Sends a command and waits for its answer.
  func ask(_ command: String) async -> String? {
    input.fileHandleForWriting.write(Data((command + "\n").utf8))
    return await line()
  }

  /// Ends it, as a Wine process exiting does: its input closed, then waited for.
  func finish() async {
    guard process.isRunning else { return }
    try? input.fileHandleForWriting.close()
    if await waitForExit(process, timeout: .seconds(60)) == nil {
      Issue.record("the driver didn't exit once its input was closed")
    }
  }
}

/// The user references a right has in this process, 0 when it has none.
func sendReferences(_ name: mach_port_t) -> mach_port_urefs_t {
  var references: mach_port_urefs_t = 0
  guard
    mach_port_get_refs(mach_task_self_, name, MACH_PORT_RIGHT_SEND, &references)
      == KERN_SUCCESS
  else { return 0 }
  return references
}
