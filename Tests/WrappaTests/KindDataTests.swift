import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// A kind with a field that has a default, as a record a signal's data holds.
private let session = """
  REGISTER KIND session
    FIELD prefix
    FIELD drives --kind=list --of=text --default=["C:"]
  END

  """

/// A build's events, and the error it failed with, if it did.
private func built(_ text: String) async throws -> (events: [BuildEvent], error: WrappaError?) {
  let (wrappa, request, folder) = try building(text)
  defer { try? FileManager.default.removeItem(at: folder) }
  let build = wrappa.startBuild(request)
  var events: [BuildEvent] = []
  for try await event in build.events { events.append(event) }
  do {
    _ = try await build.result
    return (events, nil)
  } catch let error as WrappaError {
    return (events, error)
  }
}

private func data(_ events: [BuildEvent], of signal: String) -> [JSONValue] {
  events.filter { $0.kind == .signalTriggered && $0.signal == signal }.compactMap(\.data)
}

/// A signal's data with a field of a kind a `REGISTER KIND` declares: its schema a document
/// of its own, the kind's fields' defaults filled in wherever it's checked.
/// @see docs/wrapp/types.md § "The JSON form" - each schema is a document of its own, $defs at its root
@Suite struct KindFieldDataTests {
  /// @see docs/wrapp/types.md § "Kinds" - a field left out is its default (clarified 2026-12-11)
  @Test func aTriggerWhenPlannedHasItsRecordsDefaults() async throws {
    let flow = try FlowCase(
      session + """
        APP --default-id=a.b
        SIGNAL got
          ON MANUAL TRIGGER
          FIELD s --kind=session
        END
        TRIGGER got --s={prefix: "p"}
        RUN /usr/bin/true
        LAUNCH /usr/bin/true
        """)
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    let signal = try #require(plan.signals.first { $0.name == "got" })
    let schema = Schema(json: signal.schema)
    #expect(schema.unsupportedKeyword == nil, "\(signal.schema.jsonText)")
    #expect(schema.defs["session"] != nil)
    #expect(signal.triggers?.first?.data == ["s": ["prefix": "p", "drives": ["C:"]]])
  }

  /// @see docs/wrapp/instructions/trigger.md § "TRIGGER" - its data is checked against its FIELDs' kinds
  @Test func anOnsTriggerAsTheBuildRunsFitsAndHasItsRecordsDefaults() async throws {
    let (events, error) = try await built(
      session + """
        APP --default-id=com.example.kinds
        SIGNAL found
          PARAM p --kind=process
          ON LOG "${param.p.output}" MATCHES "(?<word>\\S+)"
        END
        SIGNAL got
          ON MANUAL TRIGGER
          FIELD s --kind=session
        END
        ON SIGNAL found
          TRIGGER got --s={prefix: signal.found.word}
        END
        RUN --monitor-process=found echo abc
        LAUNCH /usr/bin/true
        """)
    #expect(error == nil, "\(error?.summary ?? "")")
    #expect(data(events, of: "got") == [["s": ["prefix": "abc", "drives": ["C:"]]]])
  }

  /// @see docs/wrapp/states-and-signals.md § "Declaring a signal" - a watcher's data is checked against its signal's fields
  @Test func aWatchersDataFitsWithARecordField() async throws {
    let (events, error) = try await built(
      session + """
        APP --default-id=com.example.kinds
        SIGNAL found
          PARAM p --kind=process
          ON LOG "${param.p.output}" MATCHES "(?<word>\\S+)"
          FIELD s --kind=session --default={prefix: "p"}
        END
        RUN --monitor-process=found echo abc
        LAUNCH /usr/bin/true
        """)
    #expect(error == nil, "\(error?.summary ?? "")")
    #expect(
      data(events, of: "found") == [["word": "abc", "s": ["prefix": "p", "drives": ["C:"]]]])
  }
}

/// A path in a record's field is resolved where the record is given.
/// @see docs/wrapp/types.md § "Text with a meaning" - checked, and resolved, where it's given
@Suite struct KindFieldPathTests {
  @Test func aRecordsPathIsInTheFolderOfTheFileGivingIt() async throws {
    let flow = try FlowCase(
      """
      USE ./mods/m.wap
      APP --default-id=a.b
      CONST d --kind=m::media = {disc: "assets/a.txt"}
      M::SHOW ${const.d}
      LAUNCH /usr/bin/true
      """,
      files: [
        "assets/a.txt": "a\n",
        "mods/m.wap": """
        REGISTER KIND media
          FIELD disc --kind=host-relative-path
        END
        REGISTER INSTRUCTION show
          PARAM m --kind=media
          ADD ${param.m.disc} a.txt
        END

        """,
      ])
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    let source = plan.steps.first { $0.keyword == "ADD" }?.arguments.first?.stringValue
    // docs/wrapp/paths.md § "Paths given to wrappa" - links followed: the test's folder is
    // under `/var/folders`, a link to `/private/var/folders`.
    let expected = Access.realPathText(flow.folder.appending(path: "assets/a.txt"))
    #expect(source == expected, "\(source ?? "")")
  }
}

/// @see docs/wrapp/types.md § "The JSON form" - each keyword taken means what JSON Schema 2020-12 says it means
@Suite struct KindConstraintTests {
  /// A `--one-of` beside a kind a `REGISTER KIND` declares applies too (clarified 2026-12-11).
  @Test func aOneOfOnARecordsKindIsChecked() async throws {
    let flow = try FlowCase(
      session + """
        CONST c --kind=session --one-of=[{prefix: "a"}] = {prefix: "zzz"}
        APP --default-id=a.b
        RUN echo ${const.c.prefix}
        LAUNCH /usr/bin/true
        """)
    defer { flow.remove() }
    let problems = try await flow.plan().problems
    #expect(problems == ["wrong-kind@5"])
  }

  /// @see docs/wrapp/types.md § "A state's or constant's kind" - a declared kind admits null only when the declaration's value or default is null
  @Test func aRecordsKindAdmitsNullWhenItsValueIs() async throws {
    let flow = try FlowCase(
      session + """
        STATE current --kind=session = null
        APP --default-id=a.b
        SET current = {prefix: "p"}
        RUN echo ${state.current.drives[0]}
        RUN /usr/bin/true
        LAUNCH
          SET current = null
        END
        """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted == [], "\(linted)")
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    let commands = try await flow.commands()
    #expect(commands.first == "RUN echo 'C:'", "\(commands)")
    let set = try #require(plan.launch?.steps?.first?.schema)
    #expect(Schema(json: set).unsupportedKeyword == nil)
    #expect(Schema(json: set).problem(with: .null) == nil)
    let refused = try FlowCase(
      session + """
        STATE current --kind=session = {prefix: "p"}
        APP --default-id=a.b
        SET current = null
        RUN /usr/bin/true
        LAUNCH /usr/bin/true
        """)
    defer { refused.remove() }
    let problems = try await refused.plan().problems
    #expect(problems == ["wrong-kind@7"])
  }
}
