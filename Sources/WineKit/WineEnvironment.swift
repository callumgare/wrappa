import Foundation

/// Where Wine is and what it runs on: the app's `Contents` (the tree, at build), its
/// prefix, and the version's features.
public struct WineInstallation: Sendable, Equatable {
  /// When Wine runs: building the app, or a launch of it.
  public enum Phase: String, Sendable {
    case build, launch
  }

  /// The app's `Contents`, or at build the tree, which holds `SharedSupport/wine`.
  public var contents: URL
  /// The prefix: `SharedSupport/wine-prefix` in the tree at build, the attached image's
  /// mount point at launch.
  public var prefix: URL
  /// What the app's version of Wine has.
  public var features: Set<WineFeature>
  /// Whether Wine runs at build or at launch.
  public var phase: Phase

  /// Wine in `contents`, its prefix at `prefix`.
  public init(contents: URL, prefix: URL, features: Set<WineFeature>, phase: Phase) {
    self.contents = contents
    self.prefix = prefix
    self.features = features
    self.phase = phase
  }

  /// `SharedSupport`.
  public var sharedSupport: URL {
    contents.appending(path: "SharedSupport", directoryHint: .isDirectory)
  }
  /// Wine's own folder, the build's archive as `wine-mac-builds` lays it out.
  public var wine: URL { sharedSupport.appending(path: "wine", directoryHint: .isDirectory) }
  /// Wine's `bin/wine`.
  public var wineProgram: URL { wine.appending(path: "bin/wine") }
  /// Wine's `bin/wineserver`.
  public var wineserver: URL { wine.appending(path: "bin/wineserver") }
  /// Wine's `bin/wine64`, which a version may ship.
  public var wine64: URL { wine.appending(path: "bin/wine64") }
}

/// The environment every Wine process gets (docs/modules/wine/running-programs.md § "Running programs").
public enum WineEnvironment {
  /// What a message box's text reaches the log with.
  public static let debugChannels = "-all,err+all,trace+msgbox"
  /// GStreamer's registry's name in the store that keeps it.
  public static let gstreamerRegistryName = "registry.x86_64.bin"

  /// The environment for a Wine process.
  ///
  /// - Parameters:
  ///   - installation: the Wine it runs.
  ///   - inherited: what it would otherwise be given: a step's, or the launch's.
  ///   - gstreamerStore: the folder GStreamer's registry is kept in (the `gstreamer`
  ///     store at launch, `gstreamer-build` at build).
  ///   - variables: a caller's own, added last, so they override what `WineKit` sets,
  ///     `WINEMAC_*` and `DYLD_*` included, as the caller is trusted; never `WINEPREFIX`
  ///     or `USER`, which say whose prefix it is.
  ///   - plugins: a caller's in-process plugins, given through `WINEMAC_PLUGINS` with
  ///     `plugin-hook`.
  ///   - accessory: at launch, keeps the program, and what it starts, as an accessory
  ///     (`WINEMAC_ACTIVATION_POLICY=accessory`, with `activation-policy`), for a program
  ///     other than the main one; at build every program is one.
  public static func make(
    for installation: WineInstallation, inherited: [String: String] = [:],
    gstreamerStore: URL? = nil, variables: [String: String] = [:], plugins: [URL] = [],
    accessory: Bool = false
  ) -> [String: String] {
    var environment = inherited.filter { !isLeftOut($0.key) }
    let gstreamer = installation.wine.appending(path: "lib/GStreamer.framework/Versions/1.0")
    environment["WINEPREFIX"] = path(installation.prefix)
    environment["USER"] = WinePrefix.user
    environment["GST_PLUGIN_SYSTEM_PATH"] = path(gstreamer.appending(path: "lib/gstreamer-1.0"))
    environment["GST_PLUGIN_SCANNER"] = path(
      gstreamer.appending(path: "libexec/gstreamer-1.0/gst-plugin-scanner"))
    if let gstreamerStore {
      environment["GST_REGISTRY"] = path(gstreamerStore.appending(path: gstreamerRegistryName))
    }
    environment["WINEDEBUG"] = debugChannels
    if installation.features.contains(.msync) {
      environment["WINEMSYNC"] = "1"
      environment["WINEESYNC"] = "1"
    }
    let dxmt = installation.sharedSupport.appending(path: "dxmt", directoryHint: .isDirectory)
    var isFolder: ObjCBool = false
    if FileManager.default.fileExists(atPath: path(dxmt), isDirectory: &isFolder),
      isFolder.boolValue
    {
      environment["WINEDLLPATH_DXMT"] = path(dxmt)
    }
    if installation.phase == .build || accessory,
      installation.features.contains(.activationPolicy)
    {
      environment["WINEMAC_ACTIVATION_POLICY"] = "accessory"
    }
    if installation.features.contains(.pluginHook) && !plugins.isEmpty {
      environment["WINEMAC_PLUGINS"] = plugins.map(path).joined(separator: ":")
    }
    for (name, value) in variables where name != "WINEPREFIX" && name != "USER" {
      environment[name] = value
    }
    return environment
  }

  /// Whether a variable from what would be passed on is left out: every `DYLD_*`, every
  /// `WINE*` the module doesn't set, Vulkan's three driver variables, and GStreamer's.
  static func isLeftOut(_ name: String) -> Bool {
    if name.hasPrefix("DYLD_") { return true }
    if name.hasPrefix("WINE") { return true }
    if ["VK_DRIVER_FILES", "VK_ICD_FILENAMES", "VK_ADD_DRIVER_FILES"].contains(name) {
      return true
    }
    if ["GST_PLUGIN_PATH", "GST_PLUGIN_SYSTEM_PATH", "GST_PLUGIN_SCANNER"].contains(name) {
      return true
    }
    return name.hasPrefix("GST_REGISTRY")
  }

  static func path(_ url: URL) -> String {
    url.path(percentEncoded: false).trimmingSuffix("/")
  }
}

extension String {
  func trimmingSuffix(_ suffix: String) -> String {
    count > suffix.count && hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
  }
}

/// The prefix's fixed facts.
public enum WinePrefix {
  /// The Windows user every Wine process is given.
  ///
  /// docs/modules/wine/prefix.md § "The Windows user"
  public static let user = "wrappa"
}
