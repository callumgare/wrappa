import Darwin
import Foundation

/// A Wine session's state, kept on disk in a folder the caller gives (beside the mount
/// point at launch, the tree's session folder at build), so each request stands alone:
/// another process reading the same folder, or the next launch after a crash, carries on
/// or cleans up.
///
/// docs/implementation-notes.md § "Testing Wine" - A Wine session's state is on disk
public struct WineSession: Sendable {
  /// What's attached, placed and composed.
  public struct State: Codable, Sendable, Equatable {
    /// The image attached, if the session attached one.
    public struct Attachment: Codable, Sendable, Equatable {
      public var image: String
      public var shadow: String?
      public var mountPoint: String

      public init(image: URL, shadow: URL?, mountPoint: URL) {
        self.image = image.path(percentEncoded: false)
        self.shadow = shadow?.path(percentEncoded: false)
        self.mountPoint = mountPoint.path(percentEncoded: false)
      }
    }

    public var attached: Attachment?
    /// The links placed, each with where it set aside what it replaced.
    public var links: [WineLink]
    /// The drives the session placed (at a path of the Mac's, or a launch's), by letter.
    public var drives: [WineDrive]
    /// The `.reg` files' modification times when last composed or split, by file name:
    /// a save found newer is split at the next request.
    public var registrySaved: [String: Double]
    /// What came from where in the registry, when layers were composed.
    public var registry: RegistryComposition?

    public init(
      attached: Attachment? = nil, links: [WineLink] = [], drives: [WineDrive] = [],
      registrySaved: [String: Double] = [:], registry: RegistryComposition? = nil
    ) {
      self.attached = attached
      self.links = links
      self.drives = drives
      self.registrySaved = registrySaved
      self.registry = registry
    }

    /// Whether there's nothing to clean up.
    public var isEmpty: Bool { attached == nil && links.isEmpty && drives.isEmpty }
  }

  public static let fileName = "session.json"
  public static let lockName = "session.lock"

  public var folder: URL

  public init(folder: URL) {
    self.folder = folder
  }

  var file: URL { folder.appending(path: Self.fileName) }
  var lockFile: URL { folder.appending(path: Self.lockName) }

  /// The state now; empty when none is kept.
  public func read() throws -> State {
    try withLock { try load() }
  }

  /// Changes the state under the lock, so two requests never change it at once, and
  /// writes it back.
  @discardableResult
  public func update<T>(_ change: (inout State) throws -> T) throws -> T {
    try withLock {
      var state = try load()
      // Written back however the change ends, as what it did on disk before failing is
      // recorded already.
      defer { try? save(state) }
      return try change(&state)
    }
  }

  /// Removes the state's files, once the session has closed with nothing left.
  public func remove() throws {
    try withLock {
      try? FileManager.default.removeItem(at: file)
    }
  }

  func load() throws -> State {
    guard let data = try? Data(contentsOf: file) else { return State() }
    do {
      return try JSONDecoder().decode(State.self, from: data)
    } catch {
      throw WineError(
        "the Wine session's \(Self.fileName) in \(folder.path(percentEncoded: false)) can't be read: \(error)"
      )
    }
  }

  func save(_ state: State) throws {
    if state.isEmpty && state.registry == nil && state.registrySaved.isEmpty {
      try? FileManager.default.removeItem(at: file)
      return
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(state).write(to: file, options: .atomic)
  }

  func withLock<T>(_ body: () throws -> T) throws -> T {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let descriptor = open(
      lockFile.path(percentEncoded: false), O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o644)
    guard descriptor >= 0 else {
      throw WineError(
        "the Wine session's lock \(lockFile.path(percentEncoded: false)) can't be opened: \(String(cString: strerror(errno)))"
      )
    }
    defer { Darwin.close(descriptor) }
    while flock(descriptor, LOCK_EX) != 0 {
      guard errno == EINTR else {
        throw WineError(
          "the Wine session's lock can't be taken: \(String(cString: strerror(errno)))")
      }
    }
    defer { flock(descriptor, LOCK_UN) }
    return try body()
  }

  // MARK: Placing and cleaning up

  /// Places a link and records it.
  public func place(_ link: WineLink) throws {
    try update { state in
      try link.place()
      state.links.removeAll { $0.target == link.target }
      state.links.append(link)
    }
  }

  /// Places a drive in the prefix and records it.
  public func place(_ drive: WineDrive, in prefix: URL) throws {
    try update { state in
      try drive.place(in: prefix)
      state.drives.removeAll { $0.letter == drive.letter }
      state.drives.append(drive)
    }
  }

  /// Attaches the image through `imaging` and records it.
  public func attach(
    _ image: URL, shadow: URL?, at mountPoint: URL, imaging: any DiskImaging
  ) throws {
    try update { state in
      try imaging.attach(image, shadow: shadow, at: mountPoint)
      state.attached = State.Attachment(image: image, shadow: shadow, mountPoint: mountPoint)
    }
  }

  /// For each file-pattern link, the new files a program made moved into the store and
  /// linked: what the next launch does first after a crash.
  @discardableResult
  public func collectNewFiles() throws -> [String] {
    try update { state in
      try state.links.flatMap { try $0.collectNewFiles() }
    }
  }

  /// Closes what the state records, once Wine has shut down: the links removed (new
  /// files moved into their stores), the drives removed, and the image detached. Whether
  /// the image was detached (true when none was attached); the state keeps what couldn't
  /// be undone, for the next try.
  @discardableResult
  public func close(prefix: URL?, imaging: any DiskImaging) throws -> Bool {
    try update { state in
      var failures: [String] = []
      for link in state.links.reversed() {
        do {
          try link.remove()
          state.links.removeAll { $0 == link }
        } catch {
          failures.append("\(error)")
        }
      }
      if let prefix {
        for drive in state.drives where (try? drive.remove(from: prefix)) != nil {
          state.drives.removeAll { $0 == drive }
        }
      } else {
        state.drives = []
      }
      var detached = true
      if let attached = state.attached {
        detached = imaging.detach(URL(fileURLWithPath: attached.mountPoint, isDirectory: true))
        if detached { state.attached = nil }
      }
      state.registry = nil
      state.registrySaved = [:]
      if let failure = failures.first { throw WineError("a link couldn't be removed: \(failure)") }
      return detached
    }
  }
}
