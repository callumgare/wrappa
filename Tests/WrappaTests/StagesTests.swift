import CryptoKit
import Foundation
import Testing

@testable import Wrappa

/// A Wrappfile and the files beside it, in a folder of their own, planned or linted.
private struct Files {
  let folder: URL
  let wrappa: Wrappa
  var request: BuildRequest

  init(_ files: [String: String], allowed: Bool = true) throws {
    folder = try temporaryFolder("stages")
    for (name, text) in files {
      let url = folder.appending(path: name)
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try text.write(to: url, atomically: true, encoding: .utf8)
    }
    var configuration = Configuration(caches: .isolated(at: folder.appending(path: "caches")))
    configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
    wrappa = try Wrappa(configuration: configuration)
    request = BuildRequest(wrappfile: folder.appending(path: "Wrappfile"))
    if allowed { request.access.paths = [folder] }
  }

  /// The plan, or the problems that stop it as `check@line`.
  func plan() async throws -> (plan: Plan?, problems: [String]) {
    do {
      return (try await wrappa.plan(request), [])
    } catch let error as WrappaError {
      return (nil, error.problems.map { "\($0.check)@\($0.location?.line ?? 0)" })
    }
  }

  /// Lint's problems and warnings, as `check@file:line`.
  func lint() async throws -> (problems: [String], warnings: [String]) {
    let report = try await wrappa.lint(request)
    let shown = { (problem: Problem) in
      "\(problem.check)@\(problem.location.map { "\($0.file):\($0.line)" } ?? "-")"
    }
    return (report.problems.map(shown), report.warnings.map(shown))
  }

  func remove() { try? FileManager.default.removeItem(at: folder) }
}

/// @see docs/wrappfile/states-and-signals.md § "The run order"
@Suite struct RunOrderTests {
  /// @see docs/building/planning.md § "Its schema" - stages in the run order, a stage
  /// another one's step needs before it
  @Test func aStageAStageAddsFromIsListedBeforeIt() async throws {
    var files = try Files([
      "Wrappfile": """
      APP --default-id=a.b
      STAGE main FROM base
        ADD stage://tools/MacOS/t MacOS/t
        LAUNCH /usr/bin/true
      END
      STAGE tools
        RUN mkdir -p MacOS && touch MacOS/t
      END
      STAGE base
        RUN true
      END
      """
    ])
    defer { files.remove() }
    files.request.target = "main"
    let plan = try #require(try await files.plan().plan)
    #expect(plan.stages.map(\.name) == ["base", "tools", "main"])
    #expect(plan.stages.map(\.from) == [nil, nil, .stage("base")])
    #expect(plan.stages[2].steps[0].arguments[0] == "stage://tools/MacOS/t")
  }

  /// @see docs/wrappfile/blocks-and-scope.md § "The top level" - with a --target, the top
  /// level runs first, without a tree
  @Test func withATargetTheTopLevelsStepsAreSkippedAndItsDeclarationsKept() async throws {
    var files = try Files([
      "Wrappfile": """
      CONST name = "x"
      APP --default-id=a.b
      RUN echo skipped
      STAGE s
        RUN echo ${const.name}
        LAUNCH /usr/bin/true
      END
      """
    ])
    defer { files.remove() }
    files.request.target = "S"
    let plan = try #require(try await files.plan().plan)
    #expect(plan.target == "s")
    #expect(plan.stages.map(\.name) == ["s"])
    #expect(plan.steps.map(\.at.line) == [5])
  }

  /// @see docs/cli.md § "Check ids" - unknown-target
  @Test func anUnknownTargetIsAnError() async throws {
    var files = try Files(["Wrappfile": "APP --default-id=a.b\nRUN true\nLAUNCH /usr/bin/true"])
    defer { files.remove() }
    files.request.target = "nowhere"
    #expect(try await files.plan().problems == ["unknown-target@0"])
  }

  /// @see docs/wrappfile/instructions.md § "STAGE" - a value naming a stage is an error
  @Test func aValueGivenToFromIsAPath() async throws {
    var files = try Files([
      "Wrappfile": """
      INPUT previous
      APP --default-id=a.b
      STAGE s
        RUN true
      END
      STAGE t FROM ${input.previous}
        LAUNCH /usr/bin/true
      END
      """
    ])
    defer { files.remove() }
    files.request.target = "t"
    files.request.inputs["previous"] = "s"
    #expect(try await files.plan().problems == ["wrong-kind@6"])
  }

  /// @see docs/wrappfile/instructions.md § "STAGE" - a path is read only if it's allowed
  @Test func aFolderBuiltFromIsReadOnlyWhenAllowed() async throws {
    var files = try Files(
      [
        "Wrappfile": "APP --default-id=a.b\nSTAGE s FROM ./old\n  LAUNCH /usr/bin/true\nEND",
        "old/x.txt": "x",
      ], allowed: false)
    defer { files.remove() }
    files.request.target = "s"
    #expect(try await files.plan().problems == ["path-not-allowed@2"])
  }

