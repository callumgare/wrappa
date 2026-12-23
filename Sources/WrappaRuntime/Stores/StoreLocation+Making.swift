import Foundation

/// Making and checking a store, in docs/internals/building.md § "A store's lock file"'s order:
/// `prepare()` makes the lock's folder, the store's folder and its link; the lock is taken;
/// then `complete()` makes or checks `contents/` and `store.json`.
extension StoreLocation {
  /// How many times a step that finds a folder gone (a remove ran meanwhile) is tried.
  static let attempts = 100

  /// Whether a failed call's `errno` means a folder on its path vanished meanwhile: gone
  /// (`ENOENT`), renamed aside and being deleted (`EINVAL`, as APFS gives for a folder
  /// being removed), or replaced on the way (`ENOTDIR`). Each is tried again
  /// (docs/internals/building.md § "A store's lock file" - trying again if a folder vanishes).
  static func vanished(_ code: Int32) -> Bool {
    code == ENOENT || code == EINVAL || code == ENOTDIR
  }

  /// Checks `store.json`, if there's one: it must record this declaration, or the store
  /// was declared otherwise, which is refused, naming both
  /// (docs/wrapp/instructions/store.md § "STORE").
  public func checkDeclaration() throws {
    // Another maker may be writing it this moment: an empty or partial one is read again,
    // for up to a second.
    for _ in 0..<20 {
      guard let data = try readDeclaration() else { return }
      if (try? StoreDeclaration(jsonText: data)) != nil {
        try compare(recorded: data)
        return
      }
      usleep(50_000)
    }
    guard let data = try readDeclaration() else { return }
    try compare(recorded: data)
  }

  /// `store.json`'s bytes, or nil when there's none.
  func readDeclaration() throws -> Data? {
    do {
      return try Data(contentsOf: declarationFile)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return nil
    } catch let error as NSError {
      let posix =
        error.domain == NSPOSIXErrorDomain
        ? error : error.userInfo[NSUnderlyingErrorKey] as? NSError
      if let posix, posix.domain == NSPOSIXErrorDomain, Self.vanished(Int32(posix.code)) {
        return nil
      }
      throw error
    }
  }

  private func compare(recorded data: Data) throws {
    let path = declarationFile.path(percentEncoded: false)
    guard let recorded = try? StoreDeclaration(jsonText: data) else {
      throw StoreError(
        .declaredOtherwise,
        "the store \(key)'s declaration, \(path), can't be read: it's declared as \(declaration.summary)",
        key: key)
    }
    guard recorded == declaration else {
      throw StoreError(
        .declaredOtherwise,
        "the store \(key) is recorded with \(recorded.summary), but declared with \(declaration.summary): a store that changes gets a new key, or the old one is removed (\(path))",
        key: key)
    }
  }

  /// The first half of making or opening the store, before its lock is taken: checks
  /// `store.json` if there's one, adds the app to the index for a store shared by its app,
  /// then makes the lock's folder, the store's folder and its link. A folder that vanishes
  /// meanwhile (a remove ran) is made again; a link already made is used.
  public func prepare() throws {
    try checkDeclaration()
    if declaration.app != nil {
      try addToIndex()
    }
    if let lockFile {
      try Self.makeFolder(lockFile.deletingLastPathComponent(), key: key)
    }
    for _ in 0..<Self.attempts {
      try Self.makeFolder(folder, key: key)
      guard let text = lockLinkText else { return }
      if symlink(text, lockLink.path(percentEncoded: false)) == 0 || errno == EEXIST {
        return
      }
      if !Self.vanished(errno) {
        throw StoreError.posix("couldn't make", lockLink.path(percentEncoded: false), key: key)
      }
    }
    throw StoreError(
      .failed, "the store \(key)'s folder kept vanishing while it was made", key: key)
  }

