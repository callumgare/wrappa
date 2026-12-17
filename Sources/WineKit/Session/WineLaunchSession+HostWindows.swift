import Foundation

// Which programs' windows go to a host, for a caller's own launcher using `WineHostKit`
// (Sources/WineHostKit/WineHostKit.docc/HostMode.md § "A program's windows in the app's own").
extension WineLaunchSession {
  /// Sets the prefix's `HostWindows` (`y` or `n`): with `programs` nil, every program's
  /// (`HKCU\Software\Wine\Mac Driver`), else each exe's alone
  /// (`HKCU\Software\Wine\AppDefaults\<exe>\Mac Driver`), overriding it. A program whose
  /// `HostWindows` is on, given the host's `WINEMAC_HOST_SERVICE`, hands its windows to the
  /// host; one whose host isn't listening is the plain driver. Kept in the shadow, as any
  /// write to the prefix's registry is. Refused without `app-embedded`, and while Wine runs.
  ///
  /// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "A program's windows in the app's own" - the wiring
  public func sendWindowsToHost(_ on: Bool = true, programs: [String]? = nil) throws {
    guard installation.features.contains(.appEmbedded) else {
      throw WineError(
        "Wine \(record.wine.version) hasn't app-embedded, so a host can't show its programs' "
          + "windows")
    }
    try refuseWhileWineRuns("choosing which programs' windows go to the host")
    var registry = try PrefixRegistry(prefix: place.prefix)
    let value = RegistryData.string(on ? "y" : "n")
    if let programs {
      for name in programs {
        try registry.set(
          #"HKCU\Software\Wine\AppDefaults\"# + name + #"\Mac Driver"#, "HostWindows", value)
      }
    } else {
      try registry.set(#"HKCU\Software\Wine\Mac Driver"#, "HostWindows", value)
    }
    try registry.write(to: place.prefix, roots: [.user])
  }
}
