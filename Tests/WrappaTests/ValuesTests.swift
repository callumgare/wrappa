import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// A `.wap` file of the given text in a folder of its own, with the given files, and a
/// `Wrappa` for a fixed Mac.
private struct Case {
  let folder: URL
  let wrappa: Wrappa
  var request: BuildRequest

  init(_ text: String, files: [String] = []) throws {
    folder = try temporaryFolder("values")
    let file = folder.appending(path: "app.wap")
    try withAStep(text).write(to: file, atomically: true, encoding: .utf8)
    for name in files {
      let url = folder.appending(path: name)
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try "x".write(to: url, atomically: true, encoding: .utf8)
    }
    var configuration = Configuration(caches: .isolated(at: folder.appending(path: "caches")))
    configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
    wrappa = try Wrappa(configuration: configuration)
    request = BuildRequest(file: file)
  }

  /// The plan, or the problems that stop it as `check@line`.
  func plan() async throws -> Planned {
    do {
      return Planned(plan: try await wrappa.plan(request))
    } catch let error as WrappaError {
      return Planned(problems: error.problems.map { "\($0.check)@\($0.location?.line ?? 0)" })
    }
  }

  /// Lint's problems and warnings, as `check@line`.
  func lint() async throws -> (problems: [String], warnings: [String]) {
    let report = try await wrappa.lint(request)
    return (
      report.problems.map { "\($0.check)@\($0.location?.line ?? 0)" },
      report.warnings.map { "\($0.check)@\($0.location?.line ?? 0)" }
    )
  }

  func remove() { try? FileManager.default.removeItem(at: folder) }
}

/// A plan, or the problems that stopped it.
private struct Planned {
  var plan: Plan?
  var problems: [String]?
}

/// A `.wap` file with a top-level step, after its own lines, if it has none: a file with no
/// top-level steps can't be built without a target
/// (docs/wrapp/blocks-and-scope.md § "The top level").
func withAStep(_ text: String) -> String {
  let steps = ["ADD ", "RUN ", "EDIT "]
  let hasOne = text.split(separator: "\n").contains { line in
    steps.contains { line.uppercased().hasPrefix($0) }
  }
  return hasOne ? text : text + "\nRUN true"
}

/// @see docs/swift-api.md § "Describing a build"
@Suite struct GivenInputTests {
  @Test func aValueIsTakenAsItIs() async throws {
    var test = try Case(
      "INPUT sizes --kind=list --of=number\nAPP --default-id=a.b\nLAUNCH /usr/bin/true ${input.sizes}"
    )
    defer { test.remove() }
    test.request.inputs["sizes"] = .value([640, 800])
    let plan = try #require(try await test.plan().plan)
    #expect(plan.inputs == ["sizes": [640, 800]])
    #expect(plan.launch?.arguments == [["value": "640"], ["value": "800"]])
  }

  /// @see docs/wrapp/instructions/input.md § "What it allows"
  @Test func aPathGivenMayBeReadBeneathIt() async throws {
    var test = try Case(
      "INPUT disc --kind=host-relative-path\nAPP --default-id=a.b\n"
        + "ADD ${input.disc}/setup.txt Resources/\nLAUNCH /usr/bin/true",
      files: ["disc/setup.txt"])
    defer { test.remove() }
    let disc = test.folder.appending(path: "disc")
    test.request.inputs["disc"] = .hostRelativePath(disc)
    let plan = try #require(try await test.plan().plan)
    let path = Access.realPathText(disc)  // docs/wrapp/paths.md § "Paths given to wrappa"
    #expect(plan.inputs == ["disc": .string(path)])
    #expect(plan.inputAccess.paths == [path])
  }

