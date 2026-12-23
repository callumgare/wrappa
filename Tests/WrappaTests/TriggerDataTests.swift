import Foundation
import Testing
import WrappaExtensionKit
import WrappaTestSupport

@testable import Wrappa

/// A watcher's data checked against its signal's, as a `TRIGGER`'s is when planned.
/// @see docs/wrapp/states-and-signals.md § "Declaring a signal" - a regex group is
/// text, converted by its FIELD, or an error naming the line when it isn't one
@Suite struct TriggerDataTests {
  struct Case: Sendable, CustomTestStringConvertible {
    var field: String
    var line: String
    var regex = #"n=(?<n>\S*)"#
    var fails: [String]

    var testDescription: String { "\(field) given \(line)" }
  }

  static let cases: [Case] = [
    Case(field: "--kind=number", line: "n=5", fails: []),
    Case(field: "--kind=number", line: "n=abc", fails: [#""abc""#, "app.wap:4"]),
    Case(field: "--kind=number", line: "n=nan", fails: [#""nan""#]),
    Case(field: "--kind=number", line: "n=1e999", fails: [#""1e999""#]),
    Case(field: "--kind=integer", line: "n=1.5", fails: ["integer"]),
    Case(field: "--kind=bool", line: "n=yes", fails: ["true or false"]),
    Case(field: "--kind=text --one-of=a,b", line: "n=c", fails: ["one of"]),
    Case(
      field: "--kind=number", line: "n=x", regex: #"n=(?<n>\d+)?x"#,
      fails: ["expected a field n"]),
  ]

  @Test(arguments: cases)
  func aWatchersDataIsCheckedAgainstItsFields(_ given: Case) async throws {
    let (events, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      SIGNAL found
        PARAM p --kind=process
        ON LOG "${param.p.output}" MATCHES "\(given.regex)"
        FIELD n \(given.field)
      END
      RUN --monitor-process=found echo "\(given.line)"
      LAUNCH /usr/bin/true
      """)
    if given.fails.isEmpty {
      #expect(error == nil)
      #expect(triggers(events, of: "found").count == 1)
      return
    }
    let failure = try #require(error)
    for text in given.fails { #expect(failure.summary.contains(text), "\(failure.summary)") }
    #expect(triggers(events, of: "found").isEmpty)
  }

  /// @see docs/wrapp/instructions/trigger.md § "TRIGGER" - its data is checked against its
  /// FIELDs' kinds
  @Test func anOnsTriggerIsCheckedAgainstItsFields() async throws {
    let (events, error) = try await buildWatching(
      """
      APP --default-id=com.example.events
      SIGNAL found
        PARAM p --kind=process
        ON LOG "${param.p.output}" MATCHES "(?<word>\\S+)"
      END
      SIGNAL progress
        ON MANUAL TRIGGER
        FIELD percent --kind=number
      END
      ON SIGNAL found
        TRIGGER progress --percent=${signal.found.word}
      END
      RUN --monitor-process=found echo abc
      LAUNCH /usr/bin/true
      """)
    let failure = try #require(error)
    #expect(failure.summary.contains("app.wap:10"), "\(failure.summary)")
    #expect(failure.summary.contains("percent"), "\(failure.summary)")
    #expect(triggers(events, of: "progress").isEmpty)
  }

  /// A value that isn't one (a number JSON can't hold) never turns all that holds it, an
  /// event, into `null`.
  @Test func aNumberJSONCantHoldIsWrittenAsNull() {
    #expect(JSONValue.object(["a": .number(.nan), "b": 1]).jsonText == #"{"a":null,"b":1}"#)
  }
}

/// @see docs/building/planning.md § "Its schema" - a trigger's `at`, with `via`, the custom
/// instructions it was expanded from
@Suite struct PlannedTriggerTests {
  @Test func aTriggerInACustomInstructionSaysWhereItWasExpandedFrom() async throws {
    let flow = try FlowCase(
      """
      APP --default-id=com.example.events
      SIGNAL phase
        ON MANUAL TRIGGER
        FIELD name --kind=text
      END
      REGISTER INSTRUCTION announce
        TRIGGER phase --name=announced
        RUN /usr/bin/true
      END
      ANNOUNCE
      LAUNCH /usr/bin/true
      """)
    defer { try? FileManager.default.removeItem(at: flow.folder) }
    let plan = try #require(try await flow.plan().plan)
    let trigger = try #require(plan.signals.first { $0.name == "phase" }?.triggers?.first)
    let run = try #require(plan.steps.first { $0.keyword == "RUN" })
    #expect(!run.via.isEmpty)
    #expect(trigger.via == run.via)
  }
}
