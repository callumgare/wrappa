import Testing
import WrappaSyntax

@testable import WrappaPlanner

/// docs/wrappfile/syntax.md § "Names' rules" - a letter in a name is an ASCII one.
@Suite struct NameRuleTests {
  private func badNames(_ text: String) -> [Int] {
    let tree = Parser.parse(text, file: "Wrappfile", signatures: Signatures())
    return Binder.bind(tree).problems.filter { $0.check == "bad-name" }
      .compactMap { $0.location?.line }
  }

  @Test func stageAndInstructionNamesAreASCII() {
    #expect(badNames("STAGE game-1.x\nEND\nREGISTER INSTRUCTION do-it\nEND\n") == [])
    #expect(badNames("STAGE café\nEND\n") == [1])
    #expect(badNames("STAGE 1st\nEND\n") == [1])
    #expect(badNames("REGISTER INSTRUCTION dö-it\nEND\n") == [1])
    #expect(badNames("REGISTER INSTRUCTION do_it\nEND\n") == [1])
  }

  @Test func theRulesAreASCII() {
    #expect(NameRule.stage.allows("a_b.c-d"))
    #expect(!NameRule.stage.allows("ä"))
    #expect(!NameRule.instruction.allows("a.b"))
    #expect(!NameRule.instruction.allows("ａ"))
  }
}
