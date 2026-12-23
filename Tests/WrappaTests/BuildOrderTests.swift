import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// Events a build sends, kept for a test to read.
private final class Events: @unchecked Sendable {
  private let lock = NSLock()
  private var kept: [BuildEvent] = []

  func append(_ event: BuildEvent) { lock.withLock { kept.append(event) } }
  var all: [BuildEvent] { lock.withLock { kept } }
}

/// Builds a case into an app in its folder, with its events.
private func build(_ flow: FlowCase, events: Events = Events()) async throws -> URL {
  var request = flow.request
  let app = flow.folder.appending(path: "Out/Built.app", directoryHint: .isDirectory)
  request.destination = .init(app)
  _ = try await flow.wrappa.build(request) { events.append($0) }
  return app
}

/// @see docs/wrapp/states-and-signals.md § "The run order"
@Suite struct BuildOrderTests {
  /// A stage the top level needs runs at the step that adds from it, and steps are
  /// numbered in the order they run.
  @Test func aNeededStageRunsWhereTheStepNeedingItIs() async throws {
    let flow = try FlowCase(
      """
      APP --default-id=a.b
      RUN echo top1
      ADD stage://p/x Resources/x
      RUN echo top3
      STAGE p
        RUN touch x
      END
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let events = Events()
    _ = try await build(flow, events: events)
    let plan = try #require(try await flow.plan().plan)
    let steps = plan.stepsByRun
    // docs/building/planning.md § "The run order" - a stage another needs partway
    // through runs in the step that needs it, the step's run numbered before the stage's:
    // so the ADD is reached, then the stage's step, which ends before the ADD does.
    let reached = events.all.filter { $0.kind == .statementReached }.compactMap { event in
      event.run.flatMap { steps[$0] }.flatMap { $0.isStep ? $0 : nil }
    }
    #expect(reached.map(\.at.line) == [2, 3, 6, 4])
    let ended = events.all.filter { $0.kind == .statementEnded }.compactMap { event in
      event.run.flatMap { steps[$0] }.flatMap { $0.isStep ? $0 : nil }
    }
    #expect(ended.map(\.at.line) == [2, 6, 3, 4])
    #expect(plan.runOrder.map(\.step.at.line) == [2, 6, 3, 4])
  }
}

/// @see docs/wrapp/instructions/stage.md § "STAGE"
@Suite struct BuildTreeTests {
  /// A FROM path that's a link to a folder clones the folder, recorded where it leads.
  @Test func aFromPathThroughALinkClonesTheFolder() async throws {
    var flow = try FlowCase(
      """
      APP --default-id=a.b
      STAGE update FROM ./link
        RUN test -f Resources/kept.txt
        LAUNCH /usr/bin/true
      END
      """, files: ["previous/Resources/kept.txt": "x"])
    defer { flow.remove() }
    try FileManager.default.createSymbolicLink(
      atPath: flow.folder.appending(path: "link").path(percentEncoded: false),
      withDestinationPath: "previous")
    flow.request.target = "update"
    let plan = try #require(try await flow.plan().plan)
    let real = Access.realPath(flow.folder.appending(path: "previous")).path(percentEncoded: false)
    #expect(plan.stages[0].from == .path(real.hasSuffix("/") ? String(real.dropLast()) : real))
    let app = try await build(flow)
    let contents = app.appending(path: "Contents").path(percentEncoded: false)
    let type =
      try FileManager.default.attributesOfItem(atPath: contents)[.type] as? FileAttributeType
    #expect(type == .typeDirectory)
  }

  /// A special file left in a tree fails the build, naming the stage and the file
  /// (docs/swift-api.md § "Failing" - special-file).
  @Test func aSpecialFileInATreeFailsTheBuild() async throws {
    var flow = try FlowCase(
      """
      APP --default-id=a.b
      STAGE p
        RUN mkfifo pipe
      END
      STAGE q FROM p
        RUN true
        LAUNCH /usr/bin/true
      END
      """)
    defer { flow.remove() }
    flow.request.target = "q"
    let failure = await #expect(throws: WrappaError.self) { try await build(flow) }
    #expect(failure?.code == .specialFile)
    #expect(failure?.path == "pipe")
    #expect(failure?.summary.contains("the stage p") == true)
  }

  @Test func aSpecialFileInTheAppFailsTheBuild() async throws {
    let flow = try FlowCase(
      "APP --default-id=a.b\nRUN mkdir -p Resources && mkfifo Resources/pipe\nLAUNCH /usr/bin/true")
    defer { flow.remove() }
    let failure = await #expect(throws: WrappaError.self) { try await build(flow) }
    #expect(failure?.code == .specialFile)
    #expect(failure?.path == "Resources/pipe")
  }
}
