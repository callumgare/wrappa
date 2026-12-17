import Foundation
import Testing
import WrappaTestSupport

extension BuildFixtureTests {
  /// Runs the app's launcher headless, with `HOME` and `TMPDIR` folders of its own, and
  /// reads the marker its program wrote there. It's a copy of the app, given the
  /// debug-built launcher, as the `launch/` cases run it
  /// (docs/implementation-notes.md § "Running the launcher headless").
  func runApp(_ contents: URL, run: [String: WrappaTestSupport.JSONValue], work: URL) async throws
    -> WrappaTestSupport.JSONValue
  {
    let home = work.appending(path: "home", directoryHint: .isDirectory)
    let temporary = work.appending(path: "run-tmp", directoryHint: .isDirectory)
    let copy = work.appending(path: "run/Built.app", directoryHint: .isDirectory)
    let manager = FileManager.default
    for folder in [home, temporary, copy.deletingLastPathComponent()] {
      try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    try manager.copyItem(at: contents.deletingLastPathComponent(), to: copy)
    let launcher = copy.appending(path: "Contents/MacOS/wrappa-launcher")
    try manager.removeItem(at: launcher)
    try placeExecutable(
      try builtProductsFolder().appending(path: "wrappa-launcher"), at: launcher)
    let result = try await runProgram(
      launcher.path(percentEncoded: false), ["--headless"],
      environment: [
        "HOME": home.path(percentEncoded: false), "TMPDIR": temporary.path(percentEncoded: false),
        "PATH": "/usr/bin:/bin",
      ])
    var found: [String: WrappaTestSupport.JSONValue] = [
      "exit-status": .number(Double(result.status))
    ]
    if case .string(let marker)? = run["marker"] {
      found["marker"] = .string(marker)
      if let text = try? String(
        contentsOf: home.appending(path: marker), encoding: .utf8)
      {
        found["marker-contents"] = .string(text)
      }
    }
    if result.status != 0 {
      found["stderr"] = .string(result.errorOutput)
    }
    return .object(found)
  }
}
