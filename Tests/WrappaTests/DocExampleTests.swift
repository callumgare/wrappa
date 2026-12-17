import Foundation
import Testing
import WrappaPlanner
import WrappaRosetta
import WrappaSyntax
import WrappaTestSupport
import WrappaWine

@testable import Wrappa

/// The `.wap` files the docs show are read as the parser reads them, so an example can't
/// drift from the language it shows.
///
/// @see docs/documentation-tooling.md § "Keeping it current"
@Suite struct DocExampleTests {
  /// A block marked `<!-- expect: <check-id> -->` shows a mistake, which may be one the
  /// parser finds, so it's linted for that check instead.
  @Test func everyWapFileExampleParses() throws {
    let blocks = try DocExamples.all()
    #expect(blocks.count > 100)
    for block in blocks where block.expect == nil {
      let tree = Parser.parse(block.text, file: block.place, signatures: Signatures())
      #expect(
        tree.problems.isEmpty,
        "\(block.place) doesn't parse: \(tree.problems.map(\.description).joined(separator: "; "))"
      )
    }
  }

  /// A block marked `<!-- lint-clean -->` is a whole `.wap` file, and `wrappa lint` finds
  /// nothing wrong with it.
  @Test func lintCleanExamplesLintClean() async throws {
    let blocks = try DocExamples.all().filter(\.lintClean)
    #expect(!blocks.isEmpty)
    for block in blocks {
      let report = try await lint(block)
      #expect(
        report.problems.isEmpty,
        "\(block.place) doesn't lint clean: \(report.problems.map(\.message))")
    }
  }

  /// A block marked `<!-- expect: <check-id> -->` is a whole `.wap` file, and `wrappa lint`
  /// reports that check's problem or warning in it, so a page showing a mistake shows the
  /// one it names.
  ///
  /// @see docs/check-ids.md § "Check ids"
  @Test func expectedProblemsAreReported() async throws {
    let blocks = try DocExamples.all().filter { $0.expect != nil }
    #expect(!blocks.isEmpty)
    for block in blocks {
      let report = try await lint(block)
      let checks = (report.problems + report.warnings).map(\.check)
      #expect(
        checks.contains(block.expect!),
        "\(block.place) doesn't report \(block.expect!): \((report.problems + report.warnings).map { "\($0.check): \($0.message)" })"
      )
    }
  }

  /// A block linted as a whole `.wap` file, alone in a folder.
  private func lint(_ block: DocExamples.Block) async throws -> LintReport {
    let folder = try temporaryFolder("doc-example")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "app.wap")
    try block.text.write(to: file, atomically: true, encoding: .utf8)
    var configuration = Configuration(
      coreModules: [Rosetta.self, Wine.self],
      caches: .isolated(at: folder.appending(path: "caches")))
    configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
    let wrappa = try Wrappa(configuration: configuration)
    let report = try await wrappa.lint(BuildRequest(file: file))
    await wrappa.endHandlers()
    return report
  }

  /// A block marked `<!-- example: <path> -->` quotes a file of the repository whole, so a
  /// page showing a gallery app can't drift from the app.
  @Test func quotedExamplesEqualTheirFiles() throws {
    let blocks = try DocExamples.all().filter { $0.example != nil }
    #expect(!blocks.isEmpty)
    for block in blocks {
      let file = Repo.root.appending(path: block.example!)
      let text = try String(contentsOf: file, encoding: .utf8)
      #expect(
        block.text == text.trimmingCharacters(in: .newlines),
        "\(block.place) doesn't match \(block.example!), which it quotes")
    }
  }

  /// Every app in the examples gallery lints clean, and plans with the target and allowed
  /// paths its README's build command gives. Nothing is downloaded.
  @Test func everyGalleryAppLintsAndPlans() async throws {
    let apps = try DocExamples.gallery()
    #expect(apps.count >= 3)
    for app in apps {
      let folder = try temporaryFolder("gallery-\(app.name)")
      defer { try? FileManager.default.removeItem(at: folder) }
      var configuration = Configuration(
        coreModules: [Rosetta.self, Wine.self],
        caches: .isolated(at: folder.appending(path: "caches")))
      configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
      let wrappa = try Wrappa(configuration: configuration)
      var request = BuildRequest(file: app.file)
      request.target = app.target
      request.access = .init(paths: app.allowedPaths)
      let report = try await wrappa.lint(request)
      #expect(
        report.problems.isEmpty && report.warnings.isEmpty,
        "examples/\(app.name) doesn't lint clean: \((report.problems + report.warnings).map(\.message))"
      )
      await #expect(throws: Never.self, "examples/\(app.name) doesn't plan") {
        _ = try await wrappa.plan(request)
      }
      await wrappa.endHandlers()
    }
  }

  /// The gallery page shows every gallery app, quoting its `.wap` file and giving its
  /// README's build command, so the two can't drift apart.
  @Test func theGalleryPageShowsEveryApp() throws {
    let page = Repo.docs.appending(path: "guide/examples.md")
    let text = try String(contentsOf: page, encoding: .utf8)
    let quoted = Set(DocExamples.blocks(in: text, file: "guide/examples.md").compactMap(\.example))
    for app in try DocExamples.gallery() {
      #expect(
        quoted.contains("examples/\(app.name)/app.wap"),
        "docs/guide/examples.md doesn't quote examples/\(app.name)/app.wap")
      #expect(
        text.contains(app.buildCommand),
        "docs/guide/examples.md doesn't give examples/\(app.name)'s build command")
    }
  }

  /// A gallery app that downloads nothing is built, not only planned, so its files and
  /// its build command are known to work.
  @Test func everyOfflineGalleryAppBuilds() async throws {
    let apps = try DocExamples.gallery().filter {
      let text = (try? String(contentsOf: $0.file, encoding: .utf8)) ?? ""
      return !text.contains("://") && !text.contains("USE ")
    }
    #expect(!apps.isEmpty)
    for app in apps {
      let folder = try temporaryFolder("gallery-build-\(app.name)")
      defer { try? FileManager.default.removeItem(at: folder) }
      let wrappa = try Wrappa(
        configuration: Configuration(
          caches: .isolated(at: folder.appending(path: "caches")),
          resourceFolder: try builtProductsFolder()))
      var request = BuildRequest(file: app.file)
      request.target = app.target
      request.access = .init(paths: app.allowedPaths)
      let out = folder.appending(path: "Out/\(app.name).app", directoryHint: .isDirectory)
      request.destination = .init(out)
      await #expect(throws: Never.self, "examples/\(app.name) doesn't build") {
        _ = try await wrappa.build(request) { _ in }
      }
      await wrappa.endHandlers()
      #expect(
        FileManager.default.fileExists(atPath: out.appending(path: "Contents/Info.plist").path))
    }
  }

  /// A README's build command is read with its quoting, and options in either form.
  @Test func aBuildCommandIsSplitIntoWords() {
    #expect(
      DocExamples.shellWords(#"wrappa build app.wap --out "Stay Awake.app" --target=x"#)
        == ["wrappa", "build", "app.wap", "--out", "Stay Awake.app", "--target=x"])
  }

  /// A marker applies to the block right after it, blank lines between allowed.
  @Test func aMarkerAppliesToTheNextBlockOnly() {
    let text = """
      <!-- lint-clean -->

      ```dockerfile
      RUN true
      ```

      ```dockerfile
      RUN false
      ```

      - An item:

        ```dockerfile
        LAUNCH MacOS/tool
        ```
      """
    let blocks = DocExamples.blocks(in: text, file: "x.md")
    #expect(blocks.map(\.lintClean) == [true, false, false])
    #expect(blocks.map(\.example) == [nil, nil, nil])
    #expect(blocks.map(\.expect) == [nil, nil, nil])
    #expect(blocks.map(\.text) == ["RUN true", "RUN false", "LAUNCH MacOS/tool"])
    #expect(blocks.map(\.line) == [4, 8, 14])
  }

  /// `<!-- expect: <check-id> -->` names the check the next block fails, and only that block.
  @Test func anExpectMarkerNamesTheCheckItFails() {
    let text = """
      <!-- expect: unknown-instruction -->

      ```dockerfile
      FROBNICATE
      ```

      ```dockerfile
      RUN true
      ```
      """
    #expect(
      DocExamples.blocks(in: text, file: "x.md").map(\.expect) == ["unknown-instruction", nil])
  }

  /// `<!-- example: <path> -->` names the file the next block quotes, and only that block.
  @Test func anExampleMarkerNamesTheFileItQuotes() {
    let text = """
      <!-- example: examples/a/app.wap -->
      ```dockerfile
      RUN true
      ```

      Some text.

      ```dockerfile
      RUN false
      ```
      """
    #expect(
      DocExamples.blocks(in: text, file: "x.md").map(\.example) == ["examples/a/app.wap", nil])
  }
}
