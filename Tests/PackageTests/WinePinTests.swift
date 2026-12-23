import Foundation
import Testing
import WrappaTestSupport

/// Every download the wine module pins is at a URL whose file never changes: a release's, a
/// commit's or a digest's. One at a branch works until the branch moves, then fails its
/// checksum on every Mac that hasn't got it cached.
@Suite struct WinePinTests {
  static let unchanging = [
    #"^https://github\.com/[^/]+/[^/]+/releases/download/"#,
    #"^https://raw\.githubusercontent\.com/[^/]+/[^/]+/[0-9a-f]{40}/"#,
    #"^https://ghcr\.io/v2/.+/blobs/sha256:[0-9a-f]{64}$"#,
  ]

  @Test func everyPinIsAtAURLThatNeverChanges() throws {
    let source = try String(
      contentsOf: Repo.root.appending(path: "Sources/WrappaWineHandlers/Direct3D.swift"),
      encoding: .utf8)
    let pins = source.matches(
      of: /static let (\w+) = WinePin\(\s*url: "([^"]+)"(?:\s*\+ "([^"]+)")?/)
    #expect(pins.count == source.ranges(of: "= WinePin(").count)
    #expect(!pins.isEmpty)
    for pin in pins {
      let url = String(pin.2) + String(pin.3 ?? "")
      #expect(
        Self.unchanging.contains { url.range(of: $0, options: .regularExpression) != nil },
        "\(pin.1) is at \(url)")
    }
  }
}
