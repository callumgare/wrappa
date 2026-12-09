import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// @see docs/wrappfile/instructions.md § "The block form"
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
    #expect(plan.launchJSON["launch"]?["steps"]?.arrayValue?.count == 1)
  }

  /// @see docs/wrappfile/blocks-and-scope.md § "In a `LAUNCH` block" - what it declares is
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

  /// @see docs/wrappfile/instructions.md § "TRY" - ELSE reads the failure as ${error.…},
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

  /// @see docs/wrappfile/blocks-and-scope.md § "Contexts" - a custom instruction's body counts as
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

  /// The plan as text shows a launch.s nodes, a block.s indented under it.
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
    #expect(text.contains("LAUNCH    # Wrappfile:3"))
    #expect(text.contains("  IF (platform.arch == \"arm64\")"))
    #expect(text.contains("    RUN echo arm    # Wrappfile:5"))
    #expect(text.contains("  ELSE\n"))
  }
}
