import CoreServices
import Darwin
import Foundation

/// Rosetta, as an app that runs x86_64 code on Apple silicon needs it: whether this Mac
/// can run x86_64 code, opening the rosetta module's helper through Launch Services so
/// macOS offers to install it, and waiting until it's there
/// (docs/modules/rosetta.md § "A caller's own launcher").
///
/// Plain Swift, with no AppKit, knowing nothing of `.wap` files: the rosetta module's
/// launch half uses it, and so can a caller's own launcher (`APP --executable`), opening
/// the helper the build put in the app at ``RosettaInstaller/helperPath``.
///
/// ```swift
/// let rosetta = RosettaInstaller()
/// if await !rosetta.isInstalled() {
///   let helper = Bundle.main.bundleURL.appending(path: "Contents/" + RosettaInstaller.helperPath)
///   try await rosetta.waitUntilInstalled(openingHelper: helper) { showWaiting() }
/// }
/// ```
public struct RosettaInstaller: Sendable {
  /// Where a build puts the helper, in the app's `Contents/`
  /// (docs/modules/rosetta.md § "ROSETTA::REQUIRE").
  public static let helperPath = "Helpers/Install Rosetta.app"

  /// What installs Rosetta from Terminal, for a message to give.
  public static let installCommand = "softwareupdate --install-rosetta --agree-to-license"

  /// The program that checks for Rosetta, and its arguments: it fails without Rosetta
  /// (docs/modules/rosetta.md § "ROSETTA::REQUIRE").
  public static let checkCommand = ("/usr/bin/arch", ["-x86_64", "/usr/bin/true"])

  /// How long ``waitUntilInstalled(openingHelper:interval:whileWaiting:)`` waits between
  /// checks unless told otherwise: a second.
  public static let checkInterval: Duration = .seconds(1)

  private let appleSilicon: @Sendable () -> Bool
  private let check: @Sendable () async -> Bool
  private let open: @Sendable (URL) async throws -> Void

  /// This Mac's Rosetta: the check run with `arch` (``checkCommand``), and the helper
  /// opened through Launch Services.
  public init() {
    self.init(
      isAppleSilicon: Self.isAppleSiliconMac, check: { await Self.runsIntelCode() },
      open: { try Self.openThroughLaunchServices($0) })
  }

  /// Rosetta with each part given: whether the Mac is Apple silicon, the check, and what
  /// opens the helper (throwing when the person declines). For tests, and for a caller
  /// that stands in for any of them.
  public init(
    isAppleSilicon: @escaping @Sendable () -> Bool,
    check: @escaping @Sendable () async -> Bool,
    open: @escaping @Sendable (URL) async throws -> Void
  ) {
    appleSilicon = isAppleSilicon
    self.check = check
    self.open = open
  }

  /// Whether this Mac is Apple silicon, so needs Rosetta for x86_64 code; false on an
  /// Intel Mac, whatever architecture the program asking runs as.
  public var isNeeded: Bool { appleSilicon() }

  /// Whether this Mac runs x86_64 code: always on an Intel Mac; on Apple silicon, when
  /// Rosetta is installed.
  public func isInstalled() async -> Bool {
    guard appleSilicon() else { return true }
    return await check()
  }

  /// Opens the helper through Launch Services, which shows macOS's own offer to install
  /// Rosetta on a Mac without it. Throws ``RosettaError/helperMissing(_:)`` when there's
  /// no helper there, and ``RosettaError/declined(_:)`` when opening it fails, as it may
  /// when the person declines.
  public func openHelper(at helper: URL) async throws {
    guard FileManager.default.fileExists(atPath: helper.path(percentEncoded: false)) else {
      throw RosettaError.helperMissing(helper)
    }
    try await open(helper)
  }

  /// Opens the helper when Rosetta isn't installed, then waits until it is, checking every
  /// `interval`, with no time limit, until the task is cancelled (throwing
  /// `CancellationError`). Returns at once when Rosetta is there, or the Mac doesn't need
  /// it. An open that fails is checked once more, and throws
  /// ``RosettaError/declined(_:)`` only if Rosetta still isn't there. `whileWaiting` is
  /// called once, before the helper is opened, for whatever says the app is waiting for
  /// Rosetta.
  public func waitUntilInstalled(
    openingHelper helper: URL, interval: Duration = RosettaInstaller.checkInterval,
    whileWaiting: @Sendable () async -> Void = {}
  ) async throws {
    guard await !isInstalled() else { return }
    await whileWaiting()
    do {
      try await openHelper(at: helper)
    } catch RosettaError.declined(let status) {
      // docs/modules/rosetta.md § "ROSETTA::REQUIRE" - an open can fail after Rosetta got
      // installed, so it's checked once more before it counts as declined.
      guard await isInstalled() else { throw RosettaError.declined(status) }
      return
    }
    while await !isInstalled() {
      try await Task.sleep(for: interval)
    }
  }

  /// Whether `arch -x86_64 /usr/bin/true` succeeds: it fails without Rosetta, with "Bad
  /// CPU type in executable". `arch` is given for tests. Waited for without holding a
  /// thread.
  public static func runsIntelCode(arch: String = checkCommand.0) async -> Bool {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: arch)
    process.arguments = checkCommand.1
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    return await withCheckedContinuation { continuation in
      process.terminationHandler = { ended in
        continuation.resume(
          returning: ended.terminationReason == .exit && ended.terminationStatus == 0)
      }
      do {
        try process.run()
      } catch {
        process.terminationHandler = nil
        continuation.resume(returning: false)
      }
    }
  }

  /// Whether this Mac is Apple silicon, asked of the hardware, so a program running
  /// translated still finds it is.
  @Sendable public static func isAppleSiliconMac() -> Bool {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    guard sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 else { return false }
    return value == 1
  }

  /// Opens an app through Launch Services' CoreServices call, with no AppKit
  /// (docs/modules/rosetta.md § "ROSETTA::REQUIRE"), without
  /// waiting for it, so it may return before the person answers macOS's offer: an error
  /// is thrown as ``RosettaError/declined(_:)``, though whether declining gives one isn't
  /// known yet (docs/modules/rosetta.md § "Not decided yet").
  public static func openThroughLaunchServices(_ app: URL) throws {
    var spec = LSLaunchURLSpec(
      appURL: Unmanaged.passUnretained(app as CFURL), itemURLs: nil, passThruParams: nil,
      launchFlags: [.defaults, .dontAddToRecents],
      asyncRefCon: nil)
    let status = LSOpenFromURLSpec(&spec, nil)
    guard status == noErr else { throw RosettaError.declined(status) }
  }
}

/// Why Rosetta couldn't be had.
public enum RosettaError: Error, Sendable, Equatable, CustomStringConvertible {
  /// The helper isn't where it was looked for.
  case helperMissing(URL)
  /// Opening the helper failed, and Rosetta still wasn't there when checked once more,
  /// which counts as the person declining macOS's offer: Launch Services' status.
  case declined(OSStatus)

  /// What went wrong, as a sentence to show.
  public var description: String {
    switch self {
    case .helperMissing(let helper):
      "the Rosetta helper isn't at \(helper.path(percentEncoded: false))"
    case .declined(let status):
      "Rosetta wasn't installed: opening its helper failed (\(status))"
    }
  }
}