  /// @see docs/wrapp/instructions/input.md § "What it allows"
  @Test func aURLGivenMayBeRequested() async throws {
    var test = try Case(
      "INPUT patch --kind=url\nAPP --default-id=a.b --name=${input.patch}\nLAUNCH /usr/bin/true")
    defer { test.remove() }
    test.request.inputs["patch"] = .url(URL(string: "https://example.com/p.zip")!)
    let plan = try #require(try await test.plan().plan)
    #expect(plan.inputAccess.requests == ["https://example.com/p.zip"])
    test.request.inputs["patch"] = "ftp://example.com/p.zip"
    #expect(try await test.plan().problems == ["wrong-kind@1"])
  }

  /// A path or URL given to an input of another kind is an error naming both.
  @Test func aPathGivenToTextIsAnError() async throws {
    var test = try Case(
      "INPUT mode\nAPP --default-id=a.b --name=${input.mode}\nLAUNCH /usr/bin/true")
    defer { test.remove() }
    test.request.inputs["mode"] = .hostRelativePath(test.folder)
    #expect(try await test.plan().problems == ["wrong-kind@1"])
  }

  /// @see docs/wrapp/instructions/input.md § "Its value" - a value that doesn't parse as the
  /// input's kind, at its INPUT
  @Test func aDefaultIsOfItsKind() async throws {
    let test = try Case(
      "INPUT n --kind=number --default=abc\nAPP --default-id=a.b\nLAUNCH /usr/bin/true ${input.n}")
    defer { test.remove() }
    #expect(try await test.plan().problems == ["wrong-kind@1"])
  }
}

/// @see docs/cli.md § "What it checks" - without the inputs a target reads, it's checked
/// but not planned
@Suite struct LintWithoutInputsTests {
  @Test func aTargetReadingAnInputItIsntGivenIsCheckedNotPlanned() async throws {
    let test = try Case(
      "INPUT program\nCONST n = 1 + \"a\"\nAPP --default-id=a.b\nLAUNCH ${input.program}")
    defer { test.remove() }
    #expect(try await test.lint().problems == ["wrong-operand@2"])
  }

  @Test func givenItsInputsItsPlanned() async throws {
    var test = try Case("INPUT program\nAPP --default-id=a.b\nLAUNCH ${input.program}")
    defer { test.remove() }
    test.request.inputs["program"] = "MacOS/tool"
    #expect(try await test.lint().problems == [])
    test.request.inputs["program"] = "../../x"
    let problems = try await test.lint().problems
    #expect(problems == ["wrong-kind@3"])
  }
}

/// @see docs/wrapp/blocks-and-scope.md § "Inherited scope"
@Suite struct TopLevelScopeTests {
  @Test func aNameIsDeclaredOnce() async throws {
    let test = try Case(
      "CONST a = 1\nCONST a = 2\nSTATE a = 3\nAPP --default-id=a.b --name=${const.a}-${state.a}\n"
        + "LAUNCH /usr/bin/true")
    defer { test.remove() }
    #expect(try await test.plan().problems == ["declared-twice@2"])
  }

  @Test func aNameIsReadOnlyBelowItsDeclaration() async throws {
    let test = try Case(
      "APP --default-id=a.b --name=${const.late}\nCONST late = \"x\"\nLAUNCH /usr/bin/true")
    defer { test.remove() }
    let report = try await test.wrappa.lint(test.request)
    #expect(report.problems.map(\.check) == ["undeclared-name"])
    #expect(report.problems.first?.message.contains("declared below, on line 2") == true)
  }

  /// @see docs/wrapp/instructions/set.md § "SET"
  @Test func aSetNamesAState() async throws {
    let test = try Case(
      "CONST c = 1\nSET c = 2\nAPP --default-id=a.b --name=n${const.c}\nLAUNCH /usr/bin/true")
    defer { test.remove() }
    let problems = try await test.plan().problems
    #expect(problems == ["undeclared-name@2"])
  }
}

