import Foundation
import WineHostProtocol

/// One Wine process connected to the host: the port the host made for it, the driver's
/// port, and what the two agreed in the handshake.
///
/// Sending is safe from any thread. Window, view and surface ids are this connection's
/// own, as the protocol has them.
///
/// docs/modules/wine.md § "A program's windows in the app's own"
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
  private var answers: [UInt32: Answer] = [:]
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

  /// Sends an event (`WMH_KIND_EVENT`); `serial` nonzero for `QUERY_RESIZE_SIZE`. Whether
  /// it was sent.
  @discardableResult
  public func send(_ event: wmh_event, serial: UInt32 = 0) -> Bool {
    send(kind: UInt32(WMH_KIND_EVENT), serial: serial, value: event)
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
    send(kind: UInt32(WMH_KIND_DRAG), serial: serial, value: drag)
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
    let result = withUnsafeBytes(of: value) {
      wmh_send(
        driver, kind, serial, $0.baseAddress, UInt32($0.count), mach_port_t(MACH_PORT_NULL),
        mach_msg_type_name_t(MACH_MSG_TYPE_COPY_SEND), Self.sendTimeout)
    }
    return result == KERN_SUCCESS
  }

  /// How long a send may wait on a full queue: a stuck driver never hangs the host.
  static let sendTimeout: UInt32 = 1000

  // MARK: The driver's answers

  /// Keeps an answer, on the receiving queue, for a wait to read.
  func keep(_ answer: Answer, for serial: UInt32) {
    lock.withLock { answers[serial] = answer }
  }

  /// The answer to the question `serial`, waiting up to `limit` for it; nil if none came.
  /// On the main thread, the run loop runs meanwhile (a drag's wait), but the answer is
  /// read where the receiving queue put it, never through the main queue.
  public func answer(to serial: UInt32, within limit: Duration) -> Answer? {
    let deadline = ContinuousClock.now + limit
    while true {
      if let found = lock.withLock({ answers.removeValue(forKey: serial) }) { return found }
      if ContinuousClock.now >= deadline || !isConnected { return nil }
      if Thread.isMainThread, limit > .milliseconds(200) {
        RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
      } else {
        usleep(500)
      }
    }
  }

  /// Ends the connection: no more sends, and the driver's port and the host's let go.
  func end() {
    let wasEnded = lock.withLock {
      defer { ended = true }
      return ended
    }
    guard !wasEnded else { return }
    wmh_port_release(driver)
    wmh_port_destroy(port)
  }

  public static func == (lhs: WineHostConnection, rhs: WineHostConnection) -> Bool {
    lhs === rhs
  }

  public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
