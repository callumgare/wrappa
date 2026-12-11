import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// The launch's steps of a plan, as JSON.
private func launchSteps(_ plan: Plan) -> [JSONValue] {
  plan.json["launch"]?["steps"]?.arrayValue ?? []
}

/// What a step's raw command reads, in order.
private func reads(_ step: JSONValue) -> [JSONValue] {
  let command = step["arguments"]?.arrayValue?.first?["command"]?.arrayValue ?? []
  return command.compactMap { $0["read"] }
}

/// A use's `AS` name is declared in the caller as if the caller had declared the node
/// itself, so it never shadows one there.
/// @see docs/wrappfile/blocks-and-scope.md § "Finding a name" - nothing is ever shadowed
@Suite struct ReturnedNameClashTests {
  @Test func aReturnedSignalNamedAsOneDeclaredIsDeclaredTwice() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION ready
        RETURN SIGNAL
          ON MANUAL TRIGGER
        END
      END
      APP --default-id=a.b
      SIGNAL up ON MANUAL TRIGGER
      READY AS up
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted.contains("declared-twice@8"), "\(linted)")
    let problems = try await flow.plan().problems
    #expect(problems.contains("declared-twice@8"), "\(problems)")
  }

  @Test func aReturnedStateNamedAsOneDeclaredIsDeclaredTwice() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION mode
        RETURN STATE = "b"
      END
      APP --default-id=a.b
      STATE mode = "a"
      MODE AS mode
      RUN echo ${state.mode}
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted.contains("declared-twice@6"), "\(linted)")
    let problems = try await flow.plan().problems
    #expect(problems.contains("declared-twice@6"), "\(problems)")
  }

  @Test func aReturnedStateNamedAsOneALaunchDeclaredIsDeclaredTwice() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION mode
        RETURN STATE = "b"
      END
      APP --default-id=a.b
      RUN /usr/bin/true
      LAUNCH
        STATE mode = "a"
        MODE AS mode
        RUN echo ${state.mode}
      END
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted.contains("declared-twice@8"), "\(linted)")
    let problems = try await flow.plan().problems
    #expect(problems.contains("declared-twice@8"), "\(problems)")
  }
}

/// A returned handle that's really a caller's node, passed in as a param, is that node
/// wherever the caller names it.
/// @see docs/wrappfile/instructions.md § "RETURN" - the plan, and a launch, know it by the
/// caller's name
@Suite struct ReturnedParamTests {
  static let pass = """
    REGISTER INSTRUCTION pass
      PARAM s --kind=state
      RETURN s
    END

    """

  @Test(arguments: [false, true])
  func aStateParamReturnedInALaunchIsTheStateItWasGiven(throughModule: Bool) async throws {
    let flow = try FlowCase(
      (throughModule ? "USE ./m.wrappfile\n" : Self.pass)
        + """
        APP --default-id=a.b
        RUN /usr/bin/true
        LAUNCH
          STATE phase = "a"
          \(throughModule ? "M::PASS" : "PASS") phase AS other
          SET other = "b"
          RUN echo ${state.other}
        END
        """,
      files: ["m.wrappfile": Self.pass])
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    let steps = launchSteps(plan)
    #expect(steps.map { $0["keyword"] } == ["STATE", "SET", "RUN"])
    #expect(steps[1]["arguments"] == [["value": "phase"]])
    #expect(reads(steps[2]) == [["expression": ["read": "state.phase"]]])
  }

