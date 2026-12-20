import Foundation
import Testing
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaSyntax
import WrappaTestSupport

@testable import Wrappa
@testable import WrappaPlanner

/// What working out the build's access threw, in a test.
private struct NoAccess: Error, CustomStringConvertible {
  var description: String { "the build's access couldn't be worked out" }
}

/// A probe whose process ends just after its first read, which finds nothing; its next
/// read finds the line the process wrote last.
private struct EndsAfterFirstRead: WatcherProbe {
  let ended: Locked<Bool>
  var reads = 0

  mutating func read(now: Date, final: Bool) -> [Found] {
    reads += 1
    if reads == 1 {
      ended.set(true)
      return []
    }
    return reads == 2 ? [["line": .text("stopped-badly")]] : []
  }
}

extension SignalBus {
  fileprivate func add(_ watcher: BuildWatcher) {
    watchers.add(watcher)
  }
}

/// What a build's signal bus does with its watchers' reads, driven directly.
@Suite struct SignalBusTests {
  /// A `START`'s process that ends while the bus reads its watchers, writing its trigger
  /// last, still fails the build: the read that comes with its end finds the trigger.
  /// @see docs/wrapp/processes-and-mounts.md § "Ending a process early" - START
  /// --fail-when fails, naming the trigger; once the process has ended, its signal no
  /// longer fails anything
  /// @see docs/wrapp/states-and-signals.md § "Arming a signal" - once it ends, its
  /// watchers are read a last time and disarmed
  @Test func aStartsFailWhenWhoseProcessEndsDuringAReadStillFails() async throws {
    let (wrappa, request, folder) = try building(
      """
      APP --default-id=com.example.events
      SIGNAL broken
        PARAM p --kind=process
        ON LOG "Resources/log" CONTAINS "stopped-badly"
      END
      START --fail-when=broken /bin/sleep 30 AS server
      LAUNCH /usr/bin/true
      """)
    defer { try? FileManager.default.removeItem(at: folder) }
    let plan = try await wrappa.plan(request)
    let signal = try #require(plan.signals.first { $0.name == "broken" })
    let bus = SignalBus(plan: plan, interval: 60, report: { _, _, _ in }, warn: { _, _ in })
    let ended = Locked(false)
    let process = MonitoredProcess(
      name: "server", pid: 999_999, path: "/bin/sleep", folder: folder,
      exitStatus: { ended.get() ? 0 : nil }, finished: { ended.get() })
    let step = BuildStep(
      number: 1, stage: nil, position: 1, of: 1, keyword: "START",
      at: SourceLocation(file: "app.wap", line: 6, column: 1))
    await bus.failOnTrigger(signal.key, signal: "broken", step: step, process: process) {}
    await bus.add(
      BuildWatcher(
        key: signal.key, owner: .once(UUID()), probe: EndsAfterFirstRead(ended: ended),
        endsWith: process,
        at: WatcherPlace(at: SourceLocation(file: "app.wap", line: 4, column: 3), run: nil)))
    // A poll reads it while it's alive; it ends before the poll is done.
    await bus.poll()
    // Its end: its watchers read a last time.
    await bus.processEnded(process)
    let failure = try #require(await bus.failure)
    #expect(failure.message.contains("broken"))
    #expect(failure.step?.keyword == "START")
    await bus.close()
  }

  /// A watch armed when the build's access couldn't be worked out fails with why, rather
  /// than running with no access at all.
  /// @see docs/extensions/extension-protocol.md § "Watching" - one that can't start
  /// fails what armed its signal
  @Test func aWatchWhoseAccessCantBeWorkedOutFailsWithWhy() async throws {
    let (wrappa, request, folder) = try building(
      """
      APP --default-id=com.example.events
      RUN /usr/bin/true
      LAUNCH /usr/bin/true
      """)
    defer { try? FileManager.default.removeItem(at: folder) }
    let plan = try await wrappa.plan(request)
    let program = URL(fileURLWithPath: "/usr/bin/true")
    let sha256 = String(try Checksum.ofSynchronously(program).description.dropFirst(7))
    let bus = SignalBus(
      plan: plan, interval: 60, report: { _, _, _ in }, warn: { _, _ in },
      watching: BusWatching(
        helloLimit: .seconds(10), unwatchLimit: .seconds(60),
        temporaryRoot: FileManager.default.temporaryDirectory, access: .failure(NoAccess()),
        searchPath: ProgramResolver.macOSFolders, log: { _, _ in }))
    let registered = RegisteredWatcher(
      written: "PORT-OPEN", name: "PORT-OPEN",
      handler: PlannedHandler(
        program: program.path(percentEncoded: false), sha256: sha256,
        implementation: HandlerImplementation(
          program: program, shown: program.path(percentEncoded: false), checksum: nil,
          reads: [])),
      arguments: [], fields: [:], needs: [:], context: [:])
    _ = try await bus.watchProbe(
      registered, at: SourceLocation(file: "app.wap", line: 3, column: 3), params: [:],
      step: nil)
    let failure = try #require(await bus.failure)
    #expect(failure.message.contains("the build's access couldn't be worked out"))
    await bus.close()
  }
}
