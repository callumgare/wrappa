import Darwin
import Foundation
import WrappaExtensionKit

/// Writing the app's `Info.plist` (docs/wrapp/instructions/app.md § "APP" - it isn't a
/// step: the build writes its values into the app's `Info.plist`).
enum InfoPlist {
  /// The lowest macOS the launcher runs on.
  static let minimumSystemVersion = "15.0"

  /// Merges keys into `Contents/Info.plist`, given as the real path to write. One the tree
  /// already has keeps its other keys and its format (XML for OpenStep, which can't be
  /// written); `replacing`'s are set, `removing`'s
  /// removed, and the other keys a bundle needs set only when missing:
  /// `CFBundlePackageType`, `CFBundleInfoDictionaryVersion`, and `LSMinimumSystemVersion`,
  /// raised to 15.0 when it's lower, compared as a version.
  static func merge(into file: URL, replacing keys: [String: String], removing: [String] = [])
    throws
  {
    var plist: [String: Any] = [:]
    var format = PropertyListSerialization.PropertyListFormat.xml
    if let data = try? Data(contentsOf: file),
      let existing = try PropertyListSerialization.propertyList(
        from: data, options: [], format: &format) as? [String: Any]
    {
      plist = existing
    }
    // docs/wrapp/instructions/app.md § "APP" - OpenStep can be read but not written.
    if format == .openStep { format = .xml }
    for key in removing { plist[key] = nil }
    for (key, value) in keys { plist[key] = value }
    if plist["CFBundlePackageType"] == nil { plist["CFBundlePackageType"] = "APPL" }
    if plist["CFBundleInfoDictionaryVersion"] == nil {
      plist["CFBundleInfoDictionaryVersion"] = "6.0"
    }
    let minimum = plist["LSMinimumSystemVersion"] as? String
    if minimum.map({ isLower($0, than: minimumSystemVersion) }) ?? true {
      plist["LSMinimumSystemVersion"] = minimumSystemVersion
    }
    let data = try PropertyListSerialization.data(
      fromPropertyList: plist, format: format, options: 0)
    try data.write(to: file)
  }

  /// Whether a version is lower than another, compared part by part as numbers (`10.13` is
  /// lower than `15.0`); one that isn't a version counts as lower.
  static func isLower(_ version: String, than other: String) -> Bool {
    func parts(_ text: String) -> [Int]? {
      let parts = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
      return parts.contains(nil) || parts.isEmpty ? nil : parts.compactMap { $0 }
    }
    guard let one = parts(version), let two = parts(other) else { return true }
    for index in 0..<max(one.count, two.count) {
      let (mine, theirs) = (index < one.count ? one[index] : 0, index < two.count ? two[index] : 0)
      if mine != theirs { return mine < theirs }
    }
    return false
  }
}

/// Signing the app, from the inside out, with `/usr/bin/codesign`, which macOS has
/// without Xcode (docs/cli/build.md § "Signing").
enum Signing {
  /// `executable` is the app's, from `Contents/`: wrappa's launcher, or
  /// `APP --executable`'s program.
  static func sign(
    app: URL, entitlements: [String], signing: BuildRequest.Signing,
    executable executablePath: String = "MacOS/\(Builder.launcherName)"
  ) throws {
    let entitlementsFile = app.deletingLastPathComponent()
      .appending(path: ".wrappa-entitlements.plist")
    var dictionary: [String: Any] = [:]
    for entitlement in entitlements { dictionary[entitlement] = true }
    try PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0)
      .write(to: entitlementsFile)
    defer { try? FileManager.default.removeItem(at: entitlementsFile) }

