import Foundation
import WineHostProtocol

/// One Wine process connected to the host: the port the host made for it, the driver's
/// port, and what the two agreed in the handshake.
///
/// Sending is safe from any thread. Window, view and surface ids are this connection's
/// own, as the protocol has them.
///
/// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "A program's windows in the app's own"
public final class WineHostConnection: @unchecked Sendable, Hashable {
  /// The Wine process, as its audit token gave it.
  public let processIdentifier: pid_t
  /// The program's exe name (`Game.exe`), as `AppDefaults` names it.
  public let exeName: String
  /// The features both sides use: what the driver offered and the host takes
  /// (`WMH_FEATURE_*`).
  public let features: UInt32
  /// The host's port for this connection, which the driver sends to.
  let port: mach_port_t
  /// The driver's receive port, which the host sends to.
  let driver: mach_port_t

  private let lock = NSLock()
  private var serial: UInt32 = 0
  /// The serials of the host's questions still waited on, each with its answer once it
  /// comes; a late or unknown answer is dropped.
  private var awaited: [UInt32: Answer?] = [:]
  private var ended = false

  /// An answer the driver gave to one of the host's questions.
  public enum Answer: @unchecked Sendable, Equatable {
    /// `resize_size_reply`: the frame to resize to.
    case resizeSize(wmh_rect)
    /// `drag_done`: whether the program took it, and the operation to show.
    case drag(accepted: Bool, operations: UInt32)

    public static func == (lhs: Answer, rhs: Answer) -> Bool {
      switch (lhs, rhs) {
      case (.resizeSize(let one), .resizeSize(let other)):
        one.x == other.x && one.y == other.y && one.width == other.width
          && one.height == other.height
      case (.drag(let accepted, let operations), .drag(let otherAccepted, let otherOperations)):
        accepted == otherAccepted && operations == otherOperations
      default: false
      }
    }
  }

  init(
    processIdentifier: pid_t, exeName: String, features: UInt32, port: mach_port_t,
    driver: mach_port_t
  ) {
    self.processIdentifier = processIdentifier
    self.exeName = exeName
    self.features = features
    self.port = port
    self.driver = driver
  }

  /// Whether the connection still stands: its process hasn't gone and the host hasn't
  /// stopped.
  public var isConnected: Bool { lock.withLock { !ended } }

  /// Whether both sides agreed on a feature (`WMH_FEATURE_VIEW_LAYERS`).
  public func uses(_ feature: UInt32) -> Bool { features & feature != 0 }

  /// A serial no other call or question on this connection has, never 0.
  public func nextSerial() -> UInt32 {
    lock.withLock {
      serial = serial == UInt32.max ? 1 : serial + 1
      return serial
    }
  }

  // MARK: Host -> driver

  /// Sends an event (`WMH_KIND_EVENT`); `serial` nonzero for `QUERY_RESIZE_SIZE`, whose
  /// answer ``answer(to:within:)`` then waits for. Whether it was sent.
  @discardableResult
  public func send(_ event: wmh_event, serial: UInt32 = 0) -> Bool {
    if serial != 0 { startWaiting(for: serial) }
    let sent = send(kind: UInt32(WMH_KIND_EVENT), serial: serial, value: event)
    if !sent, serial != 0 { stopWaiting(for: serial) }
    return sent
  }

  /// Gives a surface back to the driver (`surface_release`).
  @discardableResult
  public func releaseSurface(_ surface: wmh_surface_id) -> Bool {
    send(
      kind: UInt32(WMH_KIND_SURFACE_RELEASE), serial: 0,
      value: wmh_surface_ref(surface: surface, reserved: 0))
  }

  /// Sends one step of a drag onto a window; the drag's serial, which its answer carries.
  public func send(_ drag: wmh_drag) -> UInt32 {
    let serial = nextSerial()
    startWaiting(for: serial)
    if !send(kind: UInt32(WMH_KIND_DRAG), serial: serial, value: drag) { stopWaiting(for: serial) }
    return serial
  }

