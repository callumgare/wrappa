import Darwin
import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// @see docs/cli/build.md § "Signing" - Finder information and resource forks are removed first
@Suite struct SigningDetritusTests {
  @Test func finderInformationOnAFileInTheAppIsRemovedAndTheAppSigns() async throws {
    let folder = try temporaryFolder("detritus")
    defer { FixtureTree.remove(folder) }
    let app = folder.appending(path: "Built.app")
    let macOS = app.appending(path: "Contents/MacOS")
    let support = app.appending(path: "Contents/SharedSupport")
    for made in [macOS, support] {
      try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
    }
    try PropertyListSerialization.data(
      fromPropertyList: [
        "CFBundleIdentifier": "com.example.detritus", "CFBundleExecutable": "tool",
        "CFBundlePackageType": "APPL",
      ], format: .xml, options: 0
    ).write(to: app.appending(path: "Contents/Info.plist"))
    try FileManager.default.copyItem(
      at: URL(filePath: "/bin/echo"), to: macOS.appending(path: "tool"))
    let image = support.appending(path: "image.dmg")
    try Data("not really an image".utf8).write(to: image)
    // As hdiutil leaves on an image it makes: 32 bytes of Finder information.
    let finderInfo = [UInt8](repeating: 0, count: 8) + [1] + [UInt8](repeating: 0, count: 23)
    let set = finderInfo.withUnsafeBytes {
      setxattr(image.path, "com.apple.FinderInfo", $0.baseAddress, $0.count, 0, 0)
    }
    #expect(set == 0)

    try Signing.sign(app: app, entitlements: [], signing: .adHoc, executable: "MacOS/tool")

    #expect(getxattr(image.path, "com.apple.FinderInfo", nil, 0, 0, 0) == -1)
    let verified = try await runProgram(
      "/usr/bin/codesign", ["--verify", "--strict", app.path(percentEncoded: false)])
    #expect(verified.status == 0, "\(verified.errorOutput)")
  }
}
