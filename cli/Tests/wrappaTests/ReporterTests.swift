import Testing

@testable import WrappaCLI

/// @see docs/cli/build.md § "Reporters"
@Suite struct ReporterTests {
  @Test func autoIsPrettyOnATerminal() {
    #expect(Reporter.auto.resolved(stderrIsTerminal: true, term: "xterm-256color") == .pretty)
  }

  @Test func autoIsPlainOffATerminal() {
    #expect(Reporter.auto.resolved(stderrIsTerminal: false, term: "xterm") == .plain)
  }

  @Test func autoIsPlainOnADumbTerminal() {
    #expect(Reporter.auto.resolved(stderrIsTerminal: true, term: "dumb") == .plain)
  }

  @Test(arguments: [Reporter.pretty, .plain, .json, .none])
  func aReporterGivenIsKept(reporter: Reporter) {
    #expect(reporter.resolved(stderrIsTerminal: false, term: nil) == reporter)
    #expect(reporter.resolved(stderrIsTerminal: true, term: "xterm") == reporter)
  }

  @Test func noneAsksForNoOutput() {
    #expect(!Reporter.none.showsOutput)
    #expect(Reporter.plain.showsOutput && Reporter.pretty.showsOutput)
  }
}
