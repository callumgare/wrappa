import Darwin
import Foundation

/// A Wine session's state, kept on disk in a folder the caller gives (beside the mount
/// point at launch, the tree's session folder at build), so each request stands alone:
/// another process reading the same folder, or the next launch after a crash, carries on
/// or cleans up.
///
/// docs/internals/wine.md § "Running Wine" - A Wine session's state is on disk
public struct WineSession: Sendable {
  /// What's attached, placed and composed.
  public struct State: Codable, Sendable, Equatable {
    /// The image attached, if the session attached one.
    public struct Attachment: Codable, Sendable, Equatable {
      /// The image's path.
      public var image: String
      /// The shadow's path; nil when attached read-only.
      public var shadow: String?
      /// Where it's attached.
      public var mountPoint: String

      /// An attachment, its paths kept as text.
      public init(image: URL, shadow: URL?, mountPoint: URL) {
        self.image = image.path(percentEncoded: false)
        self.shadow = shadow?.path(percentEncoded: false)
        self.mountPoint = mountPoint.path(percentEncoded: false)
      }
    }

    /// The image attached now, if any.
    public var attached: Attachment?
    /// The image and shadow what's left (links, drives, the registry's composition)
    /// belongs to, once a close detached that image with some of it left undone: the
    /// next launch recovers it against them, never another image.
    ///
    /// docs/internals/wine.md § "Recovering a killed session" - recovered against its own image and shadow
    public var leftOn: Attachment?
    /// The links placed, each with where it set aside what it replaced.
    public var links: [WineLink]
    /// The drives the session placed (at a path of the Mac's, or a launch's), by letter.
    public var drives: [WineDrive]
    /// The `.reg` files' modification times when last composed or split, by file name:
    /// a save found newer is split at the next request.
    public var registrySaved: [String: Double]
    /// What came from where in the registry, when layers were composed.
    public var registry: RegistryComposition?

    /// A state from its parts; empty by default.
    public init(
      attached: Attachment? = nil, links: [WineLink] = [], drives: [WineDrive] = [],
      registrySaved: [String: Double] = [:], registry: RegistryComposition? = nil,
      leftOn: Attachment? = nil
    ) {
      self.attached = attached
      self.leftOn = leftOn
      self.links = links
      self.drives = drives
      self.registrySaved = registrySaved
      self.registry = registry
    }

    /// Whether there's nothing to clean up.
    public var isEmpty: Bool { attached == nil && links.isEmpty && drives.isEmpty }

    /// Whether a session left something to recover on its image: a link, a drive, or
    /// the registry's composition.
    public var hasLeftovers: Bool { !links.isEmpty || !drives.isEmpty || registry != nil }
  }

  /// The state's file, in the session's folder.
  public static let fileName = "session.json"
  /// The file locked while the state is read and changed, in the session's folder.
  public static let lockName = "session.lock"

  /// The folder the state is kept in.
  public var folder: URL

  /// The session kept in `folder`.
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
  /// writes it back, however the change ends, as what it did on disk before failing is
  /// recorded already. A failed write is reported, never passed over.
  @discardableResult
  public func update<T>(_ change: (inout State) throws -> T) throws -> T {
    try withLock {
      var state = try load()
      let result: T
      do {
        result = try change(&state)
      } catch {
        do {
          try save(state)
        } catch let saving {
          throw WineError("\(error); and then \(saving)")
        }
        throw error
      }
      try save(state)
      return result
    }
  }