  @Test func aStoreParamReturnedIsReadInALaunchAsTheStoreItWasGiven() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION pass
        PARAM s --kind=store
        RETURN s
      END
      APP --default-id=a.b
      STORE saves --key=k
      PASS saves AS other
      RUN /usr/bin/true
      LAUNCH
        RUN echo ${store.other}
      END
      """)
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    #expect(reads(launchSteps(plan)[0]) == [["expression": ["read": "store.saves"]]])
    let store = try #require(plan.stores.first)
    #expect(store.names == ["saves"])
    #expect(store.launch)
  }
}

/// A body names the process it returns by its own name, whether or not the use names it.
/// @see docs/wrappfile/instructions.md § "RETURN" - a returned handle's name in the body is
/// the body's own
@Suite struct ReturnedWithoutAsTests {
  @Test func aSignalWatchingItListensToTheProcess() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION serve
        START /bin/sleep 5 AS server
        SIGNAL gone ON PROCESS server --end
        RETURN server
      END
      APP --default-id=a.b
      SERVE
      RUN /usr/bin/true
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted == [], "\(linted)")
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    let start = try #require(plan.steps.first { $0.keyword == "START" })
    let name = try #require(start.asName)
    #expect(name.contains("#"))
    let watcher = try #require(plan.signals.first { $0.name == "gone" }?.watcher)
    #expect(String(describing: watcher).contains("\"process.\(name)\""), "\(watcher)")
  }

  @Test func aWaitForItWaitsInABuild() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION serve
        START /usr/bin/true AS server
        WAIT server
        RETURN server
      END
      APP --default-id=a.b
      SERVE
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted == [], "\(linted)")
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    #expect(plan.steps.map(\.keyword) == ["START", "WAIT"])
    let name = try #require(plan.steps[0].asName)
    #expect(plan.steps[1].arguments.first?.stringValue == name)
  }

  @Test func aWaitForItWaitsInALaunch() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION serve
        START /usr/bin/true AS server
        WAIT server
        RETURN server
      END
      APP --default-id=a.b
      RUN /usr/bin/true
      LAUNCH
        SERVE
      END
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted == [], "\(linted)")
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    let steps = launchSteps(plan)
    #expect(steps.map { $0["keyword"] } == ["START", "WAIT"])
    let name = try #require(steps[0]["as"]?.stringValue)
    #expect(steps[1]["arguments"] == [["value": .string(name)]])
  }
}

/// @see docs/wrappfile/blocks-and-scope.md § "In a `LAUNCH` block"
@Suite struct BuildAliasesInALaunchTests {
  @Test func aBuildsReturnedProcessNameIsntTheLaunchs() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION pass
        PARAM p --kind=process
        RETURN p
      END
      APP --default-id=a.b
      START /bin/sleep 5 AS server
      PASS server AS again
      STOP again
      LAUNCH
        START /bin/sleep 5 AS server
        START /bin/sleep 5 AS again
        STOP again
        STOP server
      END
      """)
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    #expect(plan.steps[1].arguments.first == "server")
    let steps = launchSteps(plan)
    #expect(steps.map { $0["as"] } == ["server", "again", .null, .null])
    #expect(steps[2]["arguments"] == [["value": "again"]])
    #expect(steps[3]["arguments"] == [["value": "server"]])
  }
}

/// @see docs/wrappfile/instructions.md § "PARAM" - the closest PARAM of a name is the one
/// read
@Suite struct StageParamTests {
  @Test func aStageParamHidesAStageOfItsName() async throws {
    let flow = try FlowCase(
      """
      STAGE base
        RUN echo hi > out.txt
      END
      STAGE s
        RUN echo other > out.txt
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
    #expect(added?.hasPrefix("stage://base/") == true, "\(added ?? "")")
    #expect(plan.stages.contains { $0.name == "base" })
  }

  /// A REGISTER inside a stage whose body's stage param has the stage's own name names
  /// the stage given, so the stage doesn't add from itself.
  @Test(arguments: [false, true])
  func aStageParamIsNoCycleOfTheStageItsBodyIsIn(hidden: Bool) async throws {
    let flow = try FlowCase(
      """
      STAGE base
        RUN echo hi > out.txt
      END
      STAGE s
        REGISTER INSTRUCTION copy-from
          \(hidden ? "PARAM s --kind=stage" : "PARAM t --kind=stage")
          ADD stage://s/out.txt out.txt
        END
        RUN true
      END
      APP --default-id=a.b
      RUN true
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    let planned = try await flow.plan()
    if hidden {
      #expect(linted == [], "\(linted)")
      #expect(planned.problems == [])
    } else {
      // A body without such a PARAM still names the file's stage.
      #expect(linted == ["stage-cycle@4"], "\(linted)")
      #expect(planned.problems == ["stage-cycle@4"])
    }
  }

  /// A top-level REGISTER's stage param isn't a need of the file's stage of its name, so
  /// that stage sees the whole top level rather than the top level as it stands there.
  @Test func aStageParamAtTheTopLevelIsNoNeedOfTheStage() async throws {
    let flow = try FlowCase(
      """
      STAGE base
        RUN echo hi > out.txt
      END
      STAGE s
        RUN echo ${const.late}
      END
      REGISTER INSTRUCTION copy-from
        PARAM s --kind=stage
        ADD stage://s/out.txt out.txt
      END
      CONST late = "x"
      APP --default-id=a.b
      COPY-FROM base
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted == [], "\(linted)")
  }
}
