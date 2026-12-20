import Foundation
import Testing
import WrappaTestSupport

/// The fixture cases themselves: a `case.json` key no runner reads would silently turn a
/// check off, and an `error.json` of a bare `step-failed` is met by any failing step
/// (Tests/Fixtures/README.md).
@Suite struct FixtureFormatTests {
  /// The `case.json` keys each area's runner reads. A runner that learns a key adds it here.
  static let keys: [String: Set<String>] = [
    "_runner": ["mac"],
    "build": [
      "after", "builds", "cancel-at", "destination", "download-cache", "download-providers",
      "handler-time-limit", "mac", "outside", "prepare", "request", "rules-script", "server",
      "staged",
    ],
    "fmt": ["request", "rules"],
    "handlers": [
      "after", "asks", "asks-at-once", "beside", "do", "exit-status", "fields",
      "handler-time-limit", "hello-time-limit", "mac", "module", "needs", "register", "replay",
      "request", "server", "transports", "unwatch-after-triggers", "watch",
    ],
    "hash": ["nix-hash-path", "path"],
    "launch": [
      "after", "app-id", "environment", "mac", "prepare", "quit", "quit-grace", "request",
      "rules-script", "server",
    ],
    "lint": ["mac", "request", "rules", "rules-script"],
    "own-launcher": ["mac", "request", "server"],
    "plan": ["mac", "replay", "request", "rules", "rules-script"],
    "stores": ["app-id", "command", "launch", "mac", "request"],
    "wine": ["do", "request"],
  ]

  static var areas: [String] {
    get throws {
      try FileManager.default.contentsOfDirectory(
        at: Repo.fixtures, includingPropertiesForKeys: [.isDirectoryKey]
      )
      .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
      .map(\.lastPathComponent).sorted()
    }
  }

  @Test func everyAreaHasItsKeysListed() throws {
    #expect(Set(try Self.areas) == Set(Self.keys.keys))
  }

  @Test(arguments: try areas)
  func everyCaseUsesOnlyKeysItsRunnerReads(area: String) throws {
    let allowed = (Self.keys[area] ?? []).union(["cites", "about"])
    for fixture in try FixtureCase.all(in: area) {
      let object = try JSONSerialization.jsonObject(
        with: Data(contentsOf: fixture.folder.appending(path: "case.json")))
      let keys = Set((object as? [String: Any] ?? [:]).keys)
      let unknown = keys.subtracting(allowed).sorted()
      #expect(unknown.isEmpty, "\(area)/\(fixture.name): no runner reads \(unknown)")
    }
  }

  @Test(arguments: ["build", "plan"])
  func noStepFailureIsJustItsCode(area: String) throws {
    for fixture in try FixtureCase.all(in: area) {
      let file = fixture.folder.appending(path: "error.json")
      guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
        continue
      }
      let object = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
      guard let error = object as? [String: Any], error["code"] as? String == "step-failed"
      else { continue }
      #expect(
        error["message-contains"] != nil,
        "\(area)/\(fixture.name): a step-failed error.json says what its message holds")
    }
  }
}
