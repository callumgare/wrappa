import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// An execute step's `downloads` need, checked when the use is planned
// (docs/extensions/extension-protocol.md § "What it needs").
extension Planning {
  /// `downloads`: a path wrappa downloads, allowed as an `ADD` of it is: another stage's
  /// path (`stage://`) has its stage planned, and built before the step.
  mutating func download(
    _ item: JSONValue, useName: String, at location: SourceLocation, checked: inout CheckedNeeds
  ) async -> JSONValue? {
    guard let path = item["path"]?.stringValue, !path.isEmpty else {
      malformedNeed(useName, "a downloads need is {\"path\", \"checksum\"?}", at: location)
      return nil
    }
    if StagePath.split(path) != nil {
      if flow.inLaunch {
        malformedNeed(
          useName, "a launch's downloads are fetched, not \(path): no stage is built then",
          at: location)
        return nil
      }
      guard let written = await stageSource(path, at: location) else { return nil }
      checked.stageSources[written] = written
      return item.setting("path", .string(written))
    }
    if path.contains("://") && mayResolve(path, use: .source) {
      // docs/extensions/extension-points.md § "Downloading" - a registered scheme's path,
      // resolved: one it downloads is its program's to download, wherever the work runs;
      // one it resolves to another path is that path's.
      guard let resolved = await resolvedPath(path, use: .source, at: location) else {
        return nil
      }
      guard let handling = resolved.download else {
        return await download(
          item.setting("path", .string(resolved.path)), useName: useName, at: location,
          checked: &checked)
      }
      guard handling.handler != nil else {
        problems.append(
          Problem(
            check: "wrong-kind",
            message: "\(useName)'s work needs to download \(path), which the block scheme "
              + "\(handling.by) downloads: a code instruction's download is made only by a "
              + "scheme's program", location: location))
        return nil
      }
      checked.handlings.append(handling)
      checked.stores.merge(handling.stores) { first, _ in first }
      checked.stageSources.merge(handling.stageSources) { first, _ in first }
      return item
    }
    if path.contains("://") {
      guard item["checksum"] != nil || access.allowsRequest(path) else {
        problems.append(requestNotAllowed(path, useName: useName, at: location))
        return nil
      }
      return item
    }
    if flow.inLaunch {
      // docs/extensions/extension-protocol.md § "What it needs" - as an ADD of its path,
      // which is build-only: a file of the Mac's is the building Mac's.
      malformedNeed(
        useName,
        "a launch's downloads are fetched, not \(path): a file of the Mac's is read as an "
          + "ADD reads it, which only a build does", at: location)
      return nil
    }
    guard let full = hostPathAllowed(path, item: item, useName: useName, at: location) else {
      return nil
    }
    return item.setting("path", .string(full))
  }
}