  /// Answers a call: `reply` nil answers it unsupported.
  func answer(call serial: UInt32, with reply: WineHostReply?) {
    let payload = reply?.payload ?? WineHostReply.unsupported
    _ = payload.withUnsafeBytes {
      wmh_send(
        driver, UInt32(WMH_KIND_REPLY), serial, $0.baseAddress, UInt32($0.count),
        mach_port_t(MACH_PORT_NULL), mach_msg_type_name_t(MACH_MSG_TYPE_COPY_SEND),
        Self.sendTimeout)
    }
  }

  @discardableResult
  func send<T>(kind: UInt32, serial: UInt32, value: T) -> Bool {
    guard isConnected else { return false }
    let timeout = Thread.isMainThread ? Self.mainThreadSendTimeout : Self.sendTimeout
    let result = withUnsafeBytes(of: value) {
      wmh_send(
        driver, kind, serial, $0.baseAddress, UInt32($0.count), mach_port_t(MACH_PORT_NULL),
        mach_msg_type_name_t(MACH_MSG_TYPE_COPY_SEND), timeout)
    }
    return result == KERN_SUCCESS
  }

  /// How long a reply, or a send off the main thread, may wait on a full queue, in
  /// milliseconds: a stuck driver never hangs the host.
  static let sendTimeout: UInt32 = 1000
  /// How long an event, a drag or a surface given back may wait on a full queue when sent
  /// from the main thread, in milliseconds: one the driver isn't reading is dropped
  /// rather than stall the app's every window.
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The service" - a full queue
  static let mainThreadSendTimeout: UInt32 = 10

  // MARK: The driver's answers

  /// Waits for an answer to `serial`: only an awaited serial's answer is kept.
  private func startWaiting(for serial: UInt32) {
    lock.withLock { awaited[serial] = .some(nil) }
  }

  /// Stops waiting for `serial`: an answer that comes after is dropped.
  private func stopWaiting(for serial: UInt32) {
    _ = lock.withLock { awaited.removeValue(forKey: serial) }
  }

  /// Keeps an answer, on the receiving queue, for a wait to read; one to a question nobody
  /// is waiting on (late, or never asked) is dropped. Whether it was kept.
  @discardableResult
  func keep(_ answer: Answer, for serial: UInt32) -> Bool {
    let kept = lock.withLock {
      guard awaited[serial] != nil else { return false }
      awaited[serial] = .some(answer)
      return true
    }
    if kept { AnswerWait.wake() }
    return kept
  }

  /// The answer to the question `serial`, waiting up to `limit` for it; nil if none came.
  /// Asked or not, the serial isn't waited on after.
  ///
  /// On the main thread, the main run loop runs meanwhile in a mode of the wait's own,
  /// with nothing in it but the source that wakes it: AppKit's events, timers and the main
  /// queue, and so the driver's other messages, wait until it ends. The answer is read
  /// where the receiving queue put it.
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The host's windows" - a drag onto a window
  public func answer(to serial: UInt32, within limit: Duration) -> Answer? {
    defer { stopWaiting(for: serial) }
    let deadline = ContinuousClock.now + limit
    while true {
      if case .some(.some(let found)) = lock.withLock({ awaited[serial] }) { return found }
      let left = deadline - ContinuousClock.now
      if left <= .zero || !isConnected { return nil }
      if Thread.isMainThread {
        AnswerWait.run(for: min(left, .milliseconds(50)))
      } else {
        AnswerWait.sleep(for: min(left, .milliseconds(5)))
      }
    }
  }

  /// Ends the connection: no more sends, and the host's port goes. The driver's send right
  /// is kept until the connection goes, so a send racing the end never names a right
  /// released (or its name reused). Whether this call ended it: only that caller tells the
  /// delegate.
  @discardableResult
  func end() -> Bool {
    let wasEnded = lock.withLock {
      defer { ended = true }
      return ended
    }
    guard !wasEnded else { return false }
    wmh_port_destroy(port)
    AnswerWait.wake()
    return true
  }

  deinit { wmh_port_release(driver) }

  public static func == (lhs: WineHostConnection, rhs: WineHostConnection) -> Bool {
    lhs === rhs
  }

  public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
