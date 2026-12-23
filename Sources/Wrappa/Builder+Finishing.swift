import Darwin
import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaRuntime

// The app's icon, and installing the app.

extension Builder {
  /// The app's icon: one in the app's `Resources/` used where it is, any other copied
  /// in, or wrappa's generic icon (docs/wrapp/instructions/app.md § "APP"); and the name
  /// `CFBundleIconName` gives, only for the generic icon, whose asset catalog has it.
  func placeIcon(in contents: URL, tree: AppTree, stages: [String: URL]) throws -> (
    file: String, name: String?
  ) {
    let resources = contents.appending(path: "Resources", directoryHint: .isDirectory)
    try tree.makeFolder(resources)
    if let icon = plan.app.icon {
      let from: URL
      var inApp: String?
      if icon.hasPrefix("/") {
        from = URL(fileURLWithPath: icon)
      } else if let (stage, path) = StagePath.split(icon) {
        // docs/wrapp/paths.md § "`stage://`" - a path in another stage's tree.
        guard let stageTree = stages[stage] else {
          throw WrappaError(
            code: .stepFailed, summary: "the app's icon \(icon): its stage wasn't built")
        }
        from = try AppPath.resolve(AppPath.normalize(path), in: stageTree)
      } else {
        let normalized = try AppPath.normalize(icon)
        from = try AppPath.resolve(normalized, in: contents)
        inApp = normalized
      }
      guard FileManager.default.fileExists(atPath: from.path(percentEncoded: false)) else {
        throw WrappaError.problems([
          Problem(
            check: "file-missing", message: "the app's icon \(icon) isn't there", location: nil)
        ])
      }
      // docs/wrapp/instructions/app.md § "APP" - --icon-checksum: an icon that doesn't
      // match fails the build, with ADD --checksum's code.
      if let checksum = plan.app.iconChecksum {
        do {
          try FileChecksum.verify(Access.realPath(from), matches: checksum)
        } catch {
          throw WrappaError(
            code: .stepFailed,
            summary: "the app's icon \(icon) doesn't match its --icon-checksum: \(error)",
            path: icon)
        }
      }
      // One on the Mac was checked when planned.
      if !icon.hasPrefix("/"), let message = IconFile.warning(for: from, named: icon) {
        events.send(
          .warning, BuildEvent.warningFields(message, at: nil, check: "icon-not-icns"))
      }
      if let inApp, inApp.hasPrefix("Resources/") {
        return (String(inApp.dropFirst("Resources/".count)), nil)
      }
      try place(from, at: resources.appending(path: from.lastPathComponent), tree: tree)
      return (from.lastPathComponent, nil)
    }
    let generic = try LauncherResource.resourcesFolder(
      override: wrappa.configuration.resourceFolder
    )
    .appending(path: "GenericWrappIcon", directoryHint: .isDirectory)
    for file in ["GenericWrappIcon.icns", "Assets.car"] {
      try place(generic.appending(path: file), at: resources.appending(path: file), tree: tree)
    }
    return ("GenericWrappIcon", "GenericWrappIcon")
  }

  /// `installing-started`: where the app goes, whether it's copied to another volume to
  /// get there, and whether an app is there (docs/formats/events.md § "The builder's events").
  func startInstalling(_ destination: URL, from work: URL) -> Timed {
    let path = destination.path(percentEncoded: false)
    var there = stat()
    let replaced = lstat(path, &there) == 0
    var from = stat()
    var to = stat()
    let copies =
      stat(work.path(percentEncoded: false), &from) == 0
      && stat(destination.deletingLastPathComponent().path(percentEncoded: false), &to) == 0
      && from.st_dev != to.st_dev
    emit(
      .installingStarted,
      ["path": .string(path.trimmingSlash), "copies": .bool(copies), "replaced": .bool(replaced)])
    return Timed(events: events, finished: .installingFinished)
  }
}

/// Something the build started that has its finish whatever happens: signing, installing
/// (docs/formats/events.md § "Every start has its finish").
struct Timed {
  let events: EventSink
  let finished: BuildEvent.Kind
  let started = Date()

  /// Its finish: succeeded, or failed with its error, or cancelled.
  func finished(_ error: (any Error)?) {
    var fields: [String: JSONValue] = ["duration": .number(Date().timeIntervalSince(started))]
    switch error {
    case nil: fields["outcome"] = "succeeded"
    case is CancellationError?: fields["outcome"] = "cancelled"
    case let error?:
      fields["outcome"] = "failed"
      fields["error"] = Builder.errorJSON(error)
    }
    events.send(finished, fields)
  }
}

// A tree checked before it's cloned or becomes the app.
extension Builder {
  /// A special file (a FIFO, a socket, a device) left in a tree fails the build where the
  /// tree is cloned, or becomes the app, naming the stage and the file: nothing can copy
  /// one, and an app can't hold one.
  static func checkSpecialFiles(in tree: URL, stage: String) throws {
    let keys: [URLResourceKey] = [.fileResourceTypeKey]
    let special: Set<URLFileResourceType> = [.namedPipe, .socket, .characterSpecial, .blockSpecial]
    guard
      let enumerator = FileManager.default.enumerator(at: tree, includingPropertiesForKeys: keys)
    else { return }
    let base = Access.realPath(tree).path(percentEncoded: false)
    for case let url as URL in enumerator {
      guard let type = try? url.resourceValues(forKeys: Set(keys)).fileResourceType,
        special.contains(type)
      else { continue }
      let path = Access.realPath(url).path(percentEncoded: false)
      let relative = String(path.hasPrefix(base) ? path.dropFirst(base.count) : Substring(path))
        .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
      let named = stage.isEmpty ? "the build's tree" : "the stage \(stage)'s tree"
      throw WrappaError(
        code: .specialFile,
        summary: "\(named) holds \(relative), a special file (a FIFO, socket or device), which "
          + "a tree can't keep: remove it in the step that made it", path: relative)
    }
  }
}
