import Foundation
import WrappaExtensionKit

/// A program a launch's step uses, as written: found by a build's rule (a `RUN`'s first
/// word and its `--uses`), but not resolved, as it's looked for on the Mac that opens the
/// app (docs/building/planning.md § "Its schema" - a launch's `programs`;
/// docs/app-runtime.md § "Before the first step").
package struct WrittenProgram: Sendable, Hashable {
  /// Its name as written.
  package var name: String
  /// A path in the app, from `Contents/` (`MacOS/tool`, as a one-program `LAUNCH` writes
  /// it), or an absolute path; nil for a bare name, looked for on the launcher's `PATH`.
  package var path: String?

  /// The program a name stands for: a path, relative in the app or absolute on the Mac,
  /// or a bare name.
  package init(_ name: String) {
    self.name = name
    if name.hasPrefix("/") {
      path = URL(fileURLWithPath: name).standardizedFileURL.path(percentEncoded: false)
    } else if name.contains("/") {
      // A path that leaves the app is kept as written, and found from `Contents/` as the
      // shell would find it.
      path = (try? AppPath.normalize(name)) ?? name
    } else {
      path = nil
    }
  }

  /// `{"name", "path"}`, `path` null for a bare name.
  package var json: JSONValue {
    ["name": .string(name), "path": path.map(JSONValue.string) ?? .null]
  }

  package init?(json: JSONValue) {
    guard let name = json["name"]?.stringValue else { return nil }
    self.name = name
    path = json["path"]?.stringValue
  }

  /// The programs a command uses, by a build's rule: its first word, when it names one,
  /// then each `--uses`, each once (docs/isolation.md § "Which programs").
  package static func used(command: String?, uses: [String]) -> [WrittenProgram] {
    var found: [WrittenProgram] = []
    let first = command.flatMap(ShellWords.firstProgram).map { [$0] } ?? []
    for name in first + uses where !found.contains(where: { $0.name == name }) {
      found.append(WrittenProgram(name))
    }
    return found
  }
}
