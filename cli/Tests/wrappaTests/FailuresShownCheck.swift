import Foundation
import Testing
import WrappaExtensionKit

@testable import WrappaCLI

/// A check every drawn table keeps: each failure its events carry is said in it. An `error` on
/// any event (a statement's, a process's, signing's, installing's, the build's) has its message
/// drawn, or each of its problems', or is among the lines printed as `wrappa lint` prints them,
/// as the CLI prints nothing else after the table.
/// docs/cli/build.md § "Failures in the table" - a failure is said where it happened, and nothing is printed after the footer
enum FailuresShownCheck {
  /// What a failure is said as: its message, its problems', or a single download's reason.
  static func said(_ error: JSONValue) -> [String] {
    if let problems = error["problems"]?.arrayValue, !problems.isEmpty {
      return problems.compactMap { $0["message"]?.stringValue }
    }
    if error["code"]?.stringValue == "download-failed",
      let failures = error["failures"]?.arrayValue, failures.count == 1,
      let reason = failures[0]["reason"]?.stringValue
    {
      return [reason]
    }
    return error["message"]?.stringValue.map { [$0] } ?? []
  }

  /// The failures `events` carry that `text` (a table and the lines printed after it) doesn't
  /// say, compared without escapes, case or how its whitespace is laid out.
  static func unsaid(_ events: [JSONValue], in text: String) -> [String] {
    let shown = flattened(text)
    var missing: [String] = []
    for event in events {
      guard let error = event["error"], error.objectValue != nil else { continue }
      for message in said(error) where !shown.contains(flattened(message)) {
        missing.append("\(event["kind"]?.stringValue ?? "?"): \(message)")
      }
    }
    return missing
  }

  /// The table `events` draw with `reporter` at `detail`, every row as written, then the lines
  /// printed after it.
  static func drawn(
    _ events: [JSONValue], _ reporter: BuildTable.Reporter, _ detail: BuildTable.Detail
  ) -> String {
    var table = BuildTable(
      options: .init(reporter: reporter, detail: detail, home: "/Users/you", directory: "/"))
    var lines: [String] = []
    for event in events {
      table.apply(event)
      lines += table.takeFinishedRows().map { $0.drawn(TableDrawing()) }
    }
    return (lines + table.problemLines).joined(separator: "\n")
  }

  /// Expects every failure `events` carry said by each reporter at each detail level, once the
  /// build has finished.
  static func expectSaid(
    _ events: [JSONValue], _ name: String = "", sourceLocation: SourceLocation = #_sourceLocation
  ) {
    guard events.contains(where: { $0["kind"]?.stringValue == "build-finished" }) else { return }
    for reporter in [BuildTable.Reporter.plain, .pretty] {
      for detail in [BuildTable.Detail.compact, .full, .debug] {
        let missing = unsaid(events, in: drawn(events, reporter, detail))
        #expect(
          missing.isEmpty, "\(name) \(reporter) \(detail) doesn't say: \(missing)",
          sourceLocation: sourceLocation)
      }
    }
  }

  /// Lower case, escapes removed, each run of whitespace and the gutter's rules one space.
  static func flattened(_ text: String) -> String {
    let unescaped = text.replacingOccurrences(
      of: "\u{1B}(\\[[0-9;?]*[A-Za-z]|\\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\\\))", with: "",
      options: .regularExpression)
    return
      unescaped
      .replacingOccurrences(of: "[\\s│╰├─]+", with: " ", options: .regularExpression)
      .lowercased()
  }
}
