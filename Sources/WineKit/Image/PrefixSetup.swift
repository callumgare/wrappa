import DiskImages
import Foundation

/// What `WINE::PREFIX --create` does to a prefix once `wineboot` has made it: its
/// defaults, every letter but C: blocked, every link out of it removed, and the `app` link
/// beside it.
///
/// docs/modules/wine/prefix.md § "The prefix"
public enum PrefixSetup {
  /// The values written into the registry, each a key's full path, a value's name and
  /// its data.
  public static let defaults: [(key: String, name: String, data: RegistryData)] = [
    ("HKCU\\Software\\Wine\\X11 Driver", "EmulateModeset", .string("Y")),
    ("HKCU\\Software\\Wine\\WineDbg", "ShowCrashDialog", .dword(0)),
    ("HKCU\\Software\\Wine\\DllOverrides", "winemenubuilder.exe", .string("")),
  ]

  /// What a blocked letter's links lead to: a name nothing has.
  public static let blocked = "blocked"

  /// The link beside the prefix through which a drive's link reaches the rest of the app.
  public static let appLinkName = "app"

  /// Everything after `wineboot`, in order.
  ///
  /// - Parameters:
  ///   - prefix: the prefix's folder.
  ///   - sharedSupport: the folder the prefix is in, where the `app` link goes.
  public static func finish(prefix: URL, sharedSupport: URL) throws {
    try writeDefaults(into: prefix)
    try removeLinksOut(of: prefix)
    try blockLetters(in: prefix)
    try placeAppLink(in: sharedSupport)
  }

  /// The defaults, written into the registry's files directly.
  public static func writeDefaults(into prefix: URL) throws {
    var registry = try PrefixRegistry(prefix: prefix)
    for value in defaults {
      try registry.set(value.key, value.name, value.data)
    }
    try registry.write(to: prefix, roots: [.user])
  }

  /// Every letter but C:, at both `x:` and `x::`, linked to `blocked`, so Wine takes it
  /// as in use and finds no drive at it.
  public static func blockLetters(in prefix: URL) throws {
    let devices = prefix.appending(path: "dosdevices", directoryHint: .isDirectory)
    let manager = FileManager.default
    try manager.createDirectory(at: devices, withIntermediateDirectories: true)
    for scalar in UnicodeScalar("a").value...UnicodeScalar("z").value where scalar != 0x63 {
      let letter = String(UnicodeScalar(scalar)!)
      for name in ["\(letter):", "\(letter)::"] {
        let link = devices.appending(path: name).path(percentEncoded: false)
        if (try? manager.destinationOfSymbolicLink(atPath: link)) != nil
          || manager.fileExists(atPath: link)
        {
          try manager.removeItem(atPath: link)
        }
        try manager.createSymbolicLink(atPath: link, withDestinationPath: blocked)
      }
    }
  }

  /// Every link whose target, followed from where it is, leads outside the prefix's
  /// folder, removed; one under `drive_c/users/` replaced by an empty folder of its name.
  /// The paths removed, from the prefix.
  @discardableResult
  public static func removeLinksOut(of prefix: URL) throws -> [String] {
    let root = MacPath.realText(prefix)
    let manager = FileManager.default
    var removed: [String] = []
    guard let walker = manager.enumerator(atPath: prefix.path(percentEncoded: false)) else {
      return []
    }
    var links: [String] = []
    while let relative = walker.nextObject() as? String {
      let path = prefix.appending(path: relative).path(percentEncoded: false)
      if (try? manager.destinationOfSymbolicLink(atPath: path)) != nil { links.append(relative) }
    }
    for relative in links {
      let link = prefix.appending(path: relative)
      let path = link.path(percentEncoded: false)
      guard let target = try? manager.destinationOfSymbolicLink(atPath: path) else { continue }
      let followed =
        target.hasPrefix("/")
        ? URL(fileURLWithPath: target)
        : link.deletingLastPathComponent().appending(path: target)
      // The folders on the way followed as the kernel would, the last part as written:
      // both sides real paths, so `/var` and `/private/var` agree.
      let written = MacPath.normalized(followed)
      let resolved =
        written.path(percentEncoded: false) == "/"
        ? "/"
        : MacPath.realText(written.deletingLastPathComponent()) + "/"
          + written.lastPathComponent
      let inside = resolved == root || resolved.hasPrefix(root.hasSuffix("/") ? root : root + "/")
      // A link already blocking a letter leads nowhere, so it stays.
      if inside || target == blocked { continue }
      try manager.removeItem(at: link)
      removed.append(relative)
      if relative.hasPrefix("drive_c/users/") {
        try manager.createDirectory(at: link, withIntermediateDirectories: true)
      }
    }
    return removed.sorted()
  }

  /// `SharedSupport/app`, a link to `..`.
  public static func placeAppLink(in sharedSupport: URL) throws {
    let link = sharedSupport.appending(path: appLinkName).path(percentEncoded: false)
    let manager = FileManager.default
    if (try? manager.destinationOfSymbolicLink(atPath: link)) != nil
      || manager.fileExists(atPath: link)
    {
      try manager.removeItem(atPath: link)
    }
    try manager.createSymbolicLink(atPath: link, withDestinationPath: "..")
  }

  /// What a prefix is seeded with before `wineboot` for Wine's null graphics driver, so
  /// no window can open: `user.reg` naming it, for `WRAPPA_TEST_WINE_GRAPHICS=null`.
  /// docs/testing.md § "testcore and the modules' stand-ins"
  public static func seedNullDriver(_ prefix: URL) throws {
    try FileManager.default.createDirectory(at: prefix, withIntermediateDirectories: true)
    var registry = PrefixRegistry()
    try registry.set("HKCU\\Software\\Wine\\Drivers", "Graphics", .string("null"))
    try registry.write(to: prefix, roots: [.user])
  }
}
