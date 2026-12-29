import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// A `.wap` file (and its modules) in a folder of its own, planned or linted for an arm64 Mac.
struct FlowCase {
  let folder: URL
  let wrappa: Wrappa
  var request: BuildRequest

  init(_ text: String, files: [String: String] = [:]) throws {
    folder = try temporaryFolder("flow")
    for (name, contents) in files.merging(["app.wap": text], uniquingKeysWith: { $1 }) {
      let url = folder.appending(path: name)
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try contents.write(to: url, atomically: true, encoding: .utf8)
    }
    var configuration = Configuration(
      caches: .isolated(at: folder.appending(path: "caches")),
      resourceFolder: try builtProductsFolder())
    configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
    wrappa = try Wrappa(configuration: configuration)
    request = BuildRequest(file: folder.appending(path: "app.wap"))
    request.access.paths = [folder]
  }

  /// The plan, or the problems that stop it as `check@line`.
  func plan() async throws -> (plan: Plan?, problems: [String]) {
    do {
      return (try await wrappa.plan(request), [])
    } catch let error as WrappaError {
      return (nil, error.problems.map { "\($0.check)@\($0.location?.line ?? 0)" })
    }
  }

  /// Lint's problems as `check@line`.
  func lint() async throws -> [String] {
    try await wrappa.lint(request).problems.map { "\($0.check)@\($0.location?.line ?? 0)" }
  }

  /// The plan's steps' commands, as the shell would read them.
  func commands() async throws -> [String] {
    let planned = try await self.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    return plan.steps.flatMap(\.runnable).map(\.text)
  }

  func remove() { try? FileManager.default.removeItem(at: folder) }
}

/// @see docs/wrapp/instructions/if.md § "IF"
@Suite struct IfTests {
  /// @see docs/wrapp/blocks-and-scope.md § "In an `IF`" - one declared only in a branch
  /// that isn't taken has no value, so using it is an error when the build is planned
  @Test func aValueDeclaredOnlyInABranchNotTakenFailsWhereItsRead() async throws {
    let flow = try FlowCase(
      """
      APP --default-id=a.b
      IF platform.arch == "x86_64"
        VAR mode = "x"
      END
      RUN echo ${var.mode}
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    #expect(try await flow.plan().problems == ["declared-in-branch-not-taken@5"])
  }

  /// @see docs/cli/lint.md § "What it checks" - without the inputs a target reads, it's checked
  /// but not planned
  @Test func aConditionLintIsntGivenDecidesNothingAndFailsNothing() async throws {
    let flow = try FlowCase(
      """
      INPUT edition
      APP --default-id=a.b
      IF input.edition == "full"
        CONST extra = "yes"
      END
      RUN echo ${const.extra}
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    #expect(try await flow.lint() == [])
  }

  @Test func aConditionThatIsntABooleanIsAnError() async throws {
    let flow = try FlowCase(
      "APP --default-id=a.b\nIF 1\n  RUN true\nEND\nRUN true\nLAUNCH /usr/bin/true")
    defer { flow.remove() }
    #expect(try await flow.plan().problems == ["wrong-kind@2"])
  }
}

/// @see docs/wrapp/instructions/for.md § "FOR"
@Suite struct ForTests {
  /// @see docs/wrapp/blocks-and-scope.md § "In a `FOR`" - its item ends at its END
  @Test func itsNameEndsAtItsEnd() async throws {
    let flow = try FlowCase(
      """
      APP --default-id=a.b
      FOR x IN [1]
        RUN echo ${loop.x}
      END
      RUN echo ${loop.x}
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    #expect(try await flow.plan().problems == ["undeclared-name@5"])
  }

  /// @see docs/wrapp/blocks-and-scope.md § "In a `FOR`" - its item is read as
  /// `${loop.<name>}`, apart from a CONST of the same name
  @Test func aConstMayHaveItsName() async throws {
    let flow = try FlowCase(
      """
      APP --default-id=a.b
      CONST x = "one"
      FOR x IN ["two"]
        RUN echo ${const.x} ${loop.x}
      END
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let commands = try await flow.commands()
    #expect(commands == ["RUN echo 'one' 'two'"])
  }

  @Test func itGoesThroughAListOnly() async throws {
    let flow = try FlowCase(
      "APP --default-id=a.b\nFOR x IN \"ab\"\n  RUN echo ${loop.x}\nEND\nLAUNCH /usr/bin/true")
    defer { flow.remove() }
    #expect(try await flow.plan().problems == ["wrong-kind@2"])
  }
}

/// @see docs/wrapp/instructions/layer-hint.md § "LAYER-HINT"
@Suite struct LayerHintTests {
  /// @see docs/formats/plan.md § "The run order" - nesting is by in alone: that's a
  /// STAGE, the IF whose branch it's in, a FOR, a LAYER-HINT, or a custom or code
  /// instruction's use
  @Test func itsKeptAsANodeWithItsSteps() async throws {
    let flow = try FlowCase(
      "APP --default-id=a.b\nLAYER-HINT\n  RUN echo one\n  RUN echo two\nEND\nLAUNCH /usr/bin/true")
    defer { flow.remove() }
    let plan = try #require(try await flow.plan().plan)
    let node = try #require(plan.stages.last?.steps.first)
    #expect(node.keyword == "LAYER-HINT")
    #expect(node.body?.map(\.text) == ["RUN echo one", "RUN echo two"])
    // After the APP before it, as written, its body's runs in its run.
    let runs = plan.json["run-order"]?.arrayValue ?? []
    #expect(runs.count == 5)
    #expect(plan.json["statements"]?[3]?["instruction"] == "LAYER-HINT")
    #expect(runs[1]["statement"] == 4)
    #expect(runs[2]["in"] == 2 && runs[3]["in"] == 2)
    // Its steps are counted as the steps they are.
    #expect(plan.json["space"]?["unknown"]?.arrayValue?.count == 2)
  }
}

/// @see docs/wrapp/instructions/register.md § "REGISTER INSTRUCTION"
@Suite struct ExpansionTests {
  /// @see docs/formats/plan.md § "The run order" - a custom instruction's use is a run,
  /// its body's statements runs in it
  @Test func aUseInAnotherUsesBodyRunsInIt() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION inner
        RUN echo inner
      END
      REGISTER INSTRUCTION outer
        INNER
      END
      APP --default-id=a.b
      OUTER
      RUN echo here
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let plan = try #require(try await flow.plan().plan)
    // Statements: RUN 1, REGISTER 2, INNER 3, REGISTER 4, APP 5, OUTER 6, RUN 7, LAUNCH 8.
    let runs = plan.json["run-order"]?.arrayValue ?? []
    #expect(runs.map { $0["statement"] } == [2, 4, 5, 6, 3, 1, 7, 8])
    // OUTER's run (4) holds INNER's (5), which holds its RUN; the last RUN is at the top.
    #expect(runs[4]["in"] == 4 && runs[5]["in"] == 5)
    #expect(runs[3]["in"] == nil && runs[6]["in"] == nil)
  }

