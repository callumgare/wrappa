import Darwin
import Foundation
import Testing

import let WrappaTestSupport.testTemporaryDirectory

@testable import WrappaExecutor

/// What a launch sets aside is recorded in its store's journal before it's moved, and a
/// launch a crash ended has it put back by the next.
/// @see docs/extensions/extension-protocol.md § "`set-aside`: moving a target's contents aside"
@Suite struct SetAsidesJournalTests {
  /// A test's folders: its root, the store's contents and journal, and a session folder.
  private struct Folders {
    var root: URL
    var contents: URL
    var journal: URL
    var session: URL
  }

  /// A store's folder holding `contents/config/original.txt`, and a session folder.
  private func store() throws -> Folders {
    let root =
      testTemporaryDirectory
      .appending(path: "wrappa-set-asides-\(UUID().uuidString)", directoryHint: .isDirectory)
    let contents = root.appending(path: "store/contents", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: contents.appending(path: "config"), withIntermediateDirectories: true)
    try Data("original\n".utf8).write(to: contents.appending(path: "config/original.txt"))
    let session = root.appending(path: "sessions/S", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
    return Folders(
      root: root, contents: contents, journal: root.appending(path: "store/set-asides"),
      session: session)
  }

  private func entries(_ journal: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: journal.path(percentEncoded: false)))
      ?? []).sorted()
  }

  @Test func itsRecordedBeforeItsMovedAndClearedOncePutBack() async throws {
    let folders = try store()
    let (root, contents) = (folders.root, folders.contents)
    let (journal, session) = (folders.journal, folders.session)
    defer { try? FileManager.default.removeItem(at: root) }
    let asides = SetAsides()
    let config = contents.appending(path: "config")
    try await asides.setAside(config, journal: SetAsideJournal(folder: journal, session: session))
    let recorded = entries(journal)
    #expect(recorded.count == 1)
    let entry =
      try JSONSerialization.jsonObject(
        with: Data(contentsOf: journal.appending(path: recorded[0]))) as? [String: String]
    #expect(entry?["original"] == config.path(percentEncoded: false))
    #expect(entry?["session"] == session.path(percentEncoded: false))
    #expect(await asides.putBack().isEmpty)
    #expect(entries(journal).isEmpty)
  }

  /// A launch that ended without putting back: what's at the path is replaced by what was
  /// set aside, and the record cleared.
  @Test func whatAnEndedLaunchLeftIsPutBack() async throws {
    let folders = try store()
    let (root, contents) = (folders.root, folders.contents)
    let (journal, session) = (folders.journal, folders.session)
    defer { try? FileManager.default.removeItem(at: root) }
    let config = contents.appending(path: "config")
    try await SetAsides().setAside(
      config, journal: SetAsideJournal(folder: journal, session: session))
    // The mount's own, in its place, as the crash left it.
    try FileManager.default.createDirectory(at: config, withIntermediateDirectories: false)
    try Data("swapped\n".utf8).write(to: config.appending(path: "swapped.txt"))

    let lines = SetAsides.recover(journal, contents: contents)
    #expect(lines.count == 1)
    #expect(
      (try? FileManager.default.contentsOfDirectory(atPath: config.path(percentEncoded: false)))
        == ["original.txt"])
    #expect(
      (try? FileManager.default.contentsOfDirectory(atPath: contents.path(percentEncoded: false)))
        == ["config"])
    #expect(entries(journal).isEmpty)
  }

  /// A launch still running (its session's lock held) is left alone.
  @Test func aRunningLaunchsIsLeft() async throws {
    let folders = try store()
    let (root, contents) = (folders.root, folders.contents)
    let (journal, session) = (folders.journal, folders.session)
    defer { try? FileManager.default.removeItem(at: root) }
    let lock = open(
      session.appending(path: "session.lock").path(percentEncoded: false),
      O_RDWR | O_CREAT | O_CLOEXEC | O_EXLOCK | O_NONBLOCK, 0o644)
    #expect(lock >= 0)
    defer { close(lock) }
    let asides = SetAsides()
    let config = contents.appending(path: "config")
    try await asides.setAside(config, journal: SetAsideJournal(folder: journal, session: session))

    #expect(SetAsides.recover(journal, contents: contents).isEmpty)
    #expect(!FileManager.default.fileExists(atPath: config.path(percentEncoded: false)))
    #expect(entries(journal).count == 1)
    #expect(await asides.putBack().isEmpty)
  }

  /// A record an older launch left naming the store's folder itself, whose sibling is
  /// beside the folder rather than in it, is put back all the same.
  @Test func aRecordNamingTheStoresFolderItselfIsPutBack() async throws {
    let folders = try store()
    let (root, contents) = (folders.root, folders.contents)
    let (journal, session) = (folders.journal, folders.session)
    defer { try? FileManager.default.removeItem(at: root) }
    // As a launch names it: its real path, with no trailing `/`.
    let named = contents.deletingLastPathComponent().appending(path: "contents")
    try await SetAsides().setAside(
      named, journal: SetAsideJournal(folder: journal, session: session))
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: false)
    try Data("swapped\n".utf8).write(to: contents.appending(path: "swapped.txt"))

    let lines = SetAsides.recover(journal, contents: contents)
    #expect(lines.count == 1)
    #expect(
      (try? FileManager.default.contentsOfDirectory(atPath: contents.path(percentEncoded: false)))
        == ["config"])
    #expect(entries(journal).isEmpty)
  }

  /// What's at the path holds a volume the crash left attached: nothing's removed, what
  /// was set aside stays aside, and the record is kept, with a warning saying where.
  /// @see docs/extensions/extension-protocol.md § "`set-aside`: moving a target's contents aside" - never crossing onto another volume
  @Test func aMountPointLeftAtThePathIsntRemoved() async throws {
    let folders = try store()
    let (root, contents) = (folders.root, folders.contents)
    let (journal, session) = (folders.journal, folders.session)
    defer { try? FileManager.default.removeItem(at: root) }
    let config = contents.appending(path: "config")
    try await SetAsides().setAside(
      config, journal: SetAsideJournal(folder: journal, session: session))
    let mount = config.appending(path: "volume")
    try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
    try Data("on the volume\n".utf8).write(to: mount.appending(path: "file.txt"))
    let mounted = mount.path(percentEncoded: false)
    let device: OneDeviceRemoval.Device = { path in
      guard let real = OneDeviceRemoval.device(path) else { return nil }
      return path == mounted || path.hasPrefix(mounted + "/") ? real &+ 1 : real
    }

    let lines = SetAsides.recover(journal, contents: contents, device: device)
    #expect(lines.count == 1)
    #expect(lines.first?.hasPrefix("warning: ") == true)
    #expect(
      lines.first?.contains("still set aside at \(contents.path(percentEncoded: false))") == true)
    #expect(
      FileManager.default.fileExists(
        atPath: mount.appending(path: "file.txt").path(percentEncoded: false)))
    #expect(entries(journal).count == 1)
    let names = try FileManager.default.contentsOfDirectory(
      atPath: contents.path(percentEncoded: false))
    #expect(names.contains { $0.hasPrefix(".config\(SetAsides.marker)") })
  }

  /// A record naming a path outside its store's folder puts nothing back.
  @Test func aRecordOutsideItsStoreIsLeft() async throws {
    let folders = try store()
    let (root, contents) = (folders.root, folders.contents)
    let (journal, session) = (folders.journal, folders.session)
    defer { try? FileManager.default.removeItem(at: root) }
    let outside = root.appending(path: "outside", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    try await SetAsides().setAside(
      outside, journal: SetAsideJournal(folder: journal, session: session))
    let lines = SetAsides.recover(journal, contents: contents)
    #expect(lines.count == 1)
    #expect(!FileManager.default.fileExists(atPath: outside.path(percentEncoded: false)))
    #expect(entries(journal).count == 1)
  }

  /// Launches of a store without `--exclusive` recovering at once: each record is claimed
  /// by one of them only, so nothing one puts back is removed by another.
  /// @see docs/internals/building.md § "Set-asides" - a record is claimed before it's acted on
  @Test func launchesRecoveringAtOnceLoseNothing() async throws {
    // Each round, every contender that finds something to put back is held just before it
    // does, until each has either got there or finished, then let on one at a time: the
    // interleaving that lost what was put back before records were claimed (a second
    // removing what the first had just put back), made every round rather than by chance.
    let contenders = 4
    var lost = 0
    for _ in 0..<10 {
      let folders = try store()
      defer { try? FileManager.default.removeItem(at: folders.root) }
      let config = folders.contents.appending(path: "config")
      try await SetAsides().setAside(
        config, journal: SetAsideJournal(folder: folders.journal, session: folders.session))
      try FileManager.default.createDirectory(at: config, withIntermediateDirectories: false)
      try Data("swapped\n".utf8).write(to: config.appending(path: "swapped.txt"))
      let (journal, contents) = (folders.journal, folders.contents)
      let turns = Turns(contenders: contenders)
      let threads = (0..<contenders).map { _ in
        Thread {
          var held = false
          _ = SetAsides.recover(
            journal, contents: contents,
            beforePuttingBack: {
              held = true
              turns.arriveAndWaitForTurn()
            })
          turns.finished(held: held)
        }
      }
      for thread in threads { thread.start() }
      #expect(turns.waitUntilAllFinished(), "the contenders never all finished")
      let names = try? FileManager.default.contentsOfDirectory(
        atPath: config.path(percentEncoded: false))
      if names != ["original.txt"] { lost += 1 }
      #expect(entries(journal).isEmpty)
    }
    #expect(lost == 0)
  }

  /// A claim whose launch has ended (a crash during recovery) is claimed again; one whose
  /// launch is running is left to it.
  /// @see docs/internals/building.md § "Set-asides" - a claim left by a launch that has ended is claimed again
  @Test(arguments: [true, false])
  func aClaimIsLeftOnlyWhileItsLaunchRuns(_ running: Bool) async throws {
    let folders = try store()
    let (root, contents) = (folders.root, folders.contents)
    let (journal, session) = (folders.journal, folders.session)
    defer { try? FileManager.default.removeItem(at: root) }
    let config = contents.appending(path: "config")
    try await SetAsides().setAside(
      config, journal: SetAsideJournal(folder: journal, session: session))
    let name = try #require(entries(journal).first)
    let claimant = running ? SetAsides.claimant : "\(getpid())-1-0"
    let claimed = name.dropLast(".json".count) + ".claimed-\(claimant).json"
    try FileManager.default.moveItem(
      at: journal.appending(path: name), to: journal.appending(path: String(claimed)))

    _ = SetAsides.recover(journal, contents: contents)
    #expect(FileManager.default.fileExists(atPath: config.path(percentEncoded: false)) != running)
    #expect(entries(journal).count == (running ? 1 : 0))
  }
}

