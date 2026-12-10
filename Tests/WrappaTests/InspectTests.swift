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

  /// docs/wrappfile/blocks-and-scope.md § "Plain blocks" - what's declared in a plain
  /// block belongs to the stage, or top level, around it; docs/wrappfile/input.md
  /// § "Declaring one" - an input declared in a REGISTER block is given by whoever runs
  /// the build.
  @Test func findsInputsDeclaredInPlainBlocksAndRegisterBlocks() async throws {
    let (wrappa, request, folder) = try building(
      """
      APP --default-id=com.example.inspect
      LAUNCH /usr/bin/true
      REGISTER INSTRUCTION SETUP
        INPUT language --default=en
        RUN echo ${input.language}
      END

      STAGE game
        IF true
          INPUT edition --default=cd
        ELSE
          INPUT region --default=eu
        END
        LAYER-HINT
          INPUT disc --default=one
          RUN echo ${input.disc}
        END
        SETUP
      END
      """)
    defer { FixtureTree.remove(folder) }
    let found = try await wrappa.inspect(request.wrappfile)
    #expect(found.inputs.map(\.name) == ["language", "edition", "region", "disc"])
    #expect(found.inputs.first { $0.name == "disc" }?.readBy == ["game"])
    #expect(found.unplanned.isEmpty, "\(found.unplanned)")
  }

  /// docs/swift-api.md § "Checking and planning" - each target is planned as lint plans
  /// it, with no inputs; one that can't be is recorded with its problems, not dropped.
  @Test func aTargetThatCantBePlannedIsRecorded() async throws {
    let (wrappa, request, folder) = try building(
      """
      APP --default-id=com.example.inspect
      LAUNCH /usr/bin/true

      STAGE fine
        RUN true
      END

      STAGE broken
        ADD not-there.txt Resources/not-there.txt
      END
      """)
    defer { FixtureTree.remove(folder) }
    let found = try await wrappa.inspect(request.wrappfile)
    #expect(found.targets == ["fine", "broken"])
    #expect(found.unplanned.map(\.target) == ["broken"])
    #expect(found.unplanned.first?.problems.isEmpty == false)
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
