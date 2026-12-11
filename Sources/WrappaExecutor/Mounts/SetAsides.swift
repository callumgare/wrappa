import Darwin
import Foundation
import WrappaExtensionKit

/// Where a launch records what it set aside, so a launch a crash ended has it put back by
/// the next: a store's `set-asides/` folder, beside its `contents/`, and the launch's
/// session folder, whose `session.lock` says whether the launch that wrote an entry is
/// still running (docs/wrappfile/stores.md § "Where each lives").
package struct SetAsideJournal: Sendable {
  /// The store's `set-asides/` folder.
  package var folder: URL
  /// The launch's session folder.
  package var session: URL

  package init(folder: URL, session: URL) {
    self.folder = folder
    self.session = session
  }
}

/// What a mount type's place steps had set aside: each moved beside where it was, on the
/// same volume, and put back once the mount's last remove step has run, whatever
/// happened. At launch each is recorded in its store's journal first, and the entry
/// cleared once it's put back.
///
/// docs/extensions/extension-protocol.md § "`set-aside`: moving a target's contents aside"
package actor SetAsides {
  private var moved: [(original: URL, aside: URL, entry: URL?)] = []

  package init() {}

  /// What an entry of a journal records.
  static let format = "wrappa-set-aside/1"
  /// The name a set-aside sibling's has after its original's.
  static let marker = ".wrappa-set-aside-"

  /// Whether a path a handler asked to set aside names a place: absolute, and its last
  /// component a name, never `.`, `..` or empty (`/a/b/`), which would name the folder
  /// above, or the one itself by another spelling.
  package static func namesAPlace(_ path: String) -> Bool {
    guard path.hasPrefix("/") else { return false }
    let last = path.split(separator: "/", omittingEmptySubsequences: false).last ?? ""
    return ![".", "..", ""].contains(last)
  }

  /// Moves what's at a path aside, so the path is free; nothing there is free already.
  /// With a journal, it's recorded there before it's moved.
  package func setAside(_ path: URL, journal: SetAsideJournal? = nil) throws {
    var info = stat()
    guard lstat(path.path(percentEncoded: false), &info) == 0 else { return }
    let id = UUID().uuidString
    let aside = path.deletingLastPathComponent().appending(
      path: ".\(path.lastPathComponent)\(Self.marker)\(id)")
    var entry: URL?
    if let journal {
      entry = try Self.record(path, aside: aside, id: id, in: journal)
    }
    do {
      try FileManager.default.moveItem(at: path, to: aside)
    } catch {
      if let entry { try? FileManager.default.removeItem(at: entry) }
      throw error
    }
    moved.append((path, aside, entry))
  }

  /// Puts each back, newest first, in place of whatever is at its path now: what failed,
  /// each a message. Each one put back has its journal entry cleared; one that couldn't be
  /// keeps it, for the next launch to try.
  package func putBack() -> [String] {
    var failed: [String] = []
    for (original, aside, entry) in moved.reversed() {
      switch Self.putBack(aside, at: original) {
      case .back: break
      case .failed(let problem):
        failed.append(problem)
        continue
      case .onAnotherDevice(let found):
        failed.append(Self.stillAside(original, aside, found))
        continue
      }
      if let entry { try? FileManager.default.removeItem(at: entry) }
    }
    moved = []
    return failed
  }

  /// What putting one back came to.
  enum PutBack: Equatable {
    case back
    /// What failed.
    case failed(String)
    /// What's at its original path is, or holds, the path given, on another volume:
    /// nothing was removed, and it's still set aside.
    case onAnotherDevice(String)
  }

  /// Puts one back: what's at its original path removed, never crossing onto another
  /// volume, then it renamed there.
  static func putBack(
    _ aside: URL, at original: URL, device: OneDeviceRemoval.Device = OneDeviceRemoval.device
  ) -> PutBack {
    let path = original.path(percentEncoded: false)
    var info = stat()
    if lstat(path, &info) == 0 {
      do {
        try OneDeviceRemoval.remove(path, device: device)
      } catch let found as OneDeviceRemoval.OnAnotherDevice {
        return .onAnotherDevice(found.path)
      } catch {
        return .failed("\(path) couldn't be cleared to put back what was set aside: \(error)")
      }
    }
    do {
      try FileManager.default.moveItem(at: aside, to: original)
    } catch {
      return .failed(
        "what was set aside at \(path) couldn't be put back: \(error.localizedDescription)")
    }
    return .back
  }

  /// Why one is still set aside: what's at its path is on another volume, or holds one.
  static func stillAside(_ original: URL, _ aside: URL, _ found: String) -> String {
    let path = original.path(percentEncoded: false)
    return "\(path) is still set aside at \(aside.path(percentEncoded: false)): \(found) is on "
      + "another volume (a mount point left attached), so what's at \(path) isn't removed to "
      + "put it back"
  }

  /// Writes a journal entry, whole, before what it records is moved: written beside under
  /// a hidden name, then renamed, so a crash never leaves half an entry.
  private static func record(_ original: URL, aside: URL, id: String, in journal: SetAsideJournal)
    throws -> URL
  {
    try FileManager.default.createDirectory(at: journal.folder, withIntermediateDirectories: true)
    let entry = journal.folder.appending(path: "\(id).json")
    let making = journal.folder.appending(path: ".\(id).json")
    let json: JSONValue = [
      "format": .string(format), "original": .string(original.path(percentEncoded: false)),
      "aside": .string(aside.path(percentEncoded: false)),
      "session": .string(journal.session.path(percentEncoded: false)),
    ]
    try Data((json.jsonText + "\n").utf8).write(to: making)
    try FileManager.default.moveItem(at: making, to: entry)
    return entry
  }

  /// Puts back what a launch a crash ended had set aside in a store, as its journal
  /// records: each entry whose launch isn't still running (its session's `session.lock`
  /// held), its set-aside sibling put in place of whatever is at its original path, then
  /// the entry cleared. An entry whose sibling is gone has nothing to put back, and is
  /// cleared. `contents` is the store's folder, which each path must be in. What's at an
  /// original path that is, or holds, a mount point (`device` says) isn't removed, and its
  /// entry is kept. What was done and what failed, each a line for the launch's log.
  package static func recover(
    _ journal: URL, contents: URL, device: OneDeviceRemoval.Device = OneDeviceRemoval.device
  ) -> [String] {
    let names =
      (try? FileManager.default.contentsOfDirectory(atPath: journal.path(percentEncoded: false)))
      ?? []
    var lines: [String] = []
    let base = Access.realPath(contents).pathComponents
    for name in names.sorted() where name.hasSuffix(".json") && !name.hasPrefix(".") {
      let entry = journal.appending(path: name)
      guard let data = try? Data(contentsOf: entry),
        let json = try? JSONDecoder().decode(JSONValue.self, from: data),
        json["format"]?.stringValue == format, let original = json["original"]?.stringValue,
        let aside = json["aside"]?.stringValue
      else {
        lines.append("the set-aside record \(name) can't be read, so it's left as it is")
        continue
      }
      if let session = json["session"]?.stringValue, sessionRunning(session) { continue }
      let originalURL = URL(fileURLWithPath: original)
      let asideURL = URL(fileURLWithPath: aside)
      // Only a sibling named as wrappa names one, in the store's folder or the folder
      // itself (which a launch no longer sets aside, but an older one's record may name),
      // is put back.
      let inStore = Access.realPath(originalURL.deletingLastPathComponent())
        .appending(path: originalURL.lastPathComponent).pathComponents.starts(with: base)
      guard namesAPlace(original), inStore,
        asideURL.deletingLastPathComponent().standardizedFileURL
          == originalURL.deletingLastPathComponent().standardizedFileURL,
        asideURL.lastPathComponent.hasPrefix(".\(originalURL.lastPathComponent)\(marker)")
      else {
        lines.append(
          "the set-aside record \(name) names \(original), which isn't in its store's folder, "
            + "so it's left as it is")
        continue
      }
      var info = stat()
      if lstat(aside, &info) != 0 {
        try? FileManager.default.removeItem(at: entry)
        continue
      }
      switch putBack(asideURL, at: originalURL, device: device) {
      case .back: break
      case .failed(let problem):
        lines.append("a launch that ended early set \(original) aside: \(problem)")
        continue
      case .onAnotherDevice(let found):
        lines.append(
          "warning: a launch that ended early set \(original) aside, and "
            + stillAside(originalURL, asideURL, found))
        continue
      }
      try? FileManager.default.removeItem(at: entry)
      lines.append("put back \(original), which a launch that ended early had set aside")
    }
    return lines
  }

  /// Whether the launch of a session folder is still running: its `session.lock` is held.
  private static func sessionRunning(_ session: String) -> Bool {
    let descriptor = open(session + "/session.lock", O_RDONLY | O_CLOEXEC)
    guard descriptor >= 0 else { return false }
    defer { close(descriptor) }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return true }
    flock(descriptor, LOCK_UN)
    return false
  }
}
