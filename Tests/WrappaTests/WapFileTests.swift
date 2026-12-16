import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// Files written into a folder of their own, and a Wrappa to check them with.
private func project(_ files: [String: String]) throws -> (Wrappa, URL) {
  let folder = try temporaryFolder("wap-files")
  for (path, text) in files {
    let url = folder.appending(path: path)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: true, encoding: .utf8)
  }
  var configuration = Configuration(caches: .isolated(at: folder.appending(path: "caches")))
  configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
  return (try Wrappa(configuration: configuration), folder)
}

/// A request for a file in the folder, which it may read.
private func request(_ folder: URL, _ file: String? = nil) -> BuildRequest {
  var request = BuildRequest(file: file.map { folder.appending(path: $0) } ?? folder)
  request.access = .init(paths: [folder])
  return request
}

private let app = "APP --default-id=com.example.wap\nRUN /usr/bin/true\nLAUNCH /usr/bin/true\n"

/// @see docs/cli.md § "Check ids" - `not-a-file`
@Suite struct AFolderIsNotAFileTests {
  @Test func lintRefusesAFolderGivenAsTheFile() async throws {
    let (wrappa, folder) = try project(["app.wap": app])
    defer { try? FileManager.default.removeItem(at: folder) }
    let report = try await wrappa.lint(request(folder))
    #expect(report.problems.map(\.check) == ["not-a-file"])
  }

  @Test func planRefusesAFolderGivenAsTheFile() async throws {
    let (wrappa, folder) = try project(["app.wap": app])
    defer { try? FileManager.default.removeItem(at: folder) }
    let error = await #expect(throws: WrappaError.self) {
      _ = try await wrappa.plan(request(folder))
    }
    #expect(error?.problems.map(\.check) == ["not-a-file"])
  }

  /// @see docs/modules/overview.md § "Importing" - a module's path is a file, never a folder
  @Test func aUseOfAFolderFails() async throws {
    let (wrappa, folder) = try project([
      "app.wap": "USE ./mods AS m\n" + app, "mods/m.wap": "CONST x = \"x\"\n",
    ])
    defer { try? FileManager.default.removeItem(at: folder) }
    let report = try await wrappa.lint(request(folder, "app.wap"))
    #expect(report.problems.map(\.check) == ["not-a-file"])
    #expect(report.problems.first?.location?.line == 1)
  }
}

/// @see docs/cli.md § "What it checks" - lint alone warns about a file not named `.wap`
@Suite struct NotAWapFileTests {
  @Test func lintWarnsAboutTheFileGiven() async throws {
    let (wrappa, folder) = try project(["app.txt": app])
    defer { try? FileManager.default.removeItem(at: folder) }
    let report = try await wrappa.lint(request(folder, "app.txt"))
    #expect(report.problems.isEmpty)
    #expect(report.warnings.map(\.check) == ["not-a-wap-file"])
    #expect(report.warnings.first?.message == "app.txt doesn't end in .wap")
  }

  @Test func lintWarnsAtTheUseOfAnImportedFile() async throws {
    let (wrappa, folder) = try project([
      "game.wap": "USE ./helpers.txt AS helpers\n" + app, "helpers.txt": "CONST x = \"x\"\n",
    ])
    defer { try? FileManager.default.removeItem(at: folder) }
    let report = try await wrappa.lint(request(folder, "game.wap"))
    #expect(report.problems.isEmpty)
    #expect(report.warnings.map(\.check) == ["not-a-wap-file"])
    #expect(report.warnings.first?.location?.line == 1)
    #expect(report.warnings.first?.message == "./helpers.txt doesn't end in .wap")
  }

  @Test func planReadsAnyFileWithoutAWarning() async throws {
    let (wrappa, folder) = try project([
      "app.txt": "USE ./helpers.txt AS helpers\n" + app, "helpers.txt": "CONST x = \"x\"\n",
    ])
    defer { try? FileManager.default.removeItem(at: folder) }
    let plan = try await wrappa.plan(request(folder, "app.txt"))
    #expect(!plan.warnings.contains { $0.check == "not-a-wap-file" })
  }

  @Test func aWapFileAndACoreModuleAreNotWarnedAbout() async throws {
    let (wrappa, folder) = try project([
      "game.wap": "USE ./wine.wap\n" + app, "wine.wap": "CONST x = \"x\"\n",
    ])
    defer { try? FileManager.default.removeItem(at: folder) }
    let report = try await wrappa.lint(request(folder, "game.wap"))
    #expect(!report.warnings.contains { $0.check == "not-a-wap-file" })
  }
}

/// @see docs/swift-api.md § "Describing a build" - `text`, the file's text in place of
/// what's on disk
@Suite struct TextInPlaceOfTheFileTests {
  @Test func lintReadsTheTextGivenNotTheFile() async throws {
    let (wrappa, folder) = try project(["app.wap": app])
    defer { try? FileManager.default.removeItem(at: folder) }
    var given = request(folder, "app.wap")
    given.text = "NOT-AN-INSTRUCTION x\n" + app
    let report = try await wrappa.lint(given)
    #expect(report.problems.map(\.check) == ["unknown-instruction"])
    #expect(report.problems.first?.location?.file == "app.wap")
    #expect(report.problems.first?.location?.line == 1)
  }

  @Test func aFileNotYetSavedIsRead() async throws {
    let (wrappa, folder) = try project([:])
    defer { try? FileManager.default.removeItem(at: folder) }
    var given = request(folder, "app.wap")
    given.text = app
    let report = try await wrappa.lint(given)
    #expect(report.problems.isEmpty)
  }

  @Test func aUsePathIsReadFromTheFilesFolder() async throws {
    let (wrappa, folder) = try project([
      "app.wap": app, "helpers.wap": "CONST x = \"x\"\n",
    ])
    defer { try? FileManager.default.removeItem(at: folder) }
    var given = request(folder, "app.wap")
    given.text = "USE ./helpers.wap AS helpers\nCONST y = helpers::const.x\n" + app
    let report = try await wrappa.lint(given)
    #expect(report.problems.isEmpty)
  }

  @Test func itsPathStillNamesItsKind() async throws {
    let (wrappa, folder) = try project([:])
    defer { try? FileManager.default.removeItem(at: folder) }
    var given = request(folder, "app.txt")
    given.text = app
    let report = try await wrappa.lint(given)
    #expect(report.warnings.map(\.check) == ["not-a-wap-file"])
  }

  @Test func itsJSONFormIsText() throws {
    var given = BuildRequest(file: URL(filePath: "/a/app.wap"))
    given.text = "RUN true"
    let data = try JSONEncoder().encode(given)
    let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    #expect(object?["text"] as? String == "RUN true")
    #expect(try JSONDecoder().decode(BuildRequest.self, from: data).text == "RUN true")
  }
}
