import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// What an execute step's work may ask of wrappa, as its use was planned: its calls as
/// declared, its downloads, whether it may ask for downloads it didn't list, its use's
/// signals by the handler's own names, and whether it's the process a use runs as one
/// (docs/extensions/extension-protocol.md § "The handler's requests").
package struct ExecuteRules: Sendable {
  /// Each call as its `describe` declared it: `instruction`, `options`, `arguments`.
  package var calls: [JSONValue]
  /// Each declared download: `path`, and `checksum` where it's pinned.
  package var downloads: [JSONValue]
  package var unlistedDownloads: Bool
  /// The use's folder, which a relative path of the Mac's it asks to download is in, as
  /// its declared ones were; nil where none is (a launch's).
  package var folder: URL?
  /// Each signal it may trigger, by the handler's name, its data's schema.
  package var signals: [String: JSONValue]
  package var process: Bool
  package var ready: Bool

  package init(
    calls: [JSONValue], downloads: [JSONValue], unlistedDownloads: Bool,
    signals: [String: JSONValue], process: Bool, ready: Bool
  ) {
    self.calls = calls
    self.downloads = downloads
    self.unlistedDownloads = unlistedDownloads
    self.signals = signals
    self.process = process
    self.ready = ready
  }

  /// A call as a line shows it, for a failure to name: its instruction, options and
  /// arguments, text as it is.
  package static func shown(_ call: JSONValue) -> String {
    var words = [call["instruction"]?.stringValue ?? call["instruction"]?.jsonText ?? "?"]
    for option in call["options"]?.arrayValue ?? [] {
      let name = option["name"]?.stringValue ?? "?"
      if let value = option["value"] {
        words.append("--\(name)=\(value.stringValue ?? value.jsonText)")
      } else {
        words.append("--\(name)")
      }
    }
    for argument in call["arguments"]?.arrayValue ?? [] {
      words.append(argument.stringValue ?? argument.jsonText)
    }
    return words.joined(separator: " ")
  }
}
