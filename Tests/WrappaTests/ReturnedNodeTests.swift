import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// The launch's steps of a plan, as JSON.
private func launchSteps(_ plan: Plan) -> [JSONValue] {
  plan.json["launch"]?["statements"]?.arrayValue ?? []
}

/// `RETURN <name>` of each node a body declares that makes a handle.
/// @see docs/wrapp/instructions/return.md § "RETURN" - `RETURN <handle>`, one the body made and
/// named
@Suite struct ReturnedDeclarationTests {
  @Test(arguments: [false, true])
  func aDeclaredVariableReturnedIsTheCallers(inLaunch: Bool) async throws {
    let uses = """
      MODE AS mode
      SET mode = "b"
      RUN echo ${var.mode}
      """
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION mode
        VAR m = "a"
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
      #expect(steps.map { $0["keyword"] } == ["VAR", "SET", "RUN"])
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

  /// @see docs/wrapp/instructions/return.md § "RETURN" - declared where the caller names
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
      RUN
        /usr/bin/true
      WITH
        MOUNT store --source=c --target=Resources/c
      END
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

/// @see docs/wrapp/instructions/return.md § "RETURN" - a name a body declares as more than one
/// kind of node is ambiguous (clarified 2026-12-11)
@Suite struct AmbiguousReturnTests {
  @Test func aNameDeclaredAsTwoKindsIsAmbiguous() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION serve
        VAR server = "up"
        RUN --detach /bin/sleep 5 AS server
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
        VAR server = "up"
        RUN --detach /bin/sleep 5 AS server
        RETURN --kind=process server
      END
      APP --default-id=a.b
      SERVE AS api
      STOP api
      RUN echo ${var.server}
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted == [], "\(linted)")
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    #expect(plan.steps.map(\.keyword) == ["RUN", "STOP", "RUN"])
    #expect(plan.steps[0].asName == "api")
    let commands = try await flow.commands()
    #expect(commands.last == "RUN echo 'up'", "\(commands)")
  }
}

/// `RETURN <name>` of a name a use declared with `AS`: what that use returns, of whatever
/// kind, passed on through two levels.
/// @see docs/wrapp/instructions/return.md § "RETURN" - a use's AS name may be returned
@Suite struct NestedReturnTests {
  /// Two instructions, `inner` declaring a node and returning it, and `outer` using it and
  /// returning what it returns.
  static func pair(_ declaration: String) -> String {
    """
    REGISTER INSTRUCTION inner
      \(declaration)
      RETURN m
    END
    REGISTER INSTRUCTION outer
      INNER AS x
      RETURN x
    END

    """
  }

  @Test(arguments: [false, true])
  func aVariableReturnedThroughTwoLevelsIsTheCallers(inLaunch: Bool) async throws {
    let uses = """
      OUTER AS y
      SET y = "c"
      RUN echo ${var.y}
      """
    let flow = try FlowCase(
      Self.pair("VAR m = \"a\"") + "APP --default-id=a.b\n"
        + (inLaunch
          ? "RUN /usr/bin/true\nLAUNCH\n" + uses + "\nEND" : uses + "\nLAUNCH /usr/bin/true"))
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted == [], "\(linted)")
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    if inLaunch {
      let steps = launchSteps(plan)
      #expect(steps.map { $0["keyword"] } == ["VAR", "SET", "RUN"])
      #expect(steps[0]["arguments"] == [["value": "y"]])
      #expect(steps[1]["arguments"] == [["value": "y"]])
    } else {
      let commands = try await flow.commands()
      #expect(commands == ["RUN echo 'c'"], "\(commands)")
    }
  }

  @Test(arguments: [false, true])
  func aSignalReturnedThroughTwoLevelsIsTheCallers(inLaunch: Bool) async throws {
    let uses = """
      OUTER AS up
      TRIGGER up
      """
    let flow = try FlowCase(
      Self.pair("SIGNAL m ON MANUAL TRIGGER") + "APP --default-id=a.b\n"
        + (inLaunch
          ? "RUN /usr/bin/true\nLAUNCH\n" + uses + "\nEND" : uses + "\nLAUNCH /usr/bin/true"))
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

  @Test func aStoreReturnedThroughTwoLevelsIsTheCallers() async throws {
    let flow = try FlowCase(
      Self.pair("STORE m --retention=cache --key=k")
        + """
        APP --default-id=a.b
        OUTER AS c
        RUN
          /usr/bin/true
        WITH
          MOUNT store --source=c --target=Resources/c
        END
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
  }

  @Test func aProcessReturnedThroughTwoLevelsIsTheCallers() async throws {
    let flow = try FlowCase(
      Self.pair("RUN --detach /bin/sleep 5 AS m")
        + """
        APP --default-id=a.b
        OUTER AS api
        STOP api
        LAUNCH /usr/bin/true
        """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted == [], "\(linted)")
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    #expect(plan.steps.map(\.keyword) == ["RUN", "STOP"])
    #expect(plan.steps[0].asName == "api")
  }

  /// @see docs/wrapp/instructions/return.md § "RETURN" - a name the body declares as more than
  /// one kind of node is ambiguous (clarified 2026-12-11)
  @Test func aUsesNameTheBodyAlsoDeclaresAsAnotherKindIsAmbiguous() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION inner
        VAR m = "a"
        RETURN m
      END
      REGISTER INSTRUCTION outer
        INNER AS x
        RUN --detach /bin/sleep 5 AS x
        RETURN x
      END
      APP --default-id=a.b
      OUTER AS y
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted == ["ambiguous-return@8"], "\(linted)")
  }
}

/// `RETURN SIGNAL ON <watcher>`: the one-line `SIGNAL` with its name left out.
/// @see docs/wrapp/instructions/return.md § "RETURN" - `RETURN <a node that makes one>`, with
/// its name left out wherever it would be
@Suite struct ReturnedOneLineSignalTests {
  @Test(arguments: [false, true])
  func aOneLineSignalIsReturned(inLaunch: Bool) async throws {
    let uses = """
      READY AS up
      TRIGGER up
      """
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION ready
        RETURN SIGNAL ON MANUAL TRIGGER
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

  @Test func oneWithANameIsWrong() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION ready
        RETURN SIGNAL r ON MANUAL TRIGGER
      END
      APP --default-id=a.b
      READY AS up
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted == ["wrong-argument-count@2"], "\(linted)")
  }
}