/// @see docs/wrapp/types.md § "Kinds"
@Suite struct DeclaredKindTests {
  @Test func aKindIsOneWrappaHas() async throws {
    let test = try Case(
      "CONST a --kind=string = \"x\"\nCONST b --kind=process = \"x\"\n"
        + "CONST c --kind=text --of=number = \"x\"\nCONST d --kind=text --min=1 = \"x\"\n"
        + "CONST e --kind=number --pattern=^1 = 1\n"
        + "APP --default-id=a.b --name=${const.a}${const.b}${const.c}${const.d}${const.e}\n"
        + "LAUNCH /usr/bin/true")
    defer { test.remove() }
    #expect(
      try await test.plan().problems == [
        "unknown-kind@1", "wrong-kind@2", "wrong-kind@3", "wrong-kind@4", "wrong-kind@5",
      ])
  }

  @Test func oneOfTakesAListWrittenAsOne() async throws {
    let test = try Case(
      "STATE r --one-of=[\"a,b\", \"c\"] = \"a,b\"\nAPP --default-id=a.b --name=${state.r}\n"
        + "LAUNCH /usr/bin/true")
    defer { test.remove() }
    #expect(try await test.plan().plan?.app.name == "a,b")
  }

  /// @see docs/wrapp/types.md § "A state's or constant's kind" - with --kind and no
  /// value, reading it before a SET is an error
  @Test func aStateWithAKindAndNoValueIsSetBeforeItsRead() async throws {
    let test = try Case(
      "STATE a --kind=number\nSET a = 2\nAPP --default-id=a.b --name=n${state.a}\nLAUNCH /usr/bin/true"
    )
    defer { test.remove() }
    #expect(try await test.plan().plan?.app.name == "n2")
    let early = try Case(
      "STATE a --kind=number\nAPP --default-id=a.b --name=n${state.a}\nSET a = 2\n"
        + "LAUNCH /usr/bin/true")
    defer { early.remove() }
    #expect(try await early.plan().problems == ["state-not-set@2"])
  }
}

/// Values nesting past what wrappa reads are refused, never crash it.
/// @see docs/check-ids.md § "`too-deep`"
@Suite struct TooDeepTests {
  @Test func anExpressionNestedTooDeepIsRefused() async throws {
    let nested = String(repeating: "(", count: 70) + "1" + String(repeating: ")", count: 70)
    let test = try Case("CONST a = \(nested)\nAPP --default-id=a.b\nRUN true\nLAUNCH /usr/bin/true")
    defer { test.remove() }
    #expect(try await test.plan().problems == ["too-deep@1"])
  }

  @Test func aLongChainOfOperatorsIsWorkedOutWithoutRecursingOnEach() async throws {
    let chain = Array(repeating: "1", count: 500).joined(separator: " + ")
    let test = try Case(
      "CONST a = \(chain)\nAPP --default-id=a.b --name=n${const.a}\nRUN true\nLAUNCH /usr/bin/true")
    defer { test.remove() }
    let planned = try await test.plan()
    #expect(planned.plan?.app.name == "n500", "\(planned.problems)")
    let longer = Array(repeating: "1", count: 1002).joined(separator: " + ")
    let refused = try Case(
      "CONST a = \(longer)\nAPP --default-id=a.b\nRUN true\nLAUNCH /usr/bin/true")
    defer { refused.remove() }
    #expect(try await refused.plan().problems == ["too-deep@1"])
  }

  @Test func aGivenValueNestedTooDeepIsRefused() async throws {
    var test = try Case(
      "INPUT x --kind=any\nAPP --default-id=a.b --name=${input.x}\nRUN true\nLAUNCH /usr/bin/true")
    defer { test.remove() }
    test.request.inputs["x"] = .text(
      String(repeating: "[", count: 400) + String(repeating: "]", count: 400))
    #expect(try await test.plan().problems == ["too-deep@1"])
  }

