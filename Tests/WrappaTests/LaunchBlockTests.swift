import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// @see docs/wrapp/instructions/launch.md § "The block form"
@Suite struct LaunchBlockTests {
  /// @see docs/building/planning.md § "Its schema" - `states` holding each state the target
  /// has at the build's end, with its value there
  @Test func itRecordsTheStatesAtTheBuildsEnd() async throws {
    let flow = try FlowCase(
      """
      STATE mode = "a"
      APP --default-id=a.b
      RUN true
      LAUNCH
        RUN echo ${state.mode}
      END
      SET mode = "b"
      """)
    defer { flow.remove() }
    let plan = try #require(try await flow.plan().plan)
    #expect(plan.json["launch"]?["states"] == ["mode": "b"])
    #expect(plan.launchJSON["launch"]?["statements"]?.arrayValue?.count == 1)
  }

  /// @see docs/wrapp/blocks-and-scope.md § "In a `LAUNCH` block" - what it declares is
  /// the launch's own, read below it in the launch
  @Test func itsOwnDeclarationsAreNodesWithTheirValues() async throws {
    let flow = try FlowCase(
      """
      APP --default-id=a.b
      RUN true
      LAUNCH
        CONST top = "t"
        STATE tries = 0
        TRY
          CONST inner = "i"
          RUN echo ${const.top} ${const.inner}
        END
        SET tries = state.tries + 1
      END
      """)
    defer { flow.remove() }
    let plan = try #require(try await flow.plan().plan)
    let steps = try #require(plan.launch?.steps)
    #expect(steps.map(\.keyword) == ["CONST", "STATE", "TRY", "SET"])
    #expect(steps[0].value == ["value": "t"])
    #expect(
      steps[3].value == [
        "expression": ["op": "+", "args": [["read": "state.tries"], ["value": 1]]]
      ])
    let run = try #require(steps[2].branches?[0].body.last)
    // A launch's own CONST at its top is known when planned; one in a block when reached.
    #expect(
      run.arguments[0]["command"]?[1]?["read"] == ["value": "t"]
        && run.arguments[0]["command"]?[3]?["read"] == ["expression": ["read": "const.inner"]])
  }

  /// @see docs/wrapp/instructions/try.md § "TRY" - ELSE reads the failure as ${error.…},
  /// readable only there
  @Test func aFailureIsReadOnlyInATrysElse() async throws {
    let flow = try FlowCase(
      """
      APP --default-id=a.b
      RUN true
      LAUNCH
        RUN echo ${error.message}
      END
      """)
    defer { flow.remove() }
    #expect(try await flow.plan().problems == ["undeclared-name@4"])
  }

  /// @see docs/wrapp/blocks-and-scope.md § "Contexts" - a custom instruction's body counts as
  /// written where it's used, naming the chain (LAUNCH › SETUP › LAUNCH)
  @Test func aNodeALaunchDoesntTakeIsReportedWithItsChain() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION inner
        LAUNCH /usr/bin/true
      END
      REGISTER INSTRUCTION setup
        INNER
      END
      APP --default-id=a.b
      RUN true
      LAUNCH
        SETUP
      END
      """)
    defer { flow.remove() }
    let failure = await #expect(throws: WrappaError.self) {
      try await flow.wrappa.plan(flow.request)
    }
    #expect(failure?.problems.map(\.check) == ["wrong-context"])
    #expect(failure?.problems.first?.location?.line == 10)
    #expect(failure?.problems.first?.message.contains("LAUNCH › SETUP › INNER › LAUNCH") == true)
  }

  /// @see docs/cli.md § "wrappa plan" - the LAUNCH the target records has its steps as
  /// planned for the launch, indented under it
  @Test func itsShownInThePlansText() async throws {
    let flow = try FlowCase(
      """
      APP --default-id=a.b
      RUN true
      LAUNCH
        IF platform.arch == "arm64"
          RUN echo arm
        ELSE
          RUN echo other
        END
      END
      """)
    defer { flow.remove() }
    let text = try #require(try await flow.plan().plan).text
    #expect(
      text.contains(
        "LAUNCH\n  IF (platform.arch == \"arm64\")\n    RUN echo arm\n  ELSE\n    RUN echo other\n"
          + "  END\nEND\n"), "\(text)")
  }

  /// The plan as text writes the LAUNCH the app records once, however it's written.
  @Test(arguments: ["LAUNCH MacOS/tool\n", "LAUNCH\n  RUN echo hi\nEND\n"])
  func itsShownOnceInThePlansText(launch: String) async throws {
    let flow = try FlowCase("APP --default-id=a.b\nRUN true\n" + launch)
    defer { flow.remove() }
    let text = try #require(try await flow.plan().plan).text
    #expect(text.components(separatedBy: "LAUNCH").count == 2, "\(text)")
  }

  /// @see docs/building/planning.md § "A launch's nodes" - in a launch, a CONST, STATE or SET
  /// node has schema: the kind its value is checked against when reached
  @Test func itsDeclarationsRecordTheKindTheLauncherChecks() async throws {
    let flow = try FlowCase(
      """
      STATE mode --one-of=alpha,beta = "alpha"
      APP --default-id=a.b
      RUN true
      LAUNCH
        STATE count = 0
        SET mode = platform.arch
        SET count = state.count + 1
      END
      """)
    defer { flow.remove() }
    let steps = try #require(try await flow.plan().plan?.launch?.steps)
    let mode = try #require(steps[1].schema)
    #expect(Schema(json: mode).problem(with: "beta") == nil)
    #expect(Schema(json: mode).problem(with: "gamma") != nil)
    let count = try #require(steps[0].schema)
    #expect(Schema(json: count).problem(with: "two") != nil)
    #expect(steps[2].schema == count)
  }

  /// @see docs/building/planning.md § "A launch's nodes" - a first word that reads a value known
  /// only when reached isn't among a launch's programs: the launcher looks for it when it
  /// reaches the step
  @Test func aFirstWordKnownOnlyWhenReachedIsNotAmongItsPrograms() async throws {
    let flow = try FlowCase(
      """
      CONST game = "Resources/game"
      STATE tool = "MacOS/tool"
      APP --default-id=a.b
      RUN true
      LAUNCH
        RUN ${state.tool} --x
        RUN ${const.game}/drift
        RUN --uses=${state.tool} echo
      END
      """)
    defer { flow.remove() }
    let steps = try #require(try await flow.plan().plan?.launch?.steps)
    #expect(steps[0].launchPrograms == [])
    #expect(
      steps[1].launchPrograms == [["name": "Resources/game/drift", "path": "Resources/game/drift"]])
    #expect(steps[2].launchPrograms == [["name": "echo", "path": .null]])
  }
}
