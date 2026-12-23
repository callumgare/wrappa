import Foundation
import RosettaKit
import Synchronization
import Testing

import let WrappaTestSupport.testTemporaryDirectory

/// RosettaKit: the check, opening the helper, and the wait, with each part stood in for,
/// as no test may open an app or depend on whether this Mac has Rosetta.
@Suite final class RosettaInstallerTests {
  /// Each test's helper apps, removed when it ends.
  private let root =
    testTemporaryDirectory
    .appending(path: "rosetta-kit-\(UUID().uuidString)", directoryHint: .isDirectory)

  deinit { try? FileManager.default.removeItem(at: root) }

  /// A fake `arch`: a script exiting with `status`.
  private func fakeArch(exiting status: Int32) throws -> (URL, URL) {
    let folder =
      testTemporaryDirectory
      .appending(path: "rosetta-kit-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let arch = folder.appending(path: "arch")
    try "#!/bin/sh\nexit \(status)\n".write(to: arch, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: arch.path(percentEncoded: false))
    return (folder, arch)
  }

  /// A helper app's folder, as a build puts one in the app.
  private func helper() throws -> URL {
    let folder = root.appending(path: "\(UUID().uuidString)/Install Rosetta.app")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  /// @see docs/modules/rosetta.md § "ROSETTA::REQUIRE" - arch -x86_64 /usr/bin/true, which fails without it
  @Test func theCheckIsWhetherArchRunsX86_64() async throws {
    let (passing, passingArch) = try fakeArch(exiting: 0)
    let (failing, failingArch) = try fakeArch(exiting: 1)
    defer {
      try? FileManager.default.removeItem(at: passing)
      try? FileManager.default.removeItem(at: failing)
    }
    #expect(await RosettaInstaller.runsIntelCode(arch: passingArch.path(percentEncoded: false)))
    #expect(await !RosettaInstaller.runsIntelCode(arch: failingArch.path(percentEncoded: false)))
    #expect(await !RosettaInstaller.runsIntelCode(arch: "/nonexistent/arch"))
    #expect(RosettaInstaller.checkCommand.0 == "/usr/bin/arch")
    #expect(RosettaInstaller.checkCommand.1 == ["-x86_64", "/usr/bin/true"])
  }

  /// @see docs/modules/rosetta.md § "ROSETTA::REQUIRE" - on an Intel Mac it checks nothing
  @Test func anIntelMacNeedsNothing() async {
    let checked = Mutex(false)
    let rosetta = RosettaInstaller(
      isAppleSilicon: { false },
      check: {
        checked.withLock { $0 = true }
        return false
      }, open: { _ in })
    #expect(!rosetta.isNeeded)
    #expect(await rosetta.isInstalled())
    #expect(!checked.withLock { $0 })
  }

  /// @see docs/modules/rosetta.md § "A caller's own launcher"
  @Test func withRosettaNothingIsOpened() async throws {
    let opened = Mutex(0)
    let rosetta = RosettaInstaller(
      isAppleSilicon: { true }, check: { true },
      open: { _ in opened.withLock { $0 += 1 } })
    let waited = Mutex(false)
    try await rosetta.waitUntilInstalled(openingHelper: try helper()) {
      waited.withLock { $0 = true }
    }
    #expect(opened.withLock { $0 } == 0)
    #expect(!waited.withLock { $0 })
  }

  /// @see docs/modules/rosetta.md § "ROSETTA::REQUIRE" - it opens the helper, and the step waits until the check passes, with no time limit
  @Test func withoutRosettaTheHelperIsOpenedAndTheWaitEndsWhenTheCheckPasses() async throws {
    let opened = Mutex<[String]>([])
    let failuresLeft = Mutex(3)
    let rosetta = RosettaInstaller(
      isAppleSilicon: { true },
      check: {
        failuresLeft.withLock {
          guard $0 > 0 else { return true }
          $0 -= 1
          return false
        }
      }, open: { app in opened.withLock { $0.append(app.lastPathComponent) } })
    let helper = try helper()
    let waits = Mutex(0)
    try await rosetta.waitUntilInstalled(openingHelper: helper, interval: .milliseconds(10)) {
      waits.withLock { $0 += 1 }
    }
    #expect(opened.withLock { $0 } == ["Install Rosetta.app"])
    #expect(waits.withLock { $0 } == 1)
    #expect(failuresLeft.withLock { $0 } == 0)
  }

  /// @see docs/modules/rosetta.md § "ROSETTA::REQUIRE" - if the person declines (opening the helper fails), the launch fails
  @Test func aFailedOpenIsDeclined() async throws {
    let rosetta = RosettaInstaller(
      isAppleSilicon: { true }, check: { false },
      open: { _ in throw RosettaError.declined(-128) })
    await #expect(throws: RosettaError.declined(-128)) {
      try await rosetta.waitUntilInstalled(openingHelper: try helper())
    }
  }

  /// @see docs/modules/rosetta.md § "ROSETTA::REQUIRE" - after an open that fails, it checks once more: Rosetta installed by then goes on
  @Test func aFailedOpenWithRosettaInstalledByThenGoesOn() async throws {
    let checks = Mutex(0)
    let rosetta = RosettaInstaller(
      isAppleSilicon: { true },
      check: {
        checks.withLock {
          $0 += 1; return $0 > 1
        }
      },
      open: { _ in throw RosettaError.declined(-10665) })
    try await rosetta.waitUntilInstalled(openingHelper: try helper(), interval: .milliseconds(10))
    #expect(checks.withLock { $0 } == 2)
  }

  /// @see docs/modules/rosetta.md § "ROSETTA::REQUIRE" - after an open that fails, it checks once more, and is declined only if Rosetta still isn't there
  @Test func aFailedOpenIsCheckedOnceMoreBeforeItsDeclined() async throws {
    let checks = Mutex(0)
    let rosetta = RosettaInstaller(
      isAppleSilicon: { true },
      check: {
        checks.withLock { $0 += 1 }
        return false
      }, open: { _ in throw RosettaError.declined(-10665) })
    await #expect(throws: RosettaError.declined(-10665)) {
      try await rosetta.waitUntilInstalled(openingHelper: try helper())
    }
    #expect(checks.withLock { $0 } == 2)
  }

