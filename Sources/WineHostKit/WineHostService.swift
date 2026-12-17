import Darwin
import Foundation
import WineHostProtocol
import WineKit

/// What the service hands the host: each connection, each message in order, on the main
/// actor.
///
/// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "A program's windows in the app's own"
@MainActor
public protocol WineHostDelegate: AnyObject {
  /// A Wine process connected and was taken.
  func connected(_ connection: WineHostConnection)
  /// A message from a connection. For a call, what to answer: nil answers it unsupported,
  /// and the driver uses its fallback.
  func received(_ message: WineDriverMessage, from connection: WineHostConnection)
    -> WineHostReply?
  /// A connection ended: its process went, or the service stopped or was released. Every
  /// connection delivered to ``connected(_:)`` is delivered here once, after its last
  /// message.
  func disconnected(_ connection: WineHostConnection)
}

/// The Mach service Wine's Mac driver connects to in host mode: checked in under a name
/// given to Wine as `WINEMAC_HOST_SERVICE`, with the app's process id as `WINE_HOST_PID`.
///
/// It takes each process's `hello`, but only from a process of this user's running a binary
/// inside the Wine folder it was given (Wine re-parents its processes to launchd and
/// rewrites their argument area, so neither the parent nor the environment can be checked),
/// gives each a port of its own, hands its messages to the delegate on the main actor in
/// order, answers a call nobody handles as unsupported, and drops a connection when its
/// process goes.
///
/// ```swift
/// let service = try WineHostService(wineFolder: session.installation.wine)
/// service.start(delegate: host)
/// let programs = WinePrograms(session: session, gstreamer: gstreamer).hosted(by: service)
/// ```
///
/// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "A program's windows in the app's own"
public final class WineHostService: @unchecked Sendable {
  /// The service's bootstrap name.
  public let name: String
  /// The Wine whose processes may connect: its folder (`SharedSupport/wine`).
  public let wineFolder: URL
  /// The features the host takes (`WMH_FEATURE_*`); a process gets those it also offers.
  public let features: UInt32
  private let log: @Sendable (String) -> Void
  private let port: mach_port_t
  private let queue = DispatchQueue(label: "WineHostService")
  private var sources: [mach_port_t: DispatchSourceMachReceive] = [:]
  private var connections: [mach_port_t: WineHostConnection] = [:]
  private weak var delegate: (any WineHostDelegate)?
  private var started = false

  /// Every feature of version 1.
  public static let allFeatures =
    UInt32(WMH_FEATURE_GDI_SURFACES) | UInt32(WMH_FEATURE_INPUT) | UInt32(WMH_FEATURE_GL_VIEWS)
    | UInt32(WMH_FEATURE_CURSOR) | UInt32(WMH_FEATURE_VIEW_LAYERS)

  /// What a host takes unless told otherwise: every feature, view layers only where
  /// another process's layer tree can be shown (`CALayerHost`).
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "Metal views" - only where `CALayerHost` exists
  public static var defaultFeatures: UInt32 {
    NSClassFromString("CALayerHost") != nil
      ? allFeatures : allFeatures & ~UInt32(WMH_FEATURE_VIEW_LAYERS)
  }

  /// A name for this app's host: its bundle id, `wine-host` and its process id.
  public static func defaultName() -> String {
    "\(Bundle.main.bundleIdentifier ?? "wine-host").wine-host.\(getpid())"
  }

  /// Checks the service in, not yet receiving. Fails when the name can't be checked in.
  public init(
    name: String = WineHostService.defaultName(), wineFolder: URL,
    features: UInt32 = WineHostService.defaultFeatures,
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) throws {
    var port = mach_port_t(MACH_PORT_NULL)
    let result = wmh_check_in(name, &port)
    guard result == KERN_SUCCESS else {
      throw WineError(
        "the window host couldn't check in the Mach service \(name) (\(result)), so Wine's "
          + "windows would be its own")
    }
    self.name = name
    self.wineFolder = wineFolder.resolvingSymlinksInPath().standardizedFileURL
    self.features = features
    self.log = log
    self.port = port
  }

  /// Released without ``stop()``, the service ends every connection all the same, and the
  /// delegate is told of each (``WineHostDelegate/disconnected(_:)``).
  deinit {
    let delegate = self.delegate
    let ending = Array(connections.values)
    for source in sources.values { source.cancel() }
    if !started { wmh_port_destroy(port) }
    for connection in ending where connection.end() {
      Self.tell(delegate, connection)
    }
  }

  /// Tells `delegate` a connection ended, once the service has gone.
  private static func tell(_ delegate: (any WineHostDelegate)?, _ connection: WineHostConnection) {
    let held = HeldDelegate(value: delegate)
    DispatchQueue.main.async {
      MainActor.assumeIsolated { held.value?.disconnected(connection) }
    }
  }

  /// The delegate, carried to the main queue, where alone it's used.
  private struct HeldDelegate: @unchecked Sendable {
    weak var value: (any WineHostDelegate)?
  }