  /// The state now, read without the lock and without making anything, for a reader
  /// that only looks (the `shadows` tool); empty when none is kept or it can't be read.
  public func peek() -> State {
    guard let data = try? Data(contentsOf: file) else { return State() }
    return (try? JSONDecoder().decode(State.self, from: data)) ?? State()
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
    var state = state
    if !state.hasLeftovers { state.leftOn = nil }
    if state.isEmpty && state.registry == nil && state.registrySaved.isEmpty {
      if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
        do {
          try FileManager.default.removeItem(at: file)
        } catch {
          throw WineError(
            "the Wine session's \(Self.fileName) in \(folder.path(percentEncoded: false)) couldn't be removed: \(error.localizedDescription)"
          )
        }
      }
      return
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    do {
      try encoder.encode(state).write(to: file, options: .atomic)
    } catch {
      throw WineError(
        "the Wine session's \(Self.fileName) in \(folder.path(percentEncoded: false)) couldn't be saved: \(error.localizedDescription)"
      )
    }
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

  /// Places a link and records it: recorded before anything's moved, so one that fails
  /// partway is still cleaned up.
  public func place(_ link: WineLink) throws {
    try withLock {
      var state = try load()
      var placing = link
      placing.stage = .placing
      state.links.removeAll { $0.target == link.target }
      state.links.append(placing)
      try save(state)
      try placing.place()
      if let index = state.links.firstIndex(where: { $0.target == link.target }) {
        state.links[index].stage = .placed
      }
      try save(state)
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

  /// For each placed link, what a program wrote in its place moved into the store and
  /// linked (`WineLink.collectNewFiles`). Their names.
  @discardableResult
  public func collectNewFiles() throws -> [String] {
    try update { state in
      try state.links.flatMap { try $0.collectNewFiles() }.sorted()
    }
  }

  /// Closes what the state records, once Wine has stopped (refused while any of Wine's
  /// processes runs, as nothing may change under it): the registry split into its
  /// layers, what programs wrote collected, the links removed, the drives removed, and
  /// the image detached. The state is saved after each step, so a close killed partway
  /// leaves the next launch what's left. Whether the image was detached (true when none
  /// was attached); fails, once it has done what it could, when a step failed, the state
  /// keeping what's left for the next try.
  ///
  /// docs/modules/wine/prefix.md § "At launch" - closing Wine's session
  @discardableResult
  public func close(prefix: URL?, imaging: any DiskImaging, wine: WineProcesses) throws -> Bool {
    try withLock {
      try Self.refuseWhileRunning(wine)
      var state = try load()
      var failures = try cleanUp(&state, prefix: prefix).failures
      var detached = true
      if let attached = state.attached {
        do {
          detached = try imaging.detach(
            URL(fileURLWithPath: attached.mountPoint, isDirectory: true),
            image: URL(fileURLWithPath: attached.image))
        } catch {
          detached = false
          failures.append("the image couldn't be detached: \(error)")
        }
        if detached {
          // What's left is recovered at the next launch against this image alone.
          if state.hasLeftovers { state.leftOn = attached }
          state.attached = nil
          try save(state)
        }
      }
      if !failures.isEmpty {
        throw WineError("Wine's session didn't close cleanly: \(failures.joined(separator: "; "))")
      }
      return detached
    }
  }

  /// A session found unclosed (the launch before was killed), recovered before anything
  /// else once the image is attached again: its unsplit registry split first, then what
  /// programs wrote collected, then its links and drives removed. The attachment is
  /// left, as the launch has just made it. What was collected, by name.
  ///
  /// docs/internals/wine.md § "Recovering a killed session"
  @discardableResult
  public func recover(prefix: URL, wine: WineProcesses) throws -> [String] {
    try withLock {
      try Self.refuseWhileRunning(wine)
      var state = try load()
      let (collected, failures) = try cleanUp(&state, prefix: prefix)
      if !failures.isEmpty {
        throw WineError(
          "the Wine session a killed launch left couldn't be recovered: \(failures.joined(separator: "; "))"
        )
      }
      return collected
    }
  }

  /// Fails while any of Wine's processes runs, naming them.
  static func refuseWhileRunning(_ wine: WineProcesses) throws {
    let running = wine.list()
    guard running.isEmpty else {
      let names = Set(running.map(\.name)).sorted().joined(separator: ", ")
      throw WineError("Wine's session can't be closed while Wine is running (\(names))")
    }
  }

  /// Closing's steps but the detach, each saved as it's done: the registry split, what
  /// programs wrote collected, the links removed (each recorded as being removed before
  /// what it set aside is put back), and the drives removed. What was collected, and
  /// what failed; a failed step leaves the state saying what's left.
  func cleanUp(_ state: inout State, prefix: URL?) throws -> (
    collected: [String], failures: [String]
  ) {
    var failures: [String] = []
    if let composition = state.registry, let prefix {
      var split = false
      do {
        _ = try RegistryLayers.splitIntoFiles(PrefixRegistry(prefix: prefix), from: composition)
        split = true
      } catch {
        failures.append("the registry wasn't split: \(error)")
      }
      if split {
        state.registry = nil
        state.registrySaved = [:]
        try save(state)
      }
    }
    var collected: [String] = []
    for link in state.links {
      do {
        collected += try link.collectNewFiles()
      } catch {
        failures.append("what a program wrote couldn't be collected: \(error)")
      }
    }
    for link in state.links.reversed() {
      guard let index = state.links.firstIndex(where: { $0.target == link.target }) else {
        continue
      }
      if link.stage != .removing {
        do {
          try link.removeLinks()
        } catch {
          failures.append("a link couldn't be removed: \(error)")
          continue
        }
        state.links[index].stage = .removing
        try save(state)
      }
      do {
        try link.putBack()
      } catch {
        failures.append("what a link set aside couldn't be put back: \(error)")
        continue
      }
      state.links.remove(at: index)
      try save(state)
    }
    if let prefix {
      for drive in state.drives {
        do {
          try drive.remove(from: prefix)
        } catch {
          failures.append("drive \(drive.letter): couldn't be removed: \(error)")
          continue
        }
        state.drives.removeAll { $0 == drive }
        try save(state)
      }
    } else if !state.drives.isEmpty {
      state.drives = []
      try save(state)
    }
    return (collected.sorted(), failures)
  }
}
