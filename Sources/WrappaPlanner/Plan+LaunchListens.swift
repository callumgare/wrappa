import Foundation
import WrappaExtensionKit

extension PlannedStatement {
  /// The node's first line as text, but for a block's condition: the step's, what an `ON`
  /// or a `SIGNAL`'s `ON` line listens to put after its keyword, as it's written, and the
  /// name an `AS` gives after it all.
  var headText: String {
    var head = text
    if let listens = listensText {
      head.insert(contentsOf: " " + listens, at: keywordEnd(in: head))
    }
    if let asName { head += " AS " + asName }
    return head
  }

  private func keywordEnd(in head: String) -> String.Index {
    head.index(head.startIndex, offsetBy: keyword.count)
  }

  /// What an `ON` listens to: a signal, an instruction's event, a variable, a condition or a
  /// watcher
  /// (docs/formats/plan.md § "A launch's nodes" - An `ON` node has `listens`).
  private var listensText: String? {
    if let watcher = launchFields["watcher"] { return Self.watcherText(watcher) }
    guard let listens = launchFields["listens"] else { return nil }
    if let signal = listens["signal"]?.stringValue { return "SIGNAL " + signal }
    if let event = listens["event"]?.stringValue { return event }
    if let variable = listens["var"]?.stringValue { return "VAR \(variable) CHANGE" }
    if let condition = listens["condition"] { return Self.conditionText(condition) }
    return listens["watcher"].map(Self.watcherText)
  }

  private static func watcherText(_ watcher: JSONValue) -> String {
    let watchable = watcher["watchable"]?.stringValue ?? ""
    var words = [watchable]
    if let of = watcher["of"]?.stringValue, of != "output" { words.append("--" + of) }
    if let path = watcher["path"] { words.append(taggedText(path)) }
    if let process = watcher["process"]?.stringValue { words.append(process) }
    if let named = watcher["named"]?.stringValue { words.append(wordText(.string(named))) }
    words += (watcher["signals"]?.arrayValue ?? []).compactMap(\.stringValue)
    // A registered watchable's own.
    words += (watcher["arguments"]?.arrayValue ?? []).map(wordText)
    if let event = watcher["event"]?.stringValue { words.append(event.uppercased()) }
    for form in ["contains", "matches"] {
      if let pattern = watcher[form]?.stringValue {
        words += [
          form.uppercased(), "\"" + pattern.replacingOccurrences(of: "\"", with: "\"\"") + "\"",
        ]
      }
    }
    if let seconds = watcher["for"] { words.append("--for=\(seconds.jsonText)s") }
    return words.joined(separator: " ")
  }
}
