import CWrappaSystem

/// Whether the program wrappa is linked into runs in a sandbox: `sandbox-exec`, which a
/// step's and a handler's sandbox are made with, can't run inside another
/// (docs/swift-api.md § "Requirements").
enum CallerSandbox {
  static let isSandboxed = wrappa_is_sandboxed() != 0

  static func error(_ what: String) -> WrappaError {
    WrappaError(
      code: .callerIsSandboxed,
      summary: "\(what) in a sandbox of its own, which macOS doesn't allow inside the one this "
        + "program is in: run wrappa from a program that isn't sandboxed")
  }
}