  /// The second half, holding the store's lock if it has one: makes the store again if it
  /// went meanwhile, makes or checks `contents/`, and writes `store.json` with `O_EXCL`,
  /// or reads the one already written and compares it.
  public func complete() throws {
    let manager = FileManager.default
    for _ in 0..<Self.attempts {
      var linkInfo = stat()
      let linkMissing =
        lockLinkText != nil && lstat(lockLink.path(percentEncoded: false), &linkInfo) != 0
      if !manager.fileExists(atPath: folder.path(percentEncoded: false)) || linkMissing {
        try prepare()
      }
      let contentsPath = contents.path(percentEncoded: false)
      if mkdir(contentsPath, 0o755) != 0 {
        if Self.vanished(errno) { continue }
        guard errno == EEXIST else {
          throw StoreError.posix("couldn't make", contentsPath, key: key)
        }
        var isFolder: ObjCBool = false
        guard manager.fileExists(atPath: contentsPath, isDirectory: &isFolder), isFolder.boolValue
        else {
          throw StoreError(.failed, "the store \(key)'s \(contentsPath) isn't a folder", key: key)
        }
      }
      // A remove that renamed the folder aside while this was made can leave what was
      // made in the folder renamed: it's made again where the store is.
      if try writeDeclaration(), isWhole { return }
    }
    throw StoreError(
      .failed, "the store \(key)'s folder kept vanishing while it was made", key: key)
  }

  /// Whether the store's folder holds `contents/` and `store.json`, as reached by its path.
  private var isWhole: Bool {
    var info = stat()
    return lstat(contents.path(percentEncoded: false), &info) == 0
      && lstat(declarationFile.path(percentEncoded: false), &info) == 0
  }

  /// Both halves, for a store without a lock, or whose lock is held already.
  public func make() throws {
    try prepare()
    try complete()
  }

  /// Writes `store.json` if it isn't there, or checks the one that is; false when the
  /// folder vanished meanwhile.
  private func writeDeclaration() throws -> Bool {
    let path = declarationFile.path(percentEncoded: false)
    let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
    if descriptor >= 0 {
      defer { close(descriptor) }
      let bytes = Array(declaration.jsonText.utf8)
      guard write(descriptor, bytes, bytes.count) == bytes.count else {
        throw StoreError.posix("couldn't write", path, key: key)
      }
      return true
    }
    if Self.vanished(errno) { return false }
    guard errno == EEXIST else { throw StoreError.posix("couldn't write", path, key: key) }
    // Another maker may be writing it this moment: an empty or partial one is read again.
    for _ in 0..<20 {
      if let data = try readDeclaration(), (try? StoreDeclaration(jsonText: data)) != nil {
        try compare(recorded: data)
        return true
      }
      usleep(50_000)
    }
    guard let data = try readDeclaration() else { return false }
    try compare(recorded: data)
    return true
  }

  /// Adds the app to the index of apps with stores: an empty file named after its id in
  /// `~/Library/Application Support/wrappa/apps/`, one each, so no two writers share one
  /// (docs/internals/building.md § "A store's folder").
  func addToIndex() throws {
    let index = roots.applicationSupport.appending(path: "wrappa/apps", directoryHint: .isDirectory)
    try Self.makeFolder(index, key: key)
    let path = index.appending(path: appID).path(percentEncoded: false)
    let descriptor = open(path, O_WRONLY | O_CREAT | O_CLOEXEC, 0o644)
    guard descriptor >= 0 else { throw StoreError.posix("couldn't write", path, key: key) }
    close(descriptor)
  }

  /// Makes a folder and its parents, trying again if one vanishes meanwhile.
  static func makeFolder(_ folder: URL, key: String) throws {
    var lastError: Error?
    for _ in 0..<attempts {
      do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return
      } catch {
        lastError = error
      }
    }
    throw StoreError(
      .failed,
      "couldn't make \(folder.path(percentEncoded: false)) for the store \(key): \(lastError.map { "\($0)" } ?? "")",
      key: key)
  }
}
