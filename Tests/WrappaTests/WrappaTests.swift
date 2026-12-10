import Foundation
import Testing

@testable import Wrappa

@Test func targetBuilds() {}

/// @see docs/wrappfile/value-expressions.md § "The Mac" - platform.arch is the Mac's own
/// architecture, not the process's
@Test func theMacABuildReadsIsTheKernelsNotTheBuildsArchitecture() {
  var value: Int32 = 0
  var size = MemoryLayout<Int32>.size
  let arm = sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
  #expect(Mac.this.arch == (arm ? "arm64" : "x86_64"))
  let version = ProcessInfo.processInfo.operatingSystemVersion
  #expect(Mac.this.macos == "\(version.majorVersion).\(version.minorVersion)")
}
