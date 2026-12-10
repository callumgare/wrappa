import Darwin
import Foundation
import WrappaRuntime

/// The folders a launch is found from: the person's home and temporary folder, read from
/// the environment, as launchd sets them for an app, falling back to the account's own.
/// Foundation's `homeDirectoryForCurrentUser` ignores `HOME`, so a test giving the
/// launcher a home of its own couldn't keep it out of the real `~/Library` with it.
package enum LaunchRoots {
  package static func roots(from environment: [String: String]) -> Roots {
    Roots(
      home: URL(fileURLWithPath: home(from: environment), isDirectory: true),
      sharedDownloads: URL(fileURLWithPath: "/Library/Caches/wrappa/downloads", isDirectory: true),
      temporary: URL(fileURLWithPath: temporary(from: environment), isDirectory: true))
  }

  /// `HOME`, if it's an absolute path, or the account's home folder.
  package static func home(from environment: [String: String]) -> String {
    if let home = environment["HOME"], home.hasPrefix("/") { return home }
    if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir {
      return String(cString: directory)
    }
    return NSHomeDirectory()
  }

  /// `TMPDIR`, if it's an absolute path, or the account's temporary folder.
  package static func temporary(from environment: [String: String]) -> String {
    if let folder = environment["TMPDIR"], folder.hasPrefix("/") { return folder }
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
    let length = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
    if length > 0 && length <= buffer.count {
      return String(
        decoding: buffer.prefix(length - 1).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
    return NSTemporaryDirectory()
  }
}

/// The app being launched, as its bundle says: its `Contents/`, bundle id and name.
package struct LaunchApp: Sendable, Equatable {
  package var contents: URL
  /// `CFBundleIdentifier`; the app's folder name without one.
  package var id: String
  /// `CFBundleName`; the app's folder name without one.
  package var name: String

  package init(contents: URL, id: String, name: String) {
    self.contents = contents
    self.id = id
    self.name = name
  }

  /// The app whose `Contents/` folder is `contents`, from its `Info.plist`.
  package static func read(contents: URL) -> LaunchApp {
    let folderName = contents.deletingLastPathComponent().deletingPathExtension().lastPathComponent
    var info: [String: Any] = [:]
    if let data = try? Data(contentsOf: contents.appending(path: "Info.plist")),
      let read = try? PropertyListSerialization.propertyList(from: data, format: nil),
      let dictionary = read as? [String: Any]
    {
      info = dictionary
    }
    func text(_ key: String) -> String? {
      (info[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
    return LaunchApp(
      contents: contents, id: text("CFBundleIdentifier") ?? folderName,
      name: text("CFBundleName") ?? folderName)
  }
}