  /// The plan as text shows what each stage is built from.
  @Test func thePlanAsTextShowsEachStagesFrom() async throws {
    var files = try Files([
      "Wrappfile": """
      APP --default-id=a.b
      STAGE base
        RUN true
      END
      STAGE game FROM base
        RUN true
        LAUNCH /usr/bin/true
      END
      """
    ])
    defer { files.remove() }
    files.request.target = "game"
    let plan = try #require(try await files.plan().plan)
    #expect(plan.text.contains("STAGE game FROM base\n"))
  }
}

/// @see docs/wrappfile/blocks-and-scope.md § "Finding a name"
@Suite struct ScopeRuleTests {
  /// @see docs/wrappfile/blocks-and-scope.md § "Scope blocks" - a stage can use what's
  /// registered in the top level before it runs, above it in the stage, or in a stage
  /// it's built FROM
  @Test func anInstructionIsUsedOnlyWhereItsRegistered() async throws {
    let files = try Files([
      "Wrappfile": """
      APP --default-id=a.b
      STAGE base
        REGISTER INSTRUCTION hello
          RUN echo hello
        END
      END
      STAGE other
        HELLO
      END
      RUN true
      LAUNCH /usr/bin/true
      """
    ])
    defer { files.remove() }
    #expect(try await files.lint().problems == ["undeclared-name@Wrappfile:8"])
  }

  /// @see docs/wrappfile/blocks-and-scope.md § "Inherited scope" - STAGE … FROM <stage>
  /// passes on everything the stage had at its end, the top level's included
  @Test func aNameInheritedTwiceFromOneDeclarationIsntDeclaredTwice() async throws {
    var files = try Files([
      "Wrappfile": """
      CONST title = "Drift"
      APP --default-id=a.b
      STAGE base
        RUN echo ${const.title}
      END
      STAGE game FROM base
        RUN echo ${const.title}
        LAUNCH /usr/bin/true
      END
      """
    ])
    defer { files.remove() }
    files.request.target = "game"
    #expect(try await files.plan().problems == [])
  }

  /// @see docs/wrappfile/instructions.md § "STAGE" - a FROM stage passes on what it
  /// records; a stage with none has its parent's
  @Test func aModulesStageStartsFromNoneOfItsTopLevelsRecords() async throws {
    var files = try Files([
      "Wrappfile": """
      USE ./engine.wrappfile
      APP --default-id=a.b
      STAGE game FROM engine::base
        RUN true
      END
      """,
      "engine.wrappfile": """
      APP --name=Engine
      LAUNCH /usr/bin/false
      STAGE base
        RUN true
      END
      """,
    ])
    defer { files.remove() }
    files.request.target = "game"
    #expect(try await files.plan().problems == ["no-launch@0"])
  }
}

/// @see docs/modules/overview.md § "Importing"
@Suite struct ModuleImportTests {
  /// @see docs/modules/overview.md § "Importing" - read only when it's allowed, or pinned
  /// by --checksum
  @Test func aModuleIsReadWhenAllowedOrPinned() async throws {
    let module = "CONST bin = \"MacOS/tool\"\n"
    let hash = SHA256.hash(data: Data(module.utf8)).map { String(format: "%02x", $0) }.joined()
    let wrappfile = { (checksum: String) in
      "USE \(checksum)./tools.wrappfile\nAPP --default-id=a.b --name=${tools::const.bin}\n"
        + "RUN true\nLAUNCH /usr/bin/true"
    }
    let refused = try Files(
      ["Wrappfile": wrappfile(""), "tools.wrappfile": module], allowed: false)
    defer { refused.remove() }
    #expect(try await refused.plan().problems == ["path-not-allowed@1"])
    let pinned = try Files(
      ["Wrappfile": wrappfile("--checksum=sha256:\(hash) "), "tools.wrappfile": module],
      allowed: false)
    defer { pinned.remove() }
    #expect(try await pinned.plan().plan?.app.name == "MacOS/tool")
    let wrong = try Files(
      [
        "Wrappfile": wrappfile("--checksum=sha256:\(String(repeating: "0", count: 64)) "),
        "tools.wrappfile": module,
      ], allowed: false)
    defer { wrong.remove() }
    #expect(try await wrong.plan().problems == ["checksum-mismatch@1"])
  }