  /// @see docs/wrapp/instructions/param.md § "PARAM" - a default must be of its kind, and a
  /// value of another kind fails the plan
  @Test func aParamGivenAValueOfAnotherKindFailsThePlan() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION size
        PARAM width --option --kind=number --default=640
        RUN echo ${param.width}
      END
      APP --default-id=a.b
      SIZE
      SIZE --width=${platform.arch}
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    #expect(try await flow.plan().problems == ["wrong-kind@7"])
  }

  /// @see docs/wrapp/blocks-and-scope.md § "In a `REGISTER` block" - one in a body used
  /// at the top level is the top level's, and it's passed on as any of the stage's own is
  @Test func whatItDeclaresInAStageIsPassedOnThroughFrom() async throws {
    var flow = try FlowCase(
      """
      REGISTER INSTRUCTION setup
        CONST bin = "SharedSupport/bin"
      END
      STAGE base
        SETUP
        RUN true
      END
      STAGE game FROM base
        RUN echo ${const.bin}
        LAUNCH /usr/bin/true
      END
      APP --default-id=a.b
      """)
    defer { flow.remove() }
    flow.request.target = "game"
    let commands = try await flow.commands()
    #expect(commands == ["RUN true", "RUN echo 'SharedSupport/bin'"])
  }

  /// A module's instruction declares its names in the importer under the module's name, as
  /// the importer names a module's things (docs/modules/overview.md § "Its namespace").
  @Test func aModulesInstructionDeclaresUnderTheModulesName() async throws {
    let flow = try FlowCase(
      """
      USE ./tools.wap
      APP --default-id=a.b
      TOOLS::SETUP
      RUN echo ${tools::const.bin}
      LAUNCH /usr/bin/true
      """,
      files: ["tools.wap": "REGISTER INSTRUCTION setup\n  CONST bin = \"b\"\nEND\n"])
    defer { flow.remove() }
    let commands = try await flow.commands()
    #expect(commands == ["RUN echo 'b'"])
  }

  /// @see docs/execution-model.md § "What may be computed when" - a cycle is one error, at
  /// the first REGISTER INSTRUCTION of it in the file, naming the chain
  @Test func aCycleIsOneErrorNamingItsChain() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION a
        B
      END
      REGISTER INSTRUCTION b
        C
      END
      REGISTER INSTRUCTION c
        A
      END
      RUN true
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let report = try await flow.wrappa.lint(flow.request)
    #expect(report.problems.map(\.check) == ["recursive-instruction"])
    #expect(report.problems.first?.message.contains("A › B › C › A") == true)
  }

  /// @see docs/wrapp/instructions/return.md § "RETURN" - it's the last statement of the body, or of
  /// each branch of a final IF, so every path returns one handle, every branch the same kind
  @Test func everyPathReturnsOneKindOfHandle() async throws {
    let flow = try FlowCase(
      """
      REGISTER INSTRUCTION half
        PARAM fast --option --kind=bool
        IF param.fast
          RUN --detach sleep 1 AS fast
          RETURN fast
        END
      END
      REGISTER INSTRUCTION mixed
        PARAM fast --option --kind=bool
        IF param.fast
          RUN --detach sleep 1 AS p
          RETURN p
        ELSE
          MOUNT store=x AS m
          RETURN m
        END
      END
      REGISTER INSTRUCTION stated
        RUN --detach sleep 1 AS p
        RETURN --kind=signal p
      END
      RUN true
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let found = try await flow.lint()
    #expect(found == ["missing-return@3", "wrong-kind@15", "wrong-kind@20"])
  }
}

extension WrappaExtensionKit.JSONValue {
  /// A list's item, for reading a plan's JSON.
  subscript(index: Int) -> WrappaExtensionKit.JSONValue? {
    guard let items = arrayValue, items.indices.contains(index) else { return nil }
    return items[index]
  }
}
