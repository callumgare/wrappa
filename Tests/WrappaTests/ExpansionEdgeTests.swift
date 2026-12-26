import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// @see docs/wrapp/blocks-and-scope.md § "In a `REGISTER` block"
@Suite struct ExpansionEdgeTests {
  /// @see docs/formats/plan.md § "Its schema" - names with their namespaces as a
  /// launch's read names them
  @Test func aModulesBodyReadsItsStatesThroughTheModulesName() async throws {
    let flow = try FlowCase(
      """
      USE ./m.wap
      STATE mode = "x"
      APP --default-id=a.b
      RUN echo ${state.mode}
      LAUNCH
        M::SHOW
      END
      """,
      files: [
        "m.wap":
          "STATE mode = \"a\"\nREGISTER INSTRUCTION show\n  RUN echo ${state.mode}\nEND\n"
      ])
    defer { flow.remove() }
    let plan = try #require(try await flow.plan().plan)
    let launch = plan.json["launch"]
    #expect(launch?["states"] == ["mode": "x", "m::mode": "a"])
    let command = launch?["statements"]?.arrayValue?.first?["arguments"]?.arrayValue?.first
    #expect(
      command?["command"]?.arrayValue?.last?["read"] == ["expression": ["read": "m::state.mode"]])
  }

  /// @see docs/wrapp/paths.md § "Paths without a scheme" - in the folder of the file
  /// whose line takes the path
  @Test func aPathGivenToAModulesInstructionIsResolvedWhereItsGiven() async throws {
    let flow = try FlowCase(
      """
      USE ./mods/m.wap
      APP --default-id=a.b
      M::SHOW data.txt --more=["b.txt"]
      LAUNCH /usr/bin/true
      """,
      files: [
        "mods/m.wap": """
        REGISTER INSTRUCTION show
          PARAM file --kind=host-relative-path
          PARAM more --option --kind=list --of=host-relative-path
          RUN echo ${param.file} ${param.more[0]}
        END
        """
      ])
    defer { flow.remove() }
    let plan = try #require(try await flow.plan().plan)
    let reads = plan.steps[0].arguments[0]["command"]?.arrayValue?.compactMap {
      $0["read"]?.stringValue
    }
    #expect(reads?.count == 2)
    #expect(reads?.allSatisfy { !$0.contains("/mods/") && $0.hasPrefix("/") } == true)
  }

  /// A module's instruction can use one its module registers after it: it's found where the
  /// instruction is defined, its module's top level as it ends.
  @Test func aModulesInstructionUsesOneRegisteredAfterIt() async throws {
    let flow = try FlowCase(
      "USE ./n.wap\nAPP --default-id=a.b\nN::A\nLAUNCH /usr/bin/true",
      files: [
        "n.wap":
          "REGISTER INSTRUCTION a\n  B\nEND\nREGISTER INSTRUCTION b\n  RUN echo b\nEND\n"
      ])
    defer { flow.remove() }
    #expect(try await flow.commands() == ["RUN echo b"])
  }

  /// @see docs/wrapp/blocks-and-scope.md § "Lexical scope" - ${error.…} is read only in
  /// the ELSE of a TRY
  @Test func aFailureIsntReadInABodyUsedInAnElse() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION say
        RUN echo ${error.message}
      END
      APP --default-id=a.b
      RUN true
      LAUNCH
        TRY
          RUN false
        ELSE
          SAY
        END
      END
      """)
    defer { flow.remove() }
    #expect(try await flow.plan().problems == ["undeclared-name@2"])
  }

  /// @see docs/wrapp/blocks-and-scope.md § "Body contexts" - a custom instruction's body
  /// counts as written where it's used, naming the chain
  @Test func aLayerHintThroughAnInstructionInAnotherIsAnError() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION hint
        LAYER-HINT
          RUN true
        END
      END
      APP --default-id=a.b
      LAYER-HINT
        HINT
      END
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    #expect(try await flow.plan().problems == ["wrong-context@8"])
  }

  /// @see docs/wrapp/blocks-and-scope.md § "In a `FOR`" - its body may not declare
  /// anything
  @Test func aLoopsBodyDeclaringThroughAnInstructionIsAnError() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION mk
        CONST made = 1
      END
      APP --default-id=a.b
      FOR i IN [1]
        MK
      END
      RUN true
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    #expect(try await flow.plan().problems == ["wrong-context@6"])
  }

  /// A body of what a launch holds makes an instruction a launch's only; one mixing a
  /// build's lines and a launch's is an error at the line that does (ruling, M2d review).
  /// @see docs/wrapp/blocks-and-scope.md § "Body contexts"
  @Test func aBodyIsABuildsOrALaunchs() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION retry
        TRY
          RUN /usr/bin/true
        END
      END
      REGISTER INSTRUCTION mixed
        ADD --checksum=sha256:\(String(repeating: "0", count: 64)) https://a.example/x Resources/x
        WHILE true
          RUN true
        END
      END
      APP --default-id=a.b
      RETRY
      RUN true
      LAUNCH
        RETRY
      END
      """)
    defer { flow.remove() }
    #expect(try await flow.lint() == ["wrong-context@8", "wrong-context@13"])
  }

  /// @see docs/wrapp/blocks-and-scope.md § "In an `IF`" - one declared only in a
  /// branch that may not run has no value after it
  @Test func aLaunchReadsAfterAnIfOnlyWhatEveryBranchDeclares() async throws {
    let flow = try FlowCase(
      """
      APP --default-id=a.b
      RUN true
      LAUNCH
        IF platform.arch == "arm64"
          CONST both = "a"
          CONST one = "a"
        ELSE
          CONST both = "b"
        END
        RUN echo ${const.both}
        RUN echo ${const.one}
      END
      """)
    defer { flow.remove() }
    #expect(try await flow.plan().problems == ["declared-in-branch-not-taken@11"])
  }

  /// @see docs/wrapp/blocks-and-scope.md § "In a `LAUNCH` block" - one in an
  /// instruction's body finds names where the instruction is defined
  @Test func aLaunchInABodyReadsWhereItsDefined() async throws {
    let flow = try FlowCase(
      """
      CONST early = "e"
      REGISTER INSTRUCTION setup
        LAUNCH
          RUN echo ${const.early} ${const.late}
        END
      END
      APP --default-id=a.b
      RUN true
      SETUP
      CONST late = "x"
      """)
    defer { flow.remove() }
    #expect(try await flow.plan().problems == ["undeclared-name@4"])
  }

  /// @see docs/check-ids.md § "`too-many-steps`"
  @Test func anExpansionGrowingWithoutEndStops() async throws {
    var text = ""
    for level in 0..<17 {
      text += "REGISTER INSTRUCTION i\(level)\n  I\(level + 1)\n  I\(level + 1)\nEND\n"
    }
    text += "REGISTER INSTRUCTION i17\n  RUN true\nEND\n"
    text += "APP --default-id=a.b\nI0\nLAUNCH /usr/bin/true\n"
    let flow = try FlowCase(text)
    defer { flow.remove() }
    let problems = try await flow.plan().problems
    #expect(problems.contains { $0.hasPrefix("too-many-steps@") }, "\(problems)")
  }
}