  /// @see docs/modules/overview.md § "Its name" - a file name that doesn't make one needs AS
  @Test func aFileNamedAppNeedsAName() async throws {
    let files = try Files([
      "Wrappfile":
        "USE ./app.wrappfile\nUSE ./app.wrappfile AS kit\nAPP --default-id=a.b\nRUN true\nLAUNCH /usr/bin/true",
      "app.wrappfile": "CONST a = 1",
    ])
    defer { files.remove() }
    #expect(try await files.lint().problems == ["module-name-needed@Wrappfile:1"])
  }

  /// @see docs/modules/overview.md § "Its namespace" - names nest: b::c::helper
  @Test func namesNestThroughModulesOfModules() async throws {
    let files = try Files([
      "Wrappfile":
        "USE ./b.wrappfile\nAPP --default-id=a.b --name=${b::c::const.x}\nRUN true\nLAUNCH /usr/bin/true",
      "b.wrappfile": "USE ./c.wrappfile",
      "c.wrappfile": "CONST x = \"deep\"",
    ])
    defer { files.remove() }
    #expect(try await files.plan().plan?.app.name == "deep")
  }

  /// @see docs/modules/overview.md § "Importing directly" - a name it brings that the
  /// importer already has fails the build
  @Test func aStageADirectImportBringsMayNotShareAStagesName() async throws {
    let files = try Files([
      "Wrappfile": """
      USE ./engine.wrappfile DIRECTLY
      APP --default-id=a.b
      RUN true
      LAUNCH /usr/bin/true
      STAGE base
        RUN true
      END
      """,
      "engine.wrappfile": "STAGE base\n  RUN true\nEND",
    ])
    defer { files.remove() }
    #expect(try await files.lint().problems == ["declared-twice@Wrappfile:1"])
  }

  /// @see docs/modules/overview.md § "Its params" - each value of its PARAM's kind
  @Test func aParamGivenIsOfItsKind() async throws {
    let files = try Files([
      "Wrappfile":
        "USE ./sized.wrappfile --size=big\nAPP --default-id=a.b\nRUN true\nLAUNCH /usr/bin/true",
      "sized.wrappfile": "PARAM size --kind=number\nCONST s = param.size",
    ])
    defer { files.remove() }
    #expect(try await files.plan().problems == ["wrong-kind@1"])
  }

  /// @see docs/modules/overview.md § "Its params" - a module built rather than imported
  /// gives each its default, and one without a default fails the build
  @Test func aFileBuiltGivesItsParamsTheirDefaults() async throws {
    let files = try Files([
      "Wrappfile":
        "PARAM name --default=Drift\nPARAM other\nAPP --default-id=a.b --name=${param.name}\nRUN true\nLAUNCH /usr/bin/true"
    ])
    defer { files.remove() }
    #expect(try await files.plan().problems == ["missing-option@2"])
  }

  /// @see docs/building/planning.md § "Its schema" - --target names a module's stage
  /// through the module's name
  @Test func aTargetIsAModulesStageThroughItsName() async throws {
    var files = try Files([
      "Wrappfile": "USE ./engine.wrappfile\nAPP --default-id=a.b\nRUN true\nLAUNCH /usr/bin/true",
      "engine.wrappfile": "STAGE base\n  RUN true\n  LAUNCH /usr/bin/true\nEND",
    ])
    defer { files.remove() }
    files.request.target = "engine::base"
    let plan = try #require(try await files.plan().plan)
    #expect(plan.target == "engine::base")
    #expect(plan.stages.map(\.name) == ["engine::base"])
  }
}

/// `wrappa plan`'s text.
@Suite struct PlanTextTests {
  /// docs/isolation.md § "How one is resolved" - `wrappa plan` shows each program a step
  /// uses, as resolved.
  @Test func thePlanAsTextShowsEachStepsPrograms() async throws {
    let folder = try temporaryFolder("programs")
    defer { try? FileManager.default.removeItem(at: folder) }
    let tool = folder.appending(path: "tools/bin/build-site")
    try FileManager.default.createDirectory(
      at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "#!/bin/sh\n".write(to: tool, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
    try "APP --default-id=a.b\nRUN build-site --out x\nLAUNCH /usr/bin/true\n".write(
      to: folder.appending(path: "Wrappfile"), atomically: true, encoding: .utf8)
    let toolsFolder = folder.appending(path: "tools/bin").path(percentEncoded: false)
    var configuration = Configuration(
      caches: .isolated(at: folder.appending(path: "caches")),
      searchPath: .explicit([toolsFolder, "/usr/bin", "/bin"]))
    configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
    let plan = try await Wrappa(configuration: configuration).plan(
      BuildRequest(wrappfile: folder.appending(path: "Wrappfile")))
    // Its real path, `/private/var/…`.
    #expect(plan.text.contains("RUN build-site --out x    # Wrappfile:2\n  # uses build-site /"))
    #expect(
      plan.text.contains("/tools/bin/build-site, interpreter (/bin/sh)\n"), "\(plan.text)")
  }
}
