import Foundation
import Testing

@testable import Wrappa

/// What a use returns is worked out once per instruction, however many times a body uses
/// another, and a cycle ends it.
/// @see docs/wrappfile/instructions.md § "RETURN" - the instruction it uses, worked out
/// first, as nothing recurses
@Suite struct ReturnedKindWorkTests {
  /// How long a lint or plan below may take: far more than it needs, so load never fails it.
  static let bound: Duration = .seconds(10)

  @Test func aSelfUseInBothBranchesIsRecursiveQuickly() async throws {
    let flow = try FlowCase(
      """
      APP --default-id=a.b
      REGISTER INSTRUCTION loop
        IF platform.arch == "arm64"
          LOOP AS x
        ELSE
          LOOP AS x
        END
        RETURN x
      END
      LOOP AS y
      RUN /usr/bin/true
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let clock = ContinuousClock()
    var linted: [String] = []
    let took = try await clock.measure { linted = try await flow.lint() }
    #expect(linted == ["recursive-instruction@2"], "\(linted)")
    #expect(took < Self.bound, "\(took)")
  }

  @Test func aChainUsingTheNextInBothBranchesIsWorkedOutQuickly() async throws {
    var text = """
      APP --default-id=a.b
      REGISTER INSTRUCTION i0
        STATE m = "a"
        RETURN m
      END

      """
    for level in 1...30 {
      text += """
        REGISTER INSTRUCTION i\(level)
          IF platform.arch == "arm64"
            I\(level - 1) AS x
          ELSE
            I\(level - 1) AS x
          END
          RETURN x
        END

        """
    }
    text += """
      I30 AS mode
      SET mode = "b"
      RUN echo ${state.mode}
      LAUNCH /usr/bin/true
      """
    let flow = try FlowCase(text)
    defer { flow.remove() }
    let clock = ContinuousClock()
    var linted: [String] = []
    var commands: [String] = []
    let took = try await clock.measure {
      linted = try await flow.lint()
      commands = try await flow.commands()
    }
    #expect(linted == [], "\(linted)")
    #expect(commands == ["RUN echo 'b'"], "\(commands)")
    #expect(took < Self.bound, "\(took)")
  }
}
