import Foundation
import WrappaExtensionKit

/// A step's sandbox profile for `sandbox-exec`: deny by default, then what the step may
/// reach (docs/isolation.md § "RUN's sandbox"; what a working profile needed is in
/// docs/implementation-notes.md § "A step's sandbox profile").
package struct SandboxProfile: Sendable, Hashable {
  /// Folders the step may read, write and run from: the app's tree, its temporary folder.
  package var readWrite: [URL]
  /// Folders and files the step may read and run, and nothing more.
  package var readOnly: [URL]
  /// Whether it may reach the network: all of it, as the sandbox can't allow one host
  /// and refuse another.
  package var network: Bool

  package init(readWrite: [URL], readOnly: [URL] = [], network: Bool = false) {
    self.readWrite = readWrite
    self.readOnly = readOnly
    self.network = network
  }

  /// The profile's text, in Apple's sandbox profile language.
  package var text: String {
    var lines = [
      "(version 1)",
      "(deny default)",
      // What starting /bin/sh and macOS's own tools needs.
      "(allow process-fork)",
      "(allow signal (target same-sandbox))",
      "(allow sysctl-read)",
      // `/` itself, its listing as well as its details, or every program aborts silently.
      "(allow file-read* (literal \"/\"))",
      """
      (allow file-read* file-test-existence
        (subpath "/System") (subpath "/usr") (subpath "/bin") (subpath "/sbin")
        (subpath "/Library/Apple") (subpath "/private/var/db/dyld")
        (subpath "/private/var/db/timezone") (subpath "/private/var/select")
        (subpath "/private/etc") (literal "/etc") (literal "/var") (literal "/tmp")
        (literal "/dev/null") (literal "/dev/zero") (literal "/dev/random")
        (literal "/dev/urandom") (literal "/dev/tty") (subpath "/dev/fd")
        (literal "/dev/dtracehelper"))
      """,
      """
      (allow file-write-data (literal "/dev/null") (literal "/dev/tty")
        (literal "/dev/dtracehelper"))
      """,
      "(allow file-ioctl (literal \"/dev/tty\") (literal \"/dev/dtracehelper\"))",
      """
      (allow process-exec (subpath "/System") (subpath "/usr") (subpath "/bin")
        (subpath "/sbin"))
      """,
    ]
    let readOnlyFilters = readOnly.map(Self.filter)
    if !readOnlyFilters.isEmpty {
      lines.append(
        "(allow file-read* file-test-existence process-exec \(readOnlyFilters.joined(separator: " ")))"
      )
    }
    let readWriteFilters = readWrite.map(Self.filter)
    if !readWriteFilters.isEmpty {
      lines.append(
        "(allow file-read* file-test-existence file-write* process-exec \(readWriteFilters.joined(separator: " ")))"
      )
    }
    if network {
      // The whole network, and the services a program needs to reach it: HTTPS fails
      // its certificate checks without the trust agent.
      lines.append(
        """
        (allow network-outbound network-inbound network-bind system-socket)
        (allow mach-lookup (global-name "com.apple.dnssd.service")
          (global-name "com.apple.trustd") (global-name "com.apple.trustd.agent")
          (global-name "com.apple.TrustEvaluationAgent")
          (global-name "com.apple.SystemConfiguration.configd")
          (global-name "com.apple.SystemConfiguration.DNSConfiguration")
          (global-name "com.apple.networkd") (global-name "com.apple.nsurlsessiond"))
        (allow file-read* (subpath "/private/var/run") (subpath "/Library/Keychains")
          (subpath "/private/var/db/mds"))
        """)
    }
    // Not the Mac's own, but Intel Homebrew's:
    // docs/isolation.md § "The Mac's own system files"
    // A deny after the allows wins, as later rules do; an allowed path or a program a step
    // uses there is let back in after it.
    lines.append("(deny file-read* file-test-existence process-exec (subpath \"/usr/local\"))")
    let reallowed = (readOnly + readWrite).filter {
      Access.realPath($0).path(percentEncoded: false).hasPrefix("/usr/local")
    }
    if !reallowed.isEmpty {
      lines.append(
        "(allow file-read* file-test-existence process-exec \(reallowed.map(Self.filter).joined(separator: " ")))"
      )
    }
    return lines.joined(separator: "\n") + "\n"
  }

  /// A path the kernel checks, which is the real path (`/private/var/…`, not
  /// `/var/…`), quoted for the profile.
  private static func filter(_ url: URL) -> String {
    let real = Access.realPath(url).path(percentEncoded: false)
    let trimmed = real.count > 1 && real.hasSuffix("/") ? String(real.dropLast()) : real
    let escaped = trimmed.replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
    return "(subpath \"\(escaped)\")"
  }
}