  /// @see Sources/RosettaKit/RosettaKit.docc/RosettaKit.md § "Overview" - the wait lasts until its task is cancelled
  @Test func cancellingEndsTheWait() async throws {
    let rosetta = RosettaInstaller(isAppleSilicon: { true }, check: { false }, open: { _ in })
    let helper = try helper()
    let opened = AsyncStream<Void>.makeStream()
    let waiting = Task {
      try await rosetta.waitUntilInstalled(openingHelper: helper, interval: .seconds(60)) {
        opened.continuation.yield()
      }
    }
    for await _ in opened.stream { break }
    let cancelled = ContinuousClock.now
    waiting.cancel()
    let result = await waiting.result
    #expect(ContinuousClock.now - cancelled < .seconds(10))
    #expect(throws: CancellationError.self) { try result.get() }
  }

  /// @see docs/modules/rosetta.md § "ROSETTA::REQUIRE" - without Rosetta, an app whose helper is gone fails the launch, naming the helper's path
  @Test func aMissingHelperIsNamed() async throws {
    let rosetta = RosettaInstaller(isAppleSilicon: { true }, check: { false }, open: { _ in })
    let gone = URL(fileURLWithPath: "/nonexistent/Install Rosetta.app")
    await #expect(throws: RosettaError.helperMissing(gone)) {
      try await rosetta.waitUntilInstalled(openingHelper: gone)
    }
    #expect("\(RosettaError.helperMissing(gone))".contains("/nonexistent/Install Rosetta.app"))
  }

  @Test func theHelperIsWhereABuildPutsIt() {
    #expect(RosettaInstaller.helperPath == "Helpers/Install Rosetta.app")
    #expect(
      RosettaInstaller.installCommand == "softwareupdate --install-rosetta --agree-to-license")
  }
}
