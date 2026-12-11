import Foundation

/// What Wine writes about the Mac it runs on and the session it's in: removed by packing,
/// and taken by a registry layer only by naming it
/// (docs/modules/wine.md § "Per-session and per-Mac keys").
public enum PerSessionKeys {
  /// Whole keys, with everything beneath them and, under `Software`, their 32-bit views.
  public static let keys: [String] = [
    "HKCU\\Software\\Wine\\Fonts\\Cache",
    "HKCU\\Software\\Wine\\Fonts\\External Fonts",
    "HKLM\\Software\\Wine\\Fonts\\External Fonts",
    "HKLM\\System\\CurrentControlSet\\Control\\ComputerName\\ComputerName",
    "HKLM\\System\\CurrentControlSet\\Control\\ComputerName\\ActiveComputerName",
    "HKLM\\System\\CurrentControlSet\\Control\\Video",
    "HKLM\\System\\CurrentControlSet\\Enum\\DISPLAY",
    "HKLM\\System\\CurrentControlSet\\Enum\\PCI",
    "HKLM\\Software\\Microsoft\\Windows\\CurrentVersion\\MMDevices",
    "HKCU\\Software\\Wine\\Drivers\\winecoreaudio.drv",
    "HKLM\\System\\MountedDevices",
    "HKLM\\System\\CurrentControlSet\\Enum\\HID",
    "HKLM\\System\\CurrentControlSet\\Enum\\USB",
    "HKLM\\System\\CurrentControlSet\\Enum\\WINEBUS",
    "HKLM\\System\\CurrentControlSet\\Enum\\SCSI",
    "HKLM\\System\\CurrentControlSet\\Enum\\STORAGE",
    "HKCU\\Volatile Environment",
  ]

  /// Single values, by key and name.
  public static let values: [(key: String, name: String)] = [
    ("HKLM\\System\\CurrentControlSet\\Services\\Tcpip\\Parameters", "Hostname"),
    ("HKLM\\System\\CurrentControlSet\\Services\\Tcpip\\Parameters", "NV Hostname"),
  ]

  /// The value packing removes and the module's `identity.reg` gives back.
  public static let machineGuid = (
    key: "HKLM\\Software\\Microsoft\\Cryptography", name: "MachineGuid"
  )

  /// The keys whose values are fonts, of which those at a path outside the prefix are the
  /// Mac's.
  public static let fontKeys: [String] = [
    "HKLM\\Software\\Microsoft\\Windows NT\\CurrentVersion\\Fonts",
    "HKLM\\Software\\Microsoft\\Windows\\CurrentVersion\\Fonts",
  ]

  /// A key's 32-bit view: under `<root>\Software\Wow6432Node\` for a key under
  /// `<root>\Software\`, and none for any other (docs/modules/wine.md § "Registry layers").
  public static func view32(of path: String) -> String? {
    let parts = canonical(path).split(separator: "\\").map(String.init)
    let software = parts.first == "HKU" ? 2 : 1
    guard parts.count > software, parts[software].lowercased() == "software" else { return nil }
    if parts.count > software + 1 && parts[software + 1].lowercased() == "wow6432node" {
      return nil
    }
    return (parts[...software] + ["Wow6432Node"] + parts[(software + 1)...])
      .joined(separator: "\\")
  }

  /// A path and its 32-bit view, if it has one.
  static func withView(_ path: String) -> [String] {
    [path] + (view32(of: path).map { [$0] } ?? [])
  }

  /// Whether a key is one of the whole keys, or beneath one.
  public static func isPerSessionKey(_ path: String) -> Bool {
    let full = controlSet(canonical(path))
    return keys.map(controlSet).flatMap(withView).contains { RegistryPath.isAtOrUnder(full, $0) }
  }

  /// Whether a value is the Mac's or the session's, by its key, its name and its data:
  /// in a per-session key, one of the single values, or a font at a path outside the
  /// prefix. `MachineGuid` is too, when `includingIdentity`.
  public static func isPerSession(
    key path: String, value: RegistryValue, includingIdentity: Bool = false
  ) -> Bool {
    let full = controlSet(canonical(path))
    if isPerSessionKey(full) { return true }
    let singles = values + (includingIdentity ? [machineGuid] : [])
    for single in singles
    where withView(controlSet(single.key)).contains(where: { RegistryPath.same($0, full) })
      && RegistryPath.sameName(single.name, value.name)
    {
      return true
    }
    if fontKeys.flatMap(withView).contains(where: { RegistryPath.same($0, full) }),
      let text = value.data.text, isOutsidePrefix(text)
    {
      return true
    }
    return false
  }

  /// Whether a path a font's value holds is outside the prefix: a Mac path, `Z:\`, or
  /// `\\?\unix\`.
  static func isOutsidePrefix(_ text: String) -> Bool {
    text.hasPrefix("/") || text.lowercased().hasPrefix("z:\\")
      || text.lowercased().hasPrefix("\\\\?\\unix\\")
  }

  /// Whether a value's data holds a home folder, as a Mac path, a `Z:\` one or a
  /// `\\?\unix\` one, matched without case and as a whole folder only.
  public static func holds(home: String, in data: RegistryData) -> Bool {
    let texts: [String]
    switch data {
    case .string(let text), .expandString(let text): texts = [text]
    case .multiString(let parts): texts = parts
    default: texts = []
    }
    var home = home
    while home.hasSuffix("/") { home.removeLast() }
    guard !home.isEmpty else { return false }
    let windows = home.replacingOccurrences(of: "/", with: "\\")
    let forms = [home, "Z:" + windows, "\\\\?\\unix" + windows].map { $0.lowercased() }
    return texts.contains { text in
      let lower = text.lowercased()
      return forms.contains { form in
        var start = lower.startIndex
        while let range = lower.range(of: form, range: start..<lower.endIndex) {
          let after = range.upperBound
          if after == lower.endIndex || lower[after] == "/" || lower[after] == "\\" {
            return true
          }
          start = lower.index(after: range.lowerBound)
        }
        return false
      }
    }
  }

  /// A full path with its root written as the module writes it (`HKCU\…`).
  static func canonical(_ path: String) -> String {
    guard let (root, rest) = RegistryRoot.split(path) else { return path }
    return root.full(rest)
  }

  /// `HKLM\System\CurrentControlSet` is a link to `ControlSet001`, which Wine's
  /// `system.reg` holds its keys under, so a path through the link is the set's
  /// (docs/modules/wine.md § "Per-session and per-Mac keys" - CurrentControlSet is ControlSet001).
  static func controlSet(_ path: String) -> String {
    let link = "HKLM\\System\\CurrentControlSet"
    let lower = path.lowercased()
    guard lower == link.lowercased() || lower.hasPrefix(link.lowercased() + "\\") else {
      return path
    }
    return "HKLM\\System\\ControlSet001" + path.dropFirst(link.count)
  }

  /// Packing's clean-up of the registry: every per-session and per-Mac key and value,
  /// `MachineGuid`, and any value holding the packing Mac's home folder
  /// (docs/modules/wine.md § "Packing").
  public static func removeForPacking(from registry: inout PrefixRegistry, home: String) {
    registry.removeKeys { isPerSessionKey($0) }
    registry.removeValues { key, value in
      isPerSession(key: key, value: value, includingIdentity: true)
        || holds(home: home, in: value.data)
    }
  }
}

extension RegistryData {
  /// The data's text, for a string of any kind.
  var text: String? {
    switch self {
    case .string(let text), .expandString(let text): text
    default: nil
    }
  }
}