  /// @see docs/wrapp/types.md § "Values" - a whole number beyond ±2^53 is an error
  @Test func aNumberBeyondTwoToTheFiftyThreeIsRefused() async throws {
    let test = try Case(
      "CONST a = 9007199254740993\nAPP --default-id=a.b --name=${const.a}\nRUN true\n"
        + "LAUNCH /usr/bin/true")
    defer { test.remove() }
    #expect(try await test.plan().problems == ["number-too-large@1"])
    var given = try Case(
      "INPUT n --kind=number\nAPP --default-id=a.b --name=${input.n}\nRUN true\nLAUNCH /usr/bin/true"
    )
    defer { given.remove() }
    given.request.inputs["n"] = "12345678901234567890"
    #expect(try await given.plan().problems == ["number-too-large@1"])
  }

  /// @see docs/wrapp/value-expressions.md § "Expressions" - a number as JSON writes one
  @Test func aLeadingZeroIsntANumber() async throws {
    let test = try Case("CONST a = 01\nAPP --default-id=a.b\nRUN true\nLAUNCH /usr/bin/true")
    defer { test.remove() }
    #expect(try await test.plan().problems == ["bad-expression@1"])
  }
}

/// @see docs/wrapp/instructions/input.md § "Its value" - each path a list or object input holds
@Suite struct PathsInGivenValuesTests {
  @Test func eachPathInAListIsResolvedCheckedAndAllowed() async throws {
    var test = try Case(
      "INPUT discs --kind=list --of=host-relative-path\nAPP --default-id=a.b\n"
        + "ADD ${input.discs[1]}/setup.txt Resources/\nLAUNCH /usr/bin/true",
      files: ["one/setup.txt", "two/setup.txt"])
    defer { test.remove() }
    let one = test.folder.appending(path: "one").path(percentEncoded: false)
    let two = test.folder.appending(path: "x/../two").path(percentEncoded: false)
    test.request.inputs["discs"] = .value([.string(one), .string(two)])
    let plan = try #require(try await test.plan().plan)
    // docs/wrapp/paths.md § "Paths given to wrappa" - links followed (`/private/var/…`)
    let real = [one, two].map { Access.realPathText(URL(fileURLWithPath: $0)) }
    #expect(plan.inputs == ["discs": [.string(real[0]), .string(real[1])]])
    #expect(plan.inputAccess.paths == real)
    test.request.inputs["discs"] = .value([.string(one), .string(one + "-not")])
    #expect(try await test.plan().problems == ["file-missing@1"])
  }

  @Test func aURLIsntAPath() async throws {
    var test = try Case(
      "INPUT disc --kind=host-relative-path\nAPP --default-id=a.b --name=${input.disc}\n"
        + "RUN true\nLAUNCH /usr/bin/true")
    defer { test.remove() }
    test.request.inputs["disc"] = "file:///etc"
    #expect(try await test.plan().problems == ["wrong-kind@1"])
  }
}

/// @see docs/wrapp/syntax.md § "A raw command" - a list is one word for each item only
/// as a word of its own
@Suite struct ListGluedInARawCommandTests {
  @Test func aListGluedToTextIsAnError() async throws {
    let test = try Case(
      "CONST flags = [\"-a\"]\nCONST empty --kind=list = []\nAPP --default-id=a.b\n"
        + "RUN make --flags=${const.flags}\nRUN echo x${const.empty}y\nRUN make ${const.flags}\n"
        + "LAUNCH /usr/bin/true")
    defer { test.remove() }
    #expect(try await test.plan().problems == ["value-not-quotable@4", "value-not-quotable@5"])
  }
}

/// @see docs/wrapp/types.md § "Kinds" - --pattern, ICU's regular expressions
@Suite struct PatternTests {
  @Test func aPatternThatIsntARegularExpressionIsAnError() async throws {
    let test = try Case(
      "INPUT a --pattern=\"a(\" --default=x\nAPP --default-id=a.b --name=${input.a}\nRUN true\n"
        + "LAUNCH /usr/bin/true")
    defer { test.remove() }
    #expect(try await test.plan().problems == ["bad-pattern@1"])
  }
}