/// Contenders held at one point until every one has got there or finished without
/// getting there, then let on one at a time, in the order they got there, each once the
/// one before it has finished. Each wait gives up after 10 s, so a mistake fails the test
/// rather than hanging it.
private final class Turns: @unchecked Sendable {
  private let condition = NSCondition()
  private let contenders: Int
  /// How many got there, how many of those have finished, and how many finished without
  /// getting there.
  private var arrived = 0
  private var done = 0
  private var passedBy = 0

  init(contenders: Int) {
    self.contenders = contenders
  }

  private var deadline: Date { Date(timeIntervalSinceNow: 10) }

  func arriveAndWaitForTurn() {
    condition.lock()
    defer { condition.unlock() }
    arrived += 1
    let ticket = arrived
    condition.broadcast()
    let until = deadline
    while !(arrived + passedBy == contenders && done == ticket - 1) {
      guard condition.wait(until: until) else { return }
    }
  }

  func finished(held: Bool) {
    condition.lock()
    defer { condition.unlock() }
    if held { done += 1 } else { passedBy += 1 }
    condition.broadcast()
  }

  /// Whether every contender finished in time.
  func waitUntilAllFinished() -> Bool {
    condition.lock()
    defer { condition.unlock() }
    let until = deadline
    while done + passedBy < contenders {
      guard condition.wait(until: until) else { return false }
    }
    return true
  }
}
