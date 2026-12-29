import Foundation
import Testing
import WrappaTestSupport

@Suite struct CitationsTests {
  @Test func readsACitationInACodeComment() {
    let (found, malformed) = Citations.find(
      inLine: #"/// @see docs/cli/lint.md § "wrappa lint" - exit codes"#, location: "x:1")
    #expect(malformed.isEmpty)
    #expect(found.map(\.doc) == ["docs/cli/lint.md"])
    #expect(found.map(\.heading) == ["wrappa lint"])
  }

  @Test func keepsBackticksInAHeading() {
    let (found, _) = Citations.find(
      inLine:
        #"docs/wrapp/processes-and-mounts.md § "`RUN --detach`: a process that outlives its line""#,
      location: "x:1")
    #expect(found.map(\.heading) == ["`RUN --detach`: a process that outlives its line"])
  }

  @Test func readsSeveralCitationsOnALine() {
    let (found, _) = Citations.find(
      inLine: #"see docs/a.md § "One" and docs/b.md § "Two""#, location: "x:1")
    #expect(found.map(\.doc) == ["docs/a.md", "docs/b.md"])
    #expect(found.map(\.heading) == ["One", "Two"])
  }

  @Test func readsAHeadingAfterAnotherAsTheSameDocs() {
    let (found, malformed) = Citations.find(
      inLine: #"see docs/a.md § "One", § "Two" and § "Three"; then § "Four""#, location: "x:1")
    #expect(malformed.isEmpty)
    #expect(found.map(\.doc) == ["docs/a.md", "docs/a.md", "docs/a.md"])
    #expect(found.map(\.heading) == ["One", "Two", "Three"])
  }

  @Test func readsACitationWrappedOverTwoCommentLines() {
    let (found, malformed) = Citations.find(
      inText: """
        /// as docs/a.md
        /// § "One",
        /// § "Two" says
        /// § "Three"
        """, file: "x")
    #expect(malformed.isEmpty)
    #expect(found.map(\.description) == [#"x:2: docs/a.md § "One""#, #"x:3: docs/a.md § "Two""#])
  }

  @Test func reportsAHeadingOnTheLineAfterItsMark() {
    let (_, malformed) = Citations.find(
      inText: "// docs/a.md §\n// \"One\"", file: "x")
    #expect(malformed.map(\.location) == ["x:1"])
  }

  @Test func reportsADocNamedWithoutItsPath() {
    let (found, malformed) = Citations.find(
      inLine: #"implementation-notes.md § "The package's layers""#, location: "x:1")
    #expect(found.isEmpty)
    #expect(malformed.map(\.location) == ["x:1"])
  }

  @Test func readsACitationOfAgentsMD() {
    let (found, malformed) = Citations.find(
      inLine: #"@see AGENTS.md § "Citing the docs""#, location: "x:1")
    #expect(malformed.isEmpty)
    #expect(found.map(\.doc) == ["AGENTS.md"])
  }

  @Test func readsACitationOfADocCArticle() {
    let (found, malformed) = Citations.find(
      inLine: #"// Sources/WineHostKit/WineHostKit.docc/HostMode.md § "The service""#,
      location: "x:1")
    #expect(malformed.isEmpty)
    #expect(found.map(\.doc) == ["Sources/WineHostKit/WineHostKit.docc/HostMode.md"])
  }

  @Test func reportsAnArticleOutsideItsTargetsCatalog() {
    let (found, malformed) = Citations.find(
      inLine: #"Sources/Wrappa/Other.docc/HostMode.md § "The service""#, location: "x:1")
    #expect(found.isEmpty)
    #expect(malformed.map(\.location) == ["x:1"])
  }

  @Test func ignoresAPlaceholderDoc() {
    let (found, malformed) = Citations.find(
      inLine: #"`docs/<file>.md § "<heading>"` - <claim>"#, location: "x:1")
    #expect(found.isEmpty)
    #expect(malformed.isEmpty)
  }

  @Test func reportsAnUnclosedCitation() {
    let (found, malformed) = Citations.find(
      inLine: #"docs/a.md § "Hiding the developer tools"#, location: "x:7")
    #expect(found.isEmpty)
    #expect(malformed.map(\.location) == ["x:7"])
    #expect(malformed.first?.text.hasPrefix("unclosed citation") == true)
  }

  @Test func readsHeadingsButNotFencedCode() {
    let headings = Citations.headings(
      inMarkdown: """
        # Title
        ## `RUN`'s sandbox
        ```text
        # not a heading
        ```
        ####### too deep
        #nospace
        """)
    #expect(headings == ["Title", "`RUN`'s sandbox"])
  }

  @Test func resolvesACitationAgainstTheDocs() {
    let good = Citations.Citation(doc: "docs/cli.md", heading: "The version", location: "x:1")
    let badHeading = Citations.Citation(
      doc: "docs/cli.md", heading: "wrappa nothing", location: "x:1")
    let badDoc = Citations.Citation(doc: "docs/nothing.md", heading: "x", location: "x:1")
    #expect(Citations.problem(with: good, root: Repo.root) == nil)
    #expect(
      Citations.problem(with: badHeading, root: Repo.root)?.hasSuffix("no such heading") == true)
    #expect(Citations.problem(with: badDoc, root: Repo.root)?.hasSuffix("no such doc") == true)
  }

  /// Many citations at once read each doc once, and still report each that doesn't resolve,
  /// a doc's bad heading after its good one and a missing doc each time it's named.
  @Test func resolvesManyCitationsInOrder() {
    let citations = [
      Citations.Citation(doc: "docs/cli.md", heading: "The version", location: "a:1"),
      Citations.Citation(doc: "docs/nothing.md", heading: "x", location: "b:1"),
      Citations.Citation(doc: "docs/cli.md", heading: "wrappa nothing", location: "c:1"),
      Citations.Citation(doc: "docs/nothing.md", heading: "y", location: "d:1"),
      Citations.Citation(doc: "docs/cli.md", heading: "Check ids", location: "e:1"),
    ]
    let problems = Citations.problems(with: citations, root: Repo.root)
    #expect(problems.count == 3)
    #expect(problems.map { $0.prefix(3) } == ["b:1", "c:1", "d:1"])
  }
}
