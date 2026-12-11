import Foundation
import WineHostKit
import WineHostProtocol

/// A stand-in for Wine's Mac driver in host mode: it looks the host's service up, sends
/// `hello` with its own receive port, and then speaks the protocol's structs over Mach, as
/// `winemac.drv` does. Running in the test's own process, its executable is the test
/// runner's, so a service given the runner's folder as Wine's takes it.
final class FakeDriver: @unchecked Sendable {
  /// Its receive port, which the host sends to.
  let port: mach_port_t
  /// The host's port for this connection, from `hello_reply`.
  private(set) var host = mach_port_t(MACH_PORT_NULL)
  private var closed = false

  struct Received {
    var info: wmh_received
    var payload: Data

    var kind: UInt32 { info.kind }
    var serial: UInt32 { info.serial }

    func load<T: BitwiseCopyable>(_: T.Type, at offset: Int = 0) -> T {
      payload.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self) }
    }
  }

  init() {
    var port = mach_port_t(MACH_PORT_NULL)
    precondition(wmh_port_make(&port) == KERN_SUCCESS)
    self.port = port
  }

  deinit { close() }

  /// The folder the test runner's executable is in: Wine's, for a service that should take
  /// this driver.
  static var runnerFolder: URL {
    var path = [CChar](repeating: 0, count: 4096)
    _ = wmh_own_process_path(&path, UInt32(path.count))
    let bytes = path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
    return URL(fileURLWithPath: String(decoding: bytes, as: UTF8.self)).deletingLastPathComponent()
  }

  /// Sends `hello` to the service and waits for its reply.
  func hello(
    service: String, version: UInt32 = WMH_PROTOCOL_VERSION,
    features: UInt32 = WineHostService.allFeatures, exe: String = "Game.exe",
    pid: pid_t = getpid()
  ) async throws -> wmh_hello_reply {
    try sendHello(service: service, version: version, features: features, exe: exe, pid: pid)
    guard let reply = await receive(), reply.kind == UInt32(WMH_KIND_HELLO_REPLY) else {
      throw Failure("no hello_reply")
    }
    host = reply.info.port
    return reply.load(wmh_hello_reply.self)
  }

  /// Sends `hello` to the service, not waiting for its reply.
  func sendHello(
    service: String, version: UInt32 = WMH_PROTOCOL_VERSION,
    features: UInt32 = WineHostService.allFeatures, exe: String = "Game.exe",
    pid: pid_t = getpid()
  ) throws {
    var looked = mach_port_t(MACH_PORT_NULL)
    guard wmh_look_up(service, &looked) == KERN_SUCCESS else { throw Failure("no service") }
    defer { wmh_port_release(looked) }
    var hello = wmh_hello()
    hello.protocol_version = version
    hello.features = features
    hello.pid = pid
    withUnsafeMutableBytes(of: &hello.exe_name) { bytes in
      for (index, byte) in exe.utf8.prefix(Int(WMH_EXE_NAME_MAX) - 1).enumerated() {
        bytes[index] = byte
      }
    }
    let sent = withUnsafeBytes(of: hello) {
      wmh_send(
        looked, UInt32(WMH_KIND_HELLO), 0, $0.baseAddress, UInt32($0.count), port,
        mach_msg_type_name_t(MACH_MSG_TYPE_MAKE_SEND), 1000)
    }
    guard sent == KERN_SUCCESS else { throw Failure("hello not sent: \(sent)") }
  }

  /// Sends one message to the host's connection port.
  @discardableResult
  func send<T>(
    _ kind: Int, _ value: T, serial: UInt32 = 0, port: mach_port_t = mach_port_t(MACH_PORT_NULL)
  ) -> kern_return_t {
    withUnsafeBytes(of: value) {
      wmh_send(
        host, UInt32(kind), serial, $0.baseAddress, UInt32($0.count), port,
        mach_msg_type_name_t(MACH_MSG_TYPE_COPY_SEND), 1000)
    }
  }

  /// Sends a message with no payload.
  @discardableResult
  func send(_ kind: Int, serial: UInt32 = 0) -> kern_return_t {
    wmh_send(
      host, UInt32(kind), serial, nil, 0, mach_port_t(MACH_PORT_NULL),
      mach_msg_type_name_t(MACH_MSG_TYPE_COPY_SEND), 1000)
  }

  /// The next message the host sent, waiting up to `limit` without blocking the main
  /// actor (the host answers calls from it).
  func receive(within limit: Duration = .seconds(5)) async -> Received? {
    let deadline = ContinuousClock.now + limit
    var buffer = [UInt8](repeating: 0, count: Int(WMH_PAYLOAD_MAX))
    while ContinuousClock.now < deadline {
      var info = wmh_received()
      let result = wmh_receive(
        port, mach_port_t(MACH_PORT_NULL), 0, &buffer, UInt32(buffer.count), &info)
      if result == KERN_SUCCESS, info.is_protocol != 0 {
        let size = min(Int(info.payload_size), buffer.count)
        return Received(info: info, payload: Data(buffer.prefix(size)))
      }
      try? await Task.sleep(for: .milliseconds(5))
    }
    return nil
  }

  /// The next message the host sent that `matches`, passing over the rest, waiting up to
  /// `limit` without blocking the main actor.
  func receive(
    within limit: Duration = .seconds(5), where matches: @Sendable (Received) -> Bool
  ) async -> Received? {
    let deadline = ContinuousClock.now + limit
    while ContinuousClock.now < deadline {
      guard let received = await receive(within: deadline - ContinuousClock.now) else { break }
      if matches(received) { return received }
    }
    return nil
  }

  /// The next event of `type` the host sent, passing over the rest.
  func event(_ type: Int, within limit: Duration = .seconds(5)) async -> Received? {
    await receive(within: limit) {
      $0.kind == UInt32(WMH_KIND_EVENT) && $0.load(wmh_event.self).type == UInt32(type)
    }
  }

  /// The next message that `matches`, blocking this thread up to `limit` milliseconds: for
  /// a thread of its own answering while the main thread waits.
  func receiveBlocking(
    within limit: UInt32 = 5000, where matches: (Received) -> Bool
  ) -> Received? {
    let deadline = ContinuousClock.now + .milliseconds(Int(limit))
    var buffer = [UInt8](repeating: 0, count: Int(WMH_PAYLOAD_MAX))
    while ContinuousClock.now < deadline {
      var info = wmh_received()
      let result = wmh_receive(
        port, mach_port_t(MACH_PORT_NULL), 20, &buffer, UInt32(buffer.count), &info)
      guard result == KERN_SUCCESS, info.is_protocol != 0 else { continue }
      let received = Received(
        info: info, payload: Data(buffer.prefix(min(Int(info.payload_size), buffer.count))))
      if matches(received) { return received }
    }
    return nil
  }

  /// Goes, as a Wine process exiting does: its receive port destroyed.
  func close() {
    guard !closed else { return }
    closed = true
    wmh_port_destroy(port)
    wmh_port_release(host)
  }

  struct Failure: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
  }
}

/// A host that records what the service hands it, answering calls with `answer`.
@MainActor
final class RecordingHost: WineHostDelegate {
  var connections: [WineHostConnection] = []
  var messages: [WineDriverMessage] = []
  var disconnections: [WineHostConnection] = []
  var answer: (WineDriverMessage) -> WineHostReply? = { _ in nil }

  func connected(_ connection: WineHostConnection) { connections.append(connection) }

  func received(_ message: WineDriverMessage, from connection: WineHostConnection)
    -> WineHostReply?
  {
    messages.append(message)
    return answer(message)
  }

  func disconnected(_ connection: WineHostConnection) { disconnections.append(connection) }

  /// Waits, with the main actor free, until `condition` holds or `limit` passes.
  func until(within limit: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + limit
    while !condition() {
      if ContinuousClock.now >= deadline { return false }
      try? await Task.sleep(for: .milliseconds(5))
    }
    return true
  }
}

/// A service name no other test uses.
func uniqueServiceName() -> String {
  "wine-host-tests.\(getpid()).\(UUID().uuidString)"
}