  /// What a Wine process is given to reach the host: `WINEMAC_HOST_SERVICE` and
  /// `WINE_HOST_PID`.
  public var environment: [String: String] {
    ["WINEMAC_HOST_SERVICE": name, "WINE_HOST_PID": String(getpid())]
  }

  /// Starts taking connections, handing them to `delegate`.
  public func start(delegate: any WineHostDelegate) {
    queue.sync {
      self.delegate = delegate
      guard !started else { return }
      started = true
      listen(on: port, connection: nil)
    }
  }

  /// Stops: every connection ends (its process's driver then asks the program to quit), and
  /// the service's name goes.
  public func stop() {
    queue.sync {
      for source in sources.values { source.cancel() }
      sources = [:]
    }
  }

  /// The connections now.
  public var current: [WineHostConnection] { queue.sync { Array(connections.values) } }

  // MARK: Receiving

  private func listen(on port: mach_port_t, connection: WineHostConnection?) {
    let source = DispatchSource.makeMachReceiveSource(port: port, queue: queue)
    source.setEventHandler { [weak self] in self?.drain(port) }
    source.setCancelHandler { [weak self, weak delegate = self.delegate] in
      guard let connection else { return wmh_port_destroy(port) }
      guard connection.end() else { return }
      if let self {
        self.ended(connection)
      } else {
        Self.tell(delegate, connection)
      }
    }
    sources[port] = source
    source.resume()
  }

