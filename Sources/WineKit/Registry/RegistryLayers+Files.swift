import CryptoKit
import Foundation

// Writing a split into the layers' files on disk.
extension RegistryLayers {
  /// Splits into each layer's file on disk under its lock and compare-and-set
  /// ([update]), the split's changes made to the file as read under the lock. Returns the
  /// composition to compare the next split with.
  public static func splitIntoFiles(
    _ registry: PrefixRegistry, from composition: RegistryComposition
  ) throws -> RegistryComposition {
    try checkComposedFiles(registry, from: composition)
    let (splits, next) = split(registry, from: composition)
    for split in splits {
      try update(split.layer.file) { split.applied(to: $0) }
    }
    return next
  }

  /// Refuses a split when a file that held what was composed isn't there: a missing file
  /// is never read as Wine having deleted everything in it, which would empty the layers.
  public static func checkComposedFiles(
    _ registry: PrefixRegistry, from composition: RegistryComposition
  ) throws {
    let paths =
      composition.owned.map(\.key) + composition.ownedKeys + composition.from.map(\.key)
    let roots = Set(paths.compactMap { RegistryRoot.split($0)?.0 })
    for root in RegistryRoot.allCases where roots.contains(root) && registry.files[root] == nil {
      throw WineError(
        "the prefix's \(root.fileName) isn't there, though registry layers were composed into it: the registry wasn't split, so the layers keep what they had"
      )
    }
  }

  /// Changes a layer's file under its lock and compare-and-set: an `flock` on
  /// `<file>.lock`, held from reading the file to writing it, and the write made only if
  /// the file's SHA-256 is unchanged just before; otherwise done again from a fresh read,
  /// once, then refused (docs/modules/wine.md § "Registry layers").
  public static func update(
    _ url: URL, _ change: (RegistryFile) throws -> RegistryFile
  ) throws {
    let lockPath = url.path(percentEncoded: false) + ".lock"
    let descriptor = open(lockPath, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o644)
    guard descriptor >= 0 else {
      throw WineError(
        "\(url.lastPathComponent)'s lock couldn't be opened: \(String(cString: strerror(errno)))")
    }
    defer { close(descriptor) }
    guard flock(descriptor, LOCK_EX) == 0 else {
      throw WineError("\(url.lastPathComponent)'s lock couldn't be taken")
    }
    defer { flock(descriptor, LOCK_UN) }
    for _ in 0..<2 {
      let before = hash(of: url)
      let changed = try change(readLayer(url))
      guard hash(of: url) == before else { continue }
      try changed.write(to: url)
      return
    }
    throw WineError(
      "\(url.lastPathComponent) changed while the registry was being split into it, twice: the split wasn't written"
    )
  }

  /// A file's SHA-256, or nil when it isn't there.
  static func hash(of url: URL) -> String? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}

extension RegistryFile {
  /// Sets (or deletes, for `.delete`) a value in a layer's file, written as regedit writes
  /// it, after any deletion of its key.
  mutating func setLayerValue(_ path: String, _ value: RegistryValue) {
    let regedit = RegistryLayers.regeditPath(path)
    let deleted = entries.lastIndex { entry in
      if case .deleteKey(let key) = entry {
        return RegistryPath.isAtOrUnder(path, PerSessionKeys.canonical(key))
      }
      return false
    }
    if let deleted, keyIndex(regedit).map({ $0 < deleted }) ?? true {
      entries.append(.key(RegistryKey(path: regedit, values: [value])))
    } else {
      withKey(regedit) { $0.set(value) }
    }
  }

  /// Deletes a key in a layer's file: its entries and those beneath it go, and a deletion
  /// is written.
  mutating func deleteLayerKey(_ path: String) {
    let regedit = RegistryLayers.regeditPath(path)
    entries.removeAll { entry in
      switch entry {
      case .key(let key): RegistryPath.isAtOrUnder(PerSessionKeys.canonical(key.path), path)
      case .deleteKey(let key): RegistryPath.same(PerSessionKeys.canonical(key), path)
      }
    }
    entries.append(.deleteKey(regedit))
  }
}