/// @see docs/wrapp/syntax.md § "A raw command"
@Suite struct RawCommandValueTests {
  @Test func aValueReachesTheShellAsExactlyItself() async throws {
    let test = try Case(
      "CONST dir = \"/Volumes/Drift Disc 1\"\nCONST flags = [\"-a\", \"it's\"]\nCONST n = 3\n"
        + "RUN cp -R ${const.dir}/Data \"${const.dir}/x\" '${const.flags[1]}' ${const.flags} ${const.n}\n"
        + "APP --default-id=a.b\nLAUNCH /usr/bin/true")
    defer { test.remove() }
    let plan = try #require(try await test.plan().plan)
    #expect(
      plan.steps.first?.text
        == #"RUN cp -R '/Volumes/Drift Disc 1'/Data "/Volumes/Drift Disc 1/x" 'it'\''s' '-a' 'it'\''s' 3"#
    )
  }

  @Test func anEmptyListIsNoWord() async throws {
    let test = try Case(
      "CONST none --kind=list = []\nRUN make ${const.none}\nAPP --default-id=a.b\nLAUNCH /usr/bin/true"
    )
    defer { test.remove() }
    #expect(try await test.plan().plan?.steps.first?.text == "RUN make ")
  }
}

/// @see docs/wrapp/instructions/launch.md § "LAUNCH" - its arguments are text
@Suite struct LaunchArgumentTests {
  @Test func aListIsOneArgumentForEachItemAndAnObjectAnError() async throws {
    let test = try Case(
      "CONST l --kind=list = [1, \"b c\"]\nCONST o = {a: 1}\nAPP --default-id=a.b\n"
        + "LAUNCH /usr/bin/true ${const.l} --x=${const.l[0]}\nLAUNCH /usr/bin/true ${const.o}")
    defer { test.remove() }
    let problems = try await test.plan().problems
    #expect(problems == ["value-not-text@5"])
    let ok = try Case(
      "CONST l --kind=list = [1, \"b c\"]\nAPP --default-id=a.b\nLAUNCH /usr/bin/true ${const.l} --x=${const.l[0]}"
    )
    defer { ok.remove() }
    let arguments = try await ok.plan().plan?.launch?.arguments
    #expect(arguments == [["value": "1"], ["value": "b c"], ["value": "--x=1"]])
  }
}

/// A one-program launch reads `${platform.…}` when the app is opened, and a state at its
/// value at the build's end.
///
/// @see docs/execution-model.md § "When a value is known"
/// @see docs/wrapp/states-and-signals.md § "Known when planning"
@Suite struct LaunchReadsWhenReachedTests {
  @Test func thePlatformIsReadWhenTheAppIsOpenedAndAStateAtTheBuildsEnd() async throws {
    let test = try Case(
      "STATE s = \"a\"\nAPP --default-id=a.b\nLAUNCH /usr/bin/printf ${platform.arch} ${state.s} "
        + "x-${state.s}\nSET s = \"b\"")
    defer { test.remove() }
    let arguments = try await test.plan().plan?.launch?.arguments
    #expect(
      arguments == [
        ["expression": ["read": "platform.arch"]], ["value": "b"], ["value": "x-b"],
      ])
  }
}

/// @see docs/wrapp/value-expressions.md § "Expressions" - lint warns about a `-`
/// without spaces between two names
@Suite struct ValueWarningTests {
  @Test func aPlanCarriesItsValuesWarnings() async throws {
    let test = try Case(
      "STATE a-state = 1\nCONST b = state.a-state.x\nCONST unused = 2\nAPP --default-id=a.b\n"
        + "LAUNCH /usr/bin/true")
    defer { test.remove() }
    let (_, warnings) = try await test.lint()
    #expect(warnings.contains("dash-between-names@2"))
    #expect(warnings.contains("unused-declaration@3"))
  }
}
