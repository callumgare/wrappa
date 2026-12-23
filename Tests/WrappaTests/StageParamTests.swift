import Foundation
import Testing

@testable import Wrappa

/// @see docs/wrapp/instructions/param.md § "PARAM" - the closest PARAM of a name is the one
/// read
@Suite struct StageParamTests {
  @Test func aStageParamHidesAStageOfItsName() async throws {
    let flow = try FlowCase(
      """
      STAGE base
        RUN echo hi > out.txt
      END
      STAGE s
        RUN echo other > out.txt
      END
      REGISTER INSTRUCTION copy-from
        PARAM s --kind=stage
        ADD stage://s/out.txt out.txt
      END
      APP --default-id=a.b
      COPY-FROM base
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    let added = plan.steps.first { $0.keyword == "ADD" }?.arguments.first?.stringValue
    #expect(added?.hasPrefix("stage://base/") == true, "\(added ?? "")")
    #expect(plan.stages.contains { $0.name == "base" })
  }

  /// A REGISTER inside a stage whose body's stage param has the stage's own name names
  /// the stage given, so the stage doesn't add from itself.
  @Test(arguments: [false, true])
  func aStageParamIsNoCycleOfTheStageItsBodyIsIn(hidden: Bool) async throws {
    let flow = try FlowCase(
      """
      STAGE base
        RUN echo hi > out.txt
      END
      STAGE s
        REGISTER INSTRUCTION copy-from
          \(hidden ? "PARAM s --kind=stage" : "PARAM t --kind=stage")
          ADD stage://s/out.txt out.txt
        END
        RUN true
      END
      APP --default-id=a.b
      RUN true
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    let planned = try await flow.plan()
    if hidden {
      #expect(linted == [], "\(linted)")
      #expect(planned.problems == [])
    } else {
      // A body without such a PARAM still names the file's stage.
      #expect(linted == ["stage-cycle@4"], "\(linted)")
      #expect(planned.problems == ["stage-cycle@4"])
    }
  }

  /// A top-level REGISTER's stage param isn't a need of the file's stage of its name, so
  /// that stage sees the whole top level rather than the top level as it stands there.
  @Test func aStageParamAtTheTopLevelIsNoNeedOfTheStage() async throws {
    let flow = try FlowCase(
      """
      STAGE base
        RUN echo hi > out.txt
      END
      STAGE s
        RUN echo ${const.late}
      END
      REGISTER INSTRUCTION copy-from
        PARAM s --kind=stage
        ADD stage://s/out.txt out.txt
      END
      CONST late = "x"
      APP --default-id=a.b
      COPY-FROM base
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let linted = try await flow.lint()
    #expect(linted == [], "\(linted)")
  }
}
