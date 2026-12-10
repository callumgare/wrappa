import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// @see docs/swift-api.md § "Checking and planning" - inspect parses and binds a
/// Wrappfile, needing no inputs: its targets, its inputs (name, kind, default, and the
/// targets that may read each), and its signals, each with its data's schema.
@Suite struct InspectTests {
  @Test func namesTargetsInputsAndSignalsWithoutInputs() async throws {
    let (wrappa, request, folder) = try building(
      """
      INPUT edition --kind=text --default=cd
      INPUT disc --kind=host-relative-path
      APP --default-id=com.example.inspect
      SIGNAL phase
        ON MANUAL TRIGGER
        FIELD name --kind=text
      END
      LAUNCH /usr/bin/true

      STAGE copy
        RUN echo ${input.disc}
        TRIGGER phase --name=copy
      END

      STAGE patch
        RUN echo ${input.edition}
      END
      """)
    defer { FixtureTree.remove(folder) }
    let found = try await wrappa.inspect(request.wrappfile)
    #expect(found.targets == ["copy", "patch"])
    #expect(found.inputs.map(\.name) == ["edition", "disc"])
    #expect(found.inputs.first?.defaultValue == .string("cd"))
    #expect(found.inputs.last?.defaultValue == nil)
    #expect(found.inputs.first?.readBy == ["patch"])
    #expect(found.inputs.last?.readBy == ["copy"])
    #expect(found.signals.map(\.name) == ["phase"])
    let schema = try testJSON(try #require(found.signals.first?.schema))
    #expect(
      JSONSubset.difference(
        expected: .object(["properties": .object(["name": .object(["type": .string("string")])])]),
        actual: schema) == nil, "\(schema)")
  }

  @Test func theDefaultBuildIsATargetWhenTheTopLevelHasSteps() async throws {
    let (wrappa, request, folder) = try building(
      """
      APP --default-id=com.example.inspect
      RUN true
      LAUNCH /usr/bin/true
      """)
    defer { FixtureTree.remove(folder) }
    #expect(try await wrappa.inspect(request.wrappfile).targets == [nil])
  }

  @Test func aWrappfileThatDoesntParseThrowsItsProblems() async throws {
    let (wrappa, request, folder) = try building("STAGE a\n  RUN true\n")
    defer { FixtureTree.remove(folder) }
    await #expect(throws: WrappaError.self) { try await wrappa.inspect(request.wrappfile) }
  }
}