    // Everything executable in the tree, then the app's executable, then the app, which
    // seals the tree, the launch and Info.plist. Deepest first, so a bundle inside is
    // signed before what holds it.
    let contents = app.appending(path: "Contents")
    let executable = contents.appending(path: executablePath)
    // docs/cli/build.md § "Signing" - what codesign refuses in a bundle as detritus is removed
    // first: a disk image `hdiutil` made has Finder information.
    removeDetritus(in: app)
    // codesign counts whatever is in MacOS/ as code, so a script there is signed too; a
    // bundle inside (an app, a framework) is signed as one, after what's in it.
    let programs =
      try machOFiles(in: contents) + executableFiles(in: contents.appending(path: "MacOS"))
      + bundles(in: contents)
    var seen: Set<String> = [Access.realPathText(executable, followingLast: false)]
    let inside =
      programs
      .filter { seen.insert(Access.realPathText($0, followingLast: false)).inserted }
      .sorted { $0.pathComponents.count > $1.pathComponents.count }
    // docs/cli/build.md § "Signing" - a bundle wrappa adds itself, and what's in it, is signed
    // with no entitlements: the `.wap` file's are the app's own programs'.
    let wrappasOwn = try bundles(in: contents).filter(isWrappasOwn)
      .map { Access.realPath($0, followingLast: false).pathComponents }
    for file in inside {
      let components = Access.realPath(file, followingLast: false).pathComponents
      // docs/cli/build.md § "Signing" - a library is given none, as codesign puts entitlements
      // in a program only.
      let library = MachOSignature.isLibrary(file)
      let entitled = !wrappasOwn.contains { components.starts(with: $0) } && !library
      // In an ad hoc build, a file that already has what it would be given is left as it
      // is, so it keeps sharing its blocks with its clones, as long as its signature still
      // matches its contents: one a RUN or an EDIT changed since it was signed is signed
      // again, or macOS would refuse it. That's a program signed ad hoc with exactly the
      // entitlements it would be given, or a library signed by anyone, as an ad hoc app's
      // programs load one whoever signed it.
      if signing == .adHoc,
        library
          ? MachOSignature.isSignedByCodesign(file)
          : MachOSignature.adHocEntitlements(of: file) == (entitled ? Set(entitlements) : []),
        MachOSignature.isValid(file)
      {
        continue
      }
      try codesign(file, entitlements: entitled ? entitlementsFile : nil, signing: signing)
    }
    for file in [executable, app] {
      try codesign(file, entitlements: entitlementsFile, signing: signing)
    }
  }

  /// The extended attributes codesign refuses on a file in a bundle it seals.
  static let detritus = ["com.apple.FinderInfo", "com.apple.ResourceFork"]

  /// Removes ``detritus`` from everything in a folder, the folder too, links left alone.
  static func removeDetritus(in folder: URL) {
    var paths = [folder.path(percentEncoded: false)]
    if let enumerator = FileManager.default.enumerator(atPath: paths[0]) {
      for case let relative as String in enumerator {
        paths.append((paths[0] as NSString).appendingPathComponent(relative))
      }
    }
    for path in paths {
      for name in detritus { removexattr(path, name, XATTR_NOFOLLOW) }
    }
  }

  /// The bundles inside a folder that codesign signs as one: apps, frameworks, plug-ins
  /// and XPC services.
  static func bundles(in folder: URL) throws -> [URL] {
    guard
      let enumerator = FileManager.default.enumerator(
        at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    else { return [] }
    var found: [URL] = []
    for case let url as URL in enumerator
    where ["app", "framework", "bundle", "xpc", "appex", "plugin"].contains(url.pathExtension) {
      let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      if values.isDirectory == true && values.isSymbolicLink != true {
        found.append(url)
      }
    }
    return found
  }

  /// The start of the bundle identifier of a bundle wrappa adds to an app itself (a core
  /// module's, such as the rosetta module's helper): wrappa's own.
  static let wrappasOwnIdentifierPrefix = "cafe.cals.wrappa."

  /// Whether a bundle is one wrappa adds itself, by its `Info.plist`'s identifier.
  static func isWrappasOwn(_ bundle: URL) -> Bool {
    let plist = bundle.appending(path: "Contents/Info.plist")
    guard let data = try? Data(contentsOf: plist),
      let info = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any],
      let identifier = info["CFBundleIdentifier"] as? String
    else { return false }
    return identifier.hasPrefix(wrappasOwnIdentifierPrefix)
  }

  /// Signs one file, with the entitlements file given, or none.
  private static func codesign(_ file: URL, entitlements: URL?, signing: BuildRequest.Signing)
    throws
  {
    var arguments = ["--force"]
    if let entitlements {
      arguments += ["--entitlements", entitlements.path(percentEncoded: false)]
    }
    switch signing {
    case .adHoc: arguments += ["--sign", "-"]
    case .identity(let identity):
      arguments += ["--sign", identity, "--options", "runtime", "--timestamp"]
    }
    arguments.append(file.path(percentEncoded: false))
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
    process.arguments = arguments
    let errors = Pipe()
    process.standardError = errors
    process.standardOutput = FileHandle.nullDevice
    try process.run()
    let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      throw WrappaError(
        code: .signingFailed,
        summary:
          "signing \(file.path(percentEncoded: false)) failed: \(message.trimmingCharacters(in: .whitespacesAndNewlines))"
      )
    }
  }

  /// Files in a folder that are Mach-O programs or libraries, by their first bytes.
  static func machOFiles(in folder: URL) throws -> [URL] {
    guard
      let enumerator = FileManager.default.enumerator(
        at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    else { return [] }
    var files: [URL] = []
    for case let url as URL in enumerator {
      let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
      guard values.isRegularFile == true, values.isSymbolicLink != true, isMachO(url) else {
        continue
      }
      files.append(url)
    }
    return files
  }

  /// Executable files directly in a folder.
  static func executableFiles(in folder: URL) throws -> [URL] {
    let manager = FileManager.default
    guard manager.fileExists(atPath: folder.path(percentEncoded: false)) else { return [] }
    return try manager.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: [.isRegularFileKey]
    )
    .filter {
      (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        && manager.isExecutableFile(atPath: $0.path(percentEncoded: false))
    }
  }

  private static let machOMagics: Set<UInt32> = [
    0xfeed_face, 0xfeed_facf, 0xcefa_edfe, 0xcffa_edfe,  // thin, either byte order
    0xcafe_babe, 0xbeba_feca,  // universal
  ]

  private static func isMachO(_ url: URL) -> Bool {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
    defer { try? handle.close() }
    guard let data = try? handle.read(upToCount: 8), data.count == 8 else { return false }
    let magic = data.withUnsafeBytes { $0.load(as: UInt32.self) }
    guard machOMagics.contains(magic) || machOMagics.contains(magic.byteSwapped) else {
      return false
    }
    // A universal binary's magic is a Java class file's too; its next word, the number of
    // architectures, is small, where a class file's version is 45 or more.
    if magic == 0xbeba_feca || magic == 0xcafe_babe {
      let count = data.withUnsafeBytes {
        UInt32(bigEndian: $0.load(fromByteOffset: 4, as: UInt32.self))
      }
      return count > 0 && count < 20
    }
    return true
  }
}
