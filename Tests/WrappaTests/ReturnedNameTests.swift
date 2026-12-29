import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// The launch's steps of a plan, as JSON.
private func launchSteps(_ plan: Plan) -> [JSONValue] {
  plan.json["launch"]?["statements"]?.arrayValue ?? []
}

/// What a step's raw command reads, in order.
private func reads(_ step: JSONValue) -> [JSONValue] {
  let command = step["arguments"]?.arrayValue?.first?["command"]?.arrayValue ?? []
  return command.compactMap { $0["read"] }
}

/// A use's `AS` name is declared in the caller as if the caller had declared the node
/// itself, so it never shadows one there.
/// @see docs/wrapp/instructions/return.md § "RETURN" - the caller's AS name is declared as if the
/// caller had declared the node itself, with the same rules
@Suite struct ReturnedNameClashTests {
  static let returners = """
    REGISTER INSTRUCTION mode
      RETURN VAR = "b"
    END
    REGISTER INSTRUCTION serve
      RETURN RUN --detach /bin/sleep 5
    END
    REGISTER INSTRUCTION ready
      RETURN SIGNAL
        ON MANUAL TRIGGER
      END
    END

    """

  /// What the caller may declare beside a node of a kind, it may have beside a use that
  /// returns one, in either order, in a build and in a launch.
  @Test(arguments: [
    ("RUN --detach /bin/sleep 5 AS m2", "MODE AS m2"),
    ("MODE AS m2", "RUN --detach /bin/sleep 5 AS m2"),
    ("VAR m2 = \"a\"", "SERVE AS m2"),
    ("SERVE AS m2", "VAR m2 = \"a\""),
    ("SERVE AS m2", "MODE AS m2"),
    ("READY AS m2", "SERVE AS m2"),
  ])
  func aUseNamedAsANodeOfAnotherKindIsFine(first: String, second: String) async throws {
    for inLaunch in [false, true] {
      let lines = "\(first)\n\(second)\n"
      let flow = try FlowCase(
        Self.returners + "APP --default-id=a.b\n"
          + (inLaunch
            ? "RUN /usr/bin/true\nLAUNCH\n\(lines)END\n" : lines + "LAUNCH /usr/bin/true\n"))
      defer { flow.remove() }
      let linted = try await flow.lint()
      #expect(linted == [], "\(inLaunch) \(linted)")
      let problems = try await flow.plan().problems
      #expect(problems == [], "\(inLaunch) \(problems)")
    }
  }

  /// One the caller may not declare beside a node of a kind, it may not have beside a use
  /// that returns one: the same problem at the second, as declaring it would be. A launch
  /// checks no process's name twice, a RUN --detach's (the fifth) or a use's.
  @Test(arguments: [
    ("RUN --detach /bin/sleep 5 AS p", "SERVE AS p", "declared-twice", false),
    ("SERVE AS p", "SERVE AS p", "declared-twice", false),
    ("VAR p = \"a\"", "MODE AS p", "declared-twice", true),
    ("MODE AS p", "MODE AS p", "declared-twice", true),
    ("RUN --detach /bin/sleep 5 AS p", "RUN --detach /bin/sleep 5 AS p", "started-twice", false),
    ("VAR p = \"a\"", "VAR p = \"b\"", "declared-twice", true),
    ("VAR p = \"a\"", "READY AS p", "signal-and-var-share-name", true),
    ("READY AS p", "MODE AS p", "signal-and-var-share-name", true),
  ])
  func aUseNamedAsANodeOfItsKindIsDeclaredTwice(
    first: String, second: String, check: String, inLaunchToo: Bool
  ) async throws {
    for inLaunch in inLaunchToo ? [false, true] : [false] {
      let lines = "\(first)\n\(second)\n"
      let flow = try FlowCase(
        Self.returners + "APP --default-id=a.b\n"
          + (inLaunch
            ? "RUN /usr/bin/true\nLAUNCH\n\(lines)END\n" : lines + "LAUNCH /usr/bin/true\n"))
      defer { flow.remove() }
      // The returners' 11 lines, APP, and in a launch its RUN and LAUNCH.
      let line = inLaunch ? 16 : 14
      let problems = try await flow.plan().problems
      #expect(problems.contains("\(check)@\(line)"), "\(inLaunch) \(problems)")
      // The scope check tracks variables, processes and mounts; the plan, signals too.
      if !check.hasPrefix("signal") {
        let linted = try await flow.lint()
        #expect(linted.contains("\(check)@\(line)"), "\(inLaunch) \(linted)")
      }
    }
  }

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

