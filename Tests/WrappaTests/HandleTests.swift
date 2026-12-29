import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// @see docs/wrapp/instructions/return.md § "RETURN"
@Suite struct ReturnedHandleTests {
  /// @see docs/wrapp/instructions/return.md § "RETURN" - returning what another instruction
  /// returns composes
  @Test func aReturnedUsePassesItsHandleOnToTheCallersName() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION worker
        RETURN RUN --detach /bin/sleep 5
      END
      REGISTER INSTRUCTION outer
        RETURN --kind=process WORKER
      END
      APP --default-id=a.b
      OUTER AS api
      STOP api
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    #expect(plan.steps.map(\.keyword) == ["RUN", "STOP"])
    #expect(plan.steps[0].asName == "api")
    #expect(plan.steps[1].arguments.first == "api")
  }

  /// @see docs/wrapp/instructions/param.md § "PARAM" - a PARAM of a handle's kind is a
  /// handle in the body, under its name
  @Test func aParamReturnedIsTheHandleItWasGiven() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION pass
        PARAM p --kind=process
        RETURN p
      END
      APP --default-id=a.b
      RUN --detach /bin/sleep 5 AS server
      PASS server AS again
      STOP again
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    #expect(plan.steps.map(\.keyword) == ["RUN", "STOP"])
    #expect(plan.steps[1].arguments.first == "server")
  }

  /// @see docs/wrapp/blocks-and-scope.md § "Lexical scope" - a returned variable is
  /// the caller's, by its AS name, set and read as one declared there
  @Test func aReturnedVariableInALaunchIsTheCallers() async throws {
    let flow = try FlowCase(
      """
      USE ./m.wap
      APP --default-id=a.b
      RUN /usr/bin/true
      LAUNCH
        M::MODE AS mode
        SET mode = "b"
        RUN echo ${var.mode}
      END
      """,
      files: ["m.wap": "REGISTER INSTRUCTION mode\n  RETURN VAR = \"a\"\nEND\n"])
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    let steps = plan.json["launch"]?["statements"]?.arrayValue ?? []
    #expect(steps.map { $0["keyword"] } == ["VAR", "SET", "RUN"])
    #expect(steps[0]["arguments"] == [["value": "mode"]])
    #expect(steps[1]["arguments"] == [["value": "mode"]])
    let command = steps[2]["arguments"]?.arrayValue?.first?["command"]?.arrayValue
    #expect(command?.last?["read"] == ["expression": ["read": "var.mode"]])
  }

  /// @see docs/wrapp/instructions/return.md § "RETURN" - a returned LOCK made by the RETURN must give --key, as its key would otherwise be its name
  @Test func aReturnedLockGivesItsKey() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION gate
        RETURN LOCK
      END
      APP --default-id=a.b
      GATE AS gate
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    #expect(try await flow.plan().problems == ["store-key-needed@2"])
  }
}

/// @see docs/wrapp/instructions/param.md § "PARAM" - a PARAM of a handle's kind is a handle
/// in the body, under its name; it's given by a handle's name
@Suite struct HandleParamTests {
  @Test func aStageParamIsTheStageItWasGiven() async throws {
    let flow = try FlowCase(
      """
      STAGE base
        RUN echo hi > out.txt
      END
      REGISTER INSTRUCTION copy-from
        PARAM s --kind=stage
        ADD stage://s/out.txt out.txt
      END
      APP --default-id=a.b
      COPY-FROM base
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    let added = plan.steps.first { $0.keyword == "ADD" }?.arguments.first?.stringValue
    #expect(added?.hasPrefix("stage://base/") == true)
  }

  @Test func aSignalParamIsTriggeredByTheNameItWasGiven() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION tell
        PARAM s --kind=signal
        TRIGGER s
      END
      APP --default-id=a.b
      RUN /usr/bin/true
      LAUNCH
        SIGNAL done ON MANUAL TRIGGER
        TELL done
      END
      """)
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    let steps = plan.json["launch"]?["statements"]?.arrayValue ?? []
    #expect(steps.last?["keyword"] == "TRIGGER")
    #expect(steps.last?["arguments"] == [["value": "done"]])
  }
}
