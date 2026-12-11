import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// The launch's steps of a plan, as JSON.
private func launchSteps(_ plan: Plan) -> [JSONValue] {
  plan.json["launch"]?["steps"]?.arrayValue ?? []
}

/// `RETURN <name>` of each node a body declares that makes a handle.
/// @see docs/wrappfile/instructions.md § "RETURN" - `RETURN <handle>`, one the body made and
/// named
@Suite struct ReturnedDeclarationTests {
  @Test(arguments: [false, true])
  func aDeclaredStateReturnedIsTheCallers(inLaunch: Bool) async throws {
    let uses = """
      MODE AS mode
      SET mode = "b"
      RUN echo ${state.mode}
      """
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION mode
        STATE m = "a"
        RETURN m
      END
      APP --default-id=a.b
      \(inLaunch ? "RUN /usr/bin/true\nLAUNCH\n" + uses + "\nEND" : uses + "\nLAUNCH /usr/bin/true")
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted == [], "\(linted)")
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    if inLaunch {
      let steps = launchSteps(plan)
      #expect(steps.map { $0["keyword"] } == ["STATE", "SET", "RUN"])
      #expect(steps[0]["arguments"] == [["value": "mode"]])
      #expect(steps[1]["arguments"] == [["value": "mode"]])
    } else {
      let commands = try await flow.commands()
      #expect(commands == ["RUN echo 'b'"], "\(commands)")
    }
  }

  @Test(arguments: [false, true])
  func aDeclaredSignalReturnedIsTheCallers(inLaunch: Bool) async throws {
    let uses = """
      READY AS up
      TRIGGER up
      """
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION ready
        SIGNAL r ON MANUAL TRIGGER
        RETURN r
      END
      APP --default-id=a.b
      \(inLaunch ? "RUN /usr/bin/true\nLAUNCH\n" + uses + "\nEND" : uses + "\nLAUNCH /usr/bin/true")
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted == [], "\(linted)")
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    if inLaunch {
      let trigger = try #require(launchSteps(plan).last)
      #expect(trigger["keyword"] == "TRIGGER")
      #expect(trigger["arguments"] == [["value": "up"]])
    } else {
      #expect(plan.signals.map(\.name) == ["up"])
      #expect(plan.signals.first?.triggers?.count == 1)
    }
  }

  /// @see docs/wrappfile/stores.md § "A returned store" - declared where the caller names
  /// it, by its AS name alone
  @Test func aDeclaredStoreReturnedIsTheCallersByItsAsNameAlone() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION cache
        STORE s --retention=cache --key=k
        RETURN s
      END
      APP --default-id=a.b
      CACHE AS c
      RUN --mount=type=store,source=c,target=Resources/c /usr/bin/true
      RUN /usr/bin/true
      LAUNCH
        RUN echo ${store.c}
      END
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted == [], "\(linted)")
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    #expect(plan.stores.map(\.key) == ["k"])
    #expect(plan.stores.first?.names == ["c"])
    let unread = try FlowCase(
      """
      REGISTER INSTRUCTION cache
        STORE s --retention=cache --key=k
        RETURN s
      END
      APP --default-id=a.b
      CACHE AS c
      RUN /usr/bin/true
      LAUNCH
        RUN echo ${store.s}
      END
      """)
    defer { unread.remove() }
    let unreadLinted = try await unread.lint()
    #expect(unreadLinted == ["undeclared-name@9"], "\(unreadLinted)")
  }

  @Test func aDeclaredLockReturnedIsTheCallers() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION gate
        LOCK l --key=k
        RETURN l
      END
      APP --default-id=a.b
      GATE AS gate
      STORE saves --exclusive=gate
      RUN /usr/bin/true
      LAUNCH
        RUN echo ${store.saves}
      END
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted == [], "\(linted)")
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    #expect(plan.stores.first?.lock?.key == "k")
  }
}

/// @see docs/wrappfile/instructions.md § "RETURN" - a name a body declares as more than one
/// kind of node is ambiguous (clarified 2026-12-11)
@Suite struct AmbiguousReturnTests {
  @Test func aNameDeclaredAsTwoKindsIsAmbiguous() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION serve
        STATE server = "up"
        START /bin/sleep 5 AS server
        RETURN server
      END
      APP --default-id=a.b
      SERVE AS api
      STOP api
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted == ["ambiguous-return@4"], "\(linted)")
  }

  @Test func itsKindSaysWhichAndTheOtherIsStillDeclared() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION serve
        STATE server = "up"
        START /bin/sleep 5 AS server
        RETURN --kind=process server
      END
      APP --default-id=a.b
      SERVE AS api
      STOP api
      RUN echo ${state.server}
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted == [], "\(linted)")
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    #expect(plan.steps.map(\.keyword) == ["START", "STOP", "RUN"])
    #expect(plan.steps[0].asName == "api")
    let commands = try await flow.commands()
    #expect(commands.last == "RUN echo 'up'", "\(commands)")
  }
}
