import Darwin
import Foundation

/// The Mac this process runs on, as `${platform.…}` reads it
/// (docs/wrappfile/value-expressions.md § "The Mac").
package enum HostMac {
  /// `"arm64"` or `"x86_64"`: the Mac's own architecture, not the process's, so an Apple
  /// silicon Mac is `"arm64"` even to a process running under Rosetta.
  package static var arch: String {
    arch(
      hasARM64: sysctlFlag("hw.optional.arm64"), translated: sysctlFlag("sysctl.proc_translated"))
  }

  /// `"<major>.<minor>"`, its patch left out.
  package static var macos: String {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    return "\(version.majorVersion).\(version.minorVersion)"
  }

  /// The architecture from the two flags the kernel gives: an Apple silicon Mac says it
  /// has arm64 (`hw.optional.arm64`), even to a translated process, and a translated
  /// process (`sysctl.proc_translated`) is on one too.
  package static func arch(hasARM64: Bool?, translated: Bool?) -> String {
    hasARM64 == true || translated == true ? "arm64" : "x86_64"
  }

  /// A sysctl's 0 or 1; nil when the Mac doesn't have it (an Intel Mac has no
  /// `hw.optional.arm64` before macOS 11, and none has `sysctl.proc_translated` before it).
  private static func sysctlFlag(_ name: String) -> Bool? {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
    return value != 0
  }
}