  @Test func aReturnedVariableNamedAsOneDeclaredIsDeclaredTwice() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION mode
        RETURN VAR = "b"
      END
      APP --default-id=a.b
      VAR mode = "a"
      MODE AS mode
      RUN echo ${var.mode}
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted.contains("declared-twice@6"), "\(linted)")
    let problems = try await flow.plan().problems
    #expect(problems.contains("declared-twice@6"), "\(problems)")
  }

  @Test func aReturnedVariableNamedAsOneALaunchDeclaredIsDeclaredTwice() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION mode
        RETURN VAR = "b"
      END
      APP --default-id=a.b
      RUN /usr/bin/true
      LAUNCH
        VAR mode = "a"
        MODE AS mode
        RUN echo ${var.mode}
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
/// @see docs/wrapp/instructions/return.md § "RETURN" - the plan, and a launch, know it by the
/// caller's name
@Suite struct ReturnedParamTests {
  static let pass = """
    REGISTER INSTRUCTION pass
      PARAM s --kind=var
      RETURN s
    END

    """

  @Test(arguments: [false, true])
  func aVariableParamReturnedInALaunchIsTheStateItWasGiven(throughModule: Bool) async throws {
    let flow = try FlowCase(
      (throughModule ? "USE ./m.wap\n" : Self.pass)
        + """
        APP --default-id=a.b
        RUN /usr/bin/true
        LAUNCH
          VAR phase = "a"
          \(throughModule ? "M::PASS" : "PASS") phase AS other
          SET other = "b"
          RUN echo ${var.other}
        END
        """,
      files: ["m.wap": Self.pass])
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    let steps = launchSteps(plan)
    #expect(steps.map { $0["keyword"] } == ["VAR", "SET", "RUN"])
    #expect(steps[1]["arguments"] == [["value": "phase"]])
    #expect(reads(steps[2]) == [["expression": ["read": "var.phase"]]])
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
/// @see docs/wrapp/instructions/return.md § "RETURN" - a returned handle's name in the body is
/// the body's own
@Suite struct ReturnedWithoutAsTests {
  @Test func aSignalWatchingItListensToTheProcess() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION serve
        RUN --detach /bin/sleep 5 AS server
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
    let start = try #require(plan.steps.first { $0.keyword == "RUN" })
    let name = try #require(start.asName)
    #expect(name.contains("#"))
    let watcher = try #require(plan.signals.first { $0.name == "gone" }?.watcher)
    #expect(String(describing: watcher).contains("\"process.\(name)\""), "\(watcher)")
  }

  @Test func aWaitForItWaitsInABuild() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION serve
        RUN --detach /usr/bin/true AS server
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
    #expect(plan.steps.map(\.keyword) == ["RUN", "WAIT"])
    let name = try #require(plan.steps[0].asName)
    #expect(plan.steps[1].arguments.first?.stringValue == name)
  }

  @Test func aWaitForItWaitsInALaunch() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION serve
        RUN --detach /usr/bin/true AS server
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
    #expect(steps.map { $0["keyword"] } == ["RUN", "WAIT"])
    let name = try #require(steps[0]["as"]?.stringValue)
    #expect(steps[1]["arguments"] == [["value": .string(name)]])
  }
}

/// @see docs/wrapp/blocks-and-scope.md § "In a `LAUNCH` block"
@Suite struct BuildAliasesInALaunchTests {
  @Test func aBuildsReturnedProcessNameIsntTheLaunchs() async throws {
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
      LAUNCH
        RUN --detach /bin/sleep 5 AS server
        RUN --detach /bin/sleep 5 AS again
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
