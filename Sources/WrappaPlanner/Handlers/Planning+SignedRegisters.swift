import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// A `REGISTER MOUNT-TYPE` or `REGISTER WATCHABLE`: its name declared in what a stage has,
// as an instruction's is, and its signature, read by the pre-pass, kept with it.
// - docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE"
// - docs/extensions/extension-points.md § "REGISTER WATCHABLE"
// - docs/extensions/extension-points.md § "Which one is used"
extension Planning {
  /// wrappa's own watchables' keywords, and `BUILD`, which a registration can't have.
  static let ownWatchables: Set<String> = Set(
    WatcherWords.watchables + ["STATE", "MANUAL", "BUILD"])

  /// The name a registration declares: `mount-type.<name>`, `watchable.<KEYWORD>`.
  static func signedKey(_ keyword: String, _ name: String) -> String {
    keyword == "REGISTER MOUNT-TYPE" ? "mount-type." + name : "watchable." + name.uppercased()
  }

  /// The scope check's part: its name declared, one of wrappa's own declared twice.
  mutating func checkSignedRegistration(
    _ keyword: String, _ node: Node, file: Int, names: inout NameTable
  ) {
    guard let name = node.firstPlainWord?.literal else { return }
    let isMount = keyword == "REGISTER MOUNT-TYPE"
    let what = isMount ? "the mount type \(name)" : "the watchable \(name.uppercased())"
    let own =
      isMount ? Self.ownMountTypes.contains(name) : Self.ownWatchables.contains(name.uppercased())
    if own {
      problems.append(
        Problem(
          check: "declared-twice",
          message: "\(what) is wrappa's own, and can't be registered", location: node.location))
      return
    }
    declare(Self.signedKey(keyword, name), file: file, at: node.location, names: &names, what: what)
  }

  /// A `REGISTER MOUNT-TYPE` or `REGISTER WATCHABLE` reached: its name, and what the
  /// pre-pass read of it. False for one whose line failed, which was reported.
  mutating func planSignedRegister(
    _ registration: inout Registration, _ syntax: Node, id: DeclID
  ) -> Bool {
    guard let name = syntax.firstPlainWord?.literal else { return false }
    let signed = program.code.handler(in: program.files[scope.file].url, at: syntax.location)
    if case .failed? = signed { return false }
    let keyword = registration.point == .mountType ? "REGISTER MOUNT-TYPE" : "REGISTER WATCHABLE"
    let key = Self.signedKey(keyword, name)
    if let existing = scope.names[key], existing.id != id { return false }
    scope.names[key] = NameEntry(id: id)
    registration.name = registration.point == .mountType ? name : name.uppercased()
    registration.signed = signed
    registration.implementation = signed?.implementation
    return true
  }
}
