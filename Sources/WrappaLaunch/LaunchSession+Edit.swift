import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaValues

/// A launch's `EDIT`: a file in one of the launch's stores, edited as a build's `EDIT`
/// edits the app's, as the app is never written to once built
/// (docs/wrappfile/instructions.md § "EDIT"). A target worked out only when reached that
/// isn't in a store fails the step, as no command failed.
extension LaunchSession {
  func edit(_ node: LaunchNode) async throws(LaunchFailure) {
    guard let tagged = node.arguments.first else { throw failure(node, "it has no target") }
    let given = try value(tagged, at: node)
    guard var target = given.stringValue else {
      throw failure(node, "its target is a path, not \(given.kindName.withArticle)")
    }
    // docs/wrappfile/paths.md § "Where a path can have a scheme" - a target only the
    // launch knows, resolved through the schemes visible where it's written.
    if tagged["expression"] != nil {
      target = try await resolvedPath(target, use: "app", at: node)
    }
    let (folder, path) = try storePlace(target, node)
    func texts(_ name: String) throws(LaunchFailure) -> [String] {
      var found: [String] = []
      for option in node.options(name) {
        let value = try value(option, at: node)
        guard let text = value.stringValue else {
          throw failure(node, "--\(name) is text, not \(value.kindName.withArticle)")
        }
        found.append(text)
      }
      return found
    }
    let ini = try texts("ini")
    let plist = try texts("plist")
    do {
      try Edit.editAtLaunch(
        path, in: folder, ini: ini, plist: plist, keysMustExist: node.has("keys-must-exist"),
        create: node.has("create"))
    } catch {
      throw failure(node, "\(error)")
    }
    log?.line("\(node.named) edited \(target)")
  }

  /// The store a target is in, and its path there: `store://<store>/…`, or a path in a
  /// store's folder (`${store.<name>}/…`).
  func storePlace(_ target: String, _ node: LaunchNode) throws(LaunchFailure)
    -> (folder: URL, path: String)
  {
    if let (store, path) = StorePath.split(target) {
      let folder = try storeFolder(store, path: target, at: node)
      // docs/wrappfile/paths.md § "`store://`" - it's in the store's folder, never its
      // lock or store.json beside it.
      guard let inside = StorePath.normalize(path) else {
        throw failure(node, "\(target) leaves its store's folder: EDIT edits a file in it")
      }
      return (folder, inside)
    }
    guard target.hasPrefix("/") else {
      throw failure(
        node,
        "\(target) is in the app, which is never written to once built: at launch, EDIT "
          + "edits a file in one of the launch's stores")
    }
    let file = Self.real(URL(fileURLWithPath: target)).pathComponents
    for named in stores?.locations ?? [] {
      let folder = named.location.contents
      let base = Self.real(folder).pathComponents
      if file.count > base.count && file.starts(with: base) {
        return (folder, file.dropFirst(base.count).joined(separator: "/"))
      }
    }
    throw failure(
      node,
      "\(target) isn't in one of the launch's stores: at launch, EDIT edits a file in one "
        + "(${store.<name>}/…)")
  }

  /// A path with the links in the part of it that's there followed (`/var` is
  /// `/private/var`), the rest as written: a store's folder and a target in it compare
  /// alike however each was written.
  static func real(_ url: URL) -> URL {
    var existing = url.standardizedFileURL
    var rest: [String] = []
    while existing.path(percentEncoded: false) != "/",
      !FileManager.default.fileExists(atPath: existing.path(percentEncoded: false))
    {
      rest.insert(existing.lastPathComponent, at: 0)
      existing = existing.deletingLastPathComponent()
    }
    var resolved = URL(
      fileURLWithPath: realpath(existing.path(percentEncoded: false), nil).map { pointer in
        defer { free(pointer) }
        return String(cString: pointer)
      } ?? existing.path(percentEncoded: false))
    for part in rest { resolved.append(path: part) }
    return resolved
  }
}