  private func drain(_ port: mach_port_t) {
    let capacity = Int(WMH_PAYLOAD_MAX)
    let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: capacity, alignment: 16)
    defer { buffer.deallocate() }
    while sources[port] != nil {
      var received = wmh_received()
      let driver = connections[port]?.driver ?? mach_port_t(MACH_PORT_NULL)
      let result = wmh_receive(
        port, driver, 0, buffer.baseAddress, UInt32(capacity), &received)
      if result == MACH_RCV_TIMED_OUT { return }
      guard result == KERN_SUCCESS else {
        if result == MACH_RCV_INVALID_NAME || result == MACH_RCV_PORT_DIED { return }
        log("[WineHost] a message couldn't be received (\(result)); passed over")
        continue
      }
      let payload = UnsafeRawBufferPointer(buffer)
      if port == self.port {
        hello(received, payload)
      } else if let connection = connections[port] {
        handle(received, payload, from: connection)
      } else if received.port != mach_port_t(MACH_PORT_NULL) {
        wmh_port_release(received.port)
      }
    }
  }

  private func hello(_ received: wmh_received, _ payload: UnsafeRawBufferPointer) {
    let driver = received.port
    guard received.is_protocol != 0, received.kind == UInt32(WMH_KIND_HELLO),
      driver != mach_port_t(MACH_PORT_NULL),
      Int(received.payload_size) >= MemoryLayout<wmh_hello>.size
    else {
      if received.port != mach_port_t(MACH_PORT_NULL) { wmh_port_release(received.port) }
      log("[WineHost] something other than a hello came to the service; passed over")
      return
    }
    let hello = payload.loadUnaligned(as: wmh_hello.self)
    let exeName = WineDriverMessage.text(hello.exe_name)
    if let refusal = refusal(of: hello, received) {
      log("[WineHost] \(exeName) (pid \(received.sender_pid)) refused: \(refusal)")
      reply(to: driver, version: 0, features: 0, port: mach_port_t(MACH_PORT_NULL))
      wmh_port_release(driver)
      return
    }
    var port = mach_port_t(MACH_PORT_NULL)
    guard wmh_port_make(&port) == KERN_SUCCESS else {
      reply(to: driver, version: 0, features: 0, port: mach_port_t(MACH_PORT_NULL))
      wmh_port_release(driver)
      return
    }
    let connection = WineHostConnection(
      processIdentifier: received.sender_pid, exeName: exeName,
      features: hello.features & features, port: port, driver: driver)
    connections[port] = connection
    // Asked at once if the driver's port is already dead (it went before its hello was
    // read): the notice then ends the connection as its first message.
    let watched = wmh_notify_dead_name(driver, port)
    listen(on: port, connection: connection)
    reply(to: driver, version: WMH_PROTOCOL_VERSION, features: connection.features, port: port)
    log(
      "[WineHost] \(exeName) (pid \(received.sender_pid)) connected, features "
        + String(connection.features, radix: 2))
    deliver { $0.connected(connection) }
    if watched != KERN_SUCCESS {
      log("[WineHost] \(exeName)'s port can't be watched (\(watched)): the connection ends")
      sources.removeValue(forKey: port)?.cancel()
    }
  }

  /// Why a hello isn't taken, or nil: a version other than 1, another user's process, a pid
  /// that isn't its sender's, a process already connected, or a binary outside the Wine
  /// folder (found from the message's audit token, so a pid reused since isn't looked at).
  private func refusal(of hello: wmh_hello, _ received: wmh_received) -> String? {
    if hello.protocol_version != WMH_PROTOCOL_VERSION {
      return "it speaks version \(hello.protocol_version), and the host \(WMH_PROTOCOL_VERSION)"
    }
    if received.sender_euid != geteuid() { return "it's another user's" }
    if hello.pid != received.sender_pid { return "its hello names pid \(hello.pid)" }
    if connections.values.contains(where: {
      $0.processIdentifier == received.sender_pid && $0.isConnected
    }) {
      return "it's connected already"
    }
    var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    var token = received.sender_token
    guard wmh_process_path(&token, &path, UInt32(path.count)) > 0 else {
      return "its executable couldn't be found"
    }
    let bytes = path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
    let executable = URL(fileURLWithPath: String(decoding: bytes, as: UTF8.self))
      .resolvingSymlinksInPath()
      .standardizedFileURL.path(percentEncoded: false)
    let folder = wineFolder.path(percentEncoded: false)
    let inside = folder.hasSuffix("/") ? folder : folder + "/"
    return executable.hasPrefix(inside) ? nil : "it runs \(executable), outside \(folder)"
  }

  private func reply(to driver: mach_port_t, version: UInt32, features: UInt32, port: mach_port_t) {
    let reply = wmh_hello_reply(protocol_version: version, features: features, reserved: (0, 0))
    _ = withUnsafeBytes(of: reply) {
      wmh_send(
        driver, UInt32(WMH_KIND_HELLO_REPLY), 0, $0.baseAddress, UInt32($0.count), port,
        mach_msg_type_name_t(MACH_MSG_TYPE_MAKE_SEND), WineHostConnection.sendTimeout)
    }
  }

  private func handle(
    _ received: wmh_received, _ payload: UnsafeRawBufferPointer, from connection: WineHostConnection
  ) {
    if received.dead_name != mach_port_t(MACH_PORT_NULL) {
      sources.removeValue(forKey: connection.port)?.cancel()
      return
    }
    guard received.is_protocol != 0 else { return }
    let size = Int(received.payload_size)
    switch Int(received.kind) {
    case WMH_KIND_RESIZE_SIZE_REPLY where size >= MemoryLayout<wmh_resize_size_reply>.size:
      let answer = payload.loadUnaligned(as: wmh_resize_size_reply.self)
      connection.keep(.resizeSize(answer.frame), for: answer.serial)
      return
    case WMH_KIND_DRAG_DONE where size >= MemoryLayout<wmh_drag_done>.size:
      let answer = payload.loadUnaligned(as: wmh_drag_done.self)
      connection.keep(
        .drag(accepted: answer.accepted != 0, operations: answer.ops), for: answer.serial)
      return
    default: break
    }
    guard
      let message = WineDriverMessage.decode(
        kind: received.kind, payload: payload, size: size, port: received.port)
    else {
      log("[WineHost] a message of kind \(received.kind) was shorter than its struct; dropped")
      let serial = received.serial
      guard serial != 0 else { return }
      let unsupported: @Sendable () -> Void = { connection.answer(call: serial, with: nil) }
      return deliver({ _ in unsupported() }, orElse: unsupported)
    }
    let serial = received.serial
    if case .unknown = message {
      // Answered through the main queue all the same, so replies keep the calls' order.
      guard serial != 0 else { return }
      let unsupported: @Sendable () -> Void = { connection.answer(call: serial, with: nil) }
      return deliver({ _ in unsupported() }, orElse: unsupported)
    }
    deliver(
      { delegate in
        let reply = delegate.received(message, from: connection)
        if serial != 0 { connection.answer(call: serial, with: reply) }
      },
      orElse: { if serial != 0 { connection.answer(call: serial, with: nil) } })
  }

  private func ended(_ connection: WineHostConnection) {
    connections.removeValue(forKey: connection.port)
    log("[WineHost] \(connection.exeName) (pid \(connection.processIdentifier)) disconnected")
    deliver { $0.disconnected(connection) }
  }

  /// Runs `body` with the delegate on the main actor, after everything delivered before it.
  private func deliver(
    _ body: @escaping @MainActor (any WineHostDelegate) -> Void,
    orElse: @escaping @Sendable () -> Void = {}
  ) {
    let delegate = self.delegate
    DispatchQueue.main.async {
      MainActor.assumeIsolated {
        guard let delegate else { return orElse() }
        body(delegate)
      }
    }
  }
}

extension WinePrograms {
  /// The same programs, each given what reaches `service`: Wine's Mac driver then hands the
  /// windows of those the prefix's `HostWindows` names to the host
  /// (`WineLaunchSession.sendWindowsToHost(_:)`, in `WineKit`).
  public func hosted(by service: WineHostService) -> WinePrograms {
    var programs = self
    programs.variables.merge(service.environment) { _, host in host }
    return programs
  }
}
