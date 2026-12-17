import Foundation
import Testing
import WineKit
import WrappaTestSupport

/// The `wine/` fixture cases: what `WineKit` does with no Wine, as data
/// (Tests/Fixtures/README.md, under `wine/`).
@Suite struct WineFixtureTests {
  static let cases = Result { try FixtureCase.all(in: "wine") }

  /// What a case's `case.json` gives beyond what every case has.
  struct Request: Decodable {
    var edits: [[String: String]]?
    var layers: [Layer]?
    var home: String?
    var record: Record?
    var image: String?
    var unpackWith: String?
    var at: String?
    var contents: String?
    var prefix: String?
    var has: [String]?
    var gstreamerStore: String?
    var inherited: [String: String]?
    var variables: [String: String]?
    var plugins: [String]?
    var files: [String]?
    var command: String?
    var accessory: Bool?

    enum CodingKeys: String, CodingKey {
      case edits, layers, home, record, image, at, contents, prefix, has, inherited, variables
      case plugins, files, command, accessory
      case unpackWith = "unpack-with"
      case gstreamerStore = "gstreamer-store"
    }
  }

  struct Layer: Decodable {
    var file: String
    var owns: [RegistryOwner]
    var includes32Bit: Bool?

    enum CodingKeys: String, CodingKey {
      case file, owns
      case includes32Bit = "include-32-bit"
    }
  }

  struct Record: Decodable {
    var version: String
    var has: [String]
    var drives: [PrefixRecord.Drive]
  }

  struct Case: Decodable {
    var `do`: String
    var request: Request?
  }

  @Test(.timeLimit(.minutes(5)), arguments: try cases.get())
  func runs(_ fixture: FixtureCase) throws {
    let work = FileManager.default.temporaryDirectory
      .appending(path: "wine-fixture-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: work) }
    let workPath = work.path(percentEncoded: false).trimmingSuffix("/")
    let text = try fixture.text("case.json").replacingOccurrences(of: "$WORK", with: workPath)
    let info = try JSONDecoder().decode(Case.self, from: Data(text.utf8))
    let request = info.request ?? Request()
    for file in request.files ?? [] {
      let url = work.appending(path: file)
      if file.hasSuffix("/") {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      } else {
        try FileManager.default.createDirectory(
          at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path(percentEncoded: false), contents: nil)
      }
    }
    let context = Context(fixture: fixture, work: work, workPath: workPath, request: request)
    switch info.do {
    case "registry-edit": try context.registryEdit()
    case "registry-layers": try context.registryLayers()
    case "pack-registry": try context.packRegistry()
    case "record-write": try context.recordWrite()
    case "record-read": try context.recordRead()
    case "environment": try context.environment()
    case "command": try context.command()
    default: Issue.record("\(fixture.name) has a `do` no test knows: \(info.do)")
    }
  }

  struct Context {
    var fixture: FixtureCase
    var work: URL
    var workPath: String
    var request: Request

    var placeholders: [String: String] { ["$WORK": workPath] }

    func expected(_ name: String) throws -> JSONValue? {
      guard FileManager.default.fileExists(atPath: fixture.file(name).path(percentEncoded: false))
      else { return nil }
      return try JSONValue(data: Data(contentsOf: fixture.file(name))).replacing(placeholders)
    }

    /// The case's `before/` copied into a prefix of the work folder's.
    func prefix() throws -> URL {
      let prefix = work.appending(path: "prefix", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: prefix, withIntermediateDirectories: true)
      let before = fixture.file("before")
      for name
        in (try? FileManager.default.contentsOfDirectory(atPath: before.path(percentEncoded: false)))
        ?? []
      {
        try FileManager.default.copyItem(
          at: before.appending(path: name), to: prefix.appending(path: name))
      }
      return prefix
    }

    /// Every `.reg` file in a case's folder compared with the same file in `actual`.
    func compareFiles(_ folder: String, with actual: URL) throws {
      let expected = fixture.file(folder)
      let names = try FileManager.default.contentsOfDirectory(
        atPath: expected.path(percentEncoded: false))
      #expect(!names.isEmpty, "\(fixture.name)/\(folder) is empty")
      for name in names.sorted() {
        let want = try RegistryFile(contentsOf: expected.appending(path: name))
        let got = try RegistryFile(contentsOf: actual.appending(path: name))
        expectSame(want, got, "\(folder)/\(name)")
      }
    }

    func expectSame(_ want: RegistryFile, _ got: RegistryFile, _ what: String) {
      let wanted = RegistryComparison(want)
      let gotten = RegistryComparison(got)
      #expect(
        wanted == gotten,
        "\(fixture.name): \(what) differs:\n\(wanted.difference(from: gotten))\n--- got:\n\(got.text)"
      )
    }

    func expectError(_ error: any Error) throws {
      guard let expected = try expected("error.json") else {
        Issue.record("\(fixture.name) failed: \(error)")
        return
      }
      guard case .object(let object) = expected,
        case .array(let texts)? = object["message-contains"]
      else { return }
      let message = "\(error)"
      for case .string(let text) in texts {
        #expect(message.contains(text), "\(fixture.name): \"\(message)\" doesn't say \"\(text)\"")
      }
    }

    func expectNoError() throws {
      #expect(
        try expected("error.json") == nil, "\(fixture.name) was to fail, and didn't")
    }

    func registryEdit() throws {
      let prefix = try prefix()
      do {
        var registry = try PrefixRegistry(prefix: prefix)
        for edit in request.edits ?? [] {
          if let set = edit["registry"] {
            try registry.apply(RegistryEdit.set(set))
          } else if let remove = edit["registry-remove"] {
            try registry.apply(RegistryEdit.remove(remove))
          } else if let file = edit["registry-import"] {
            try registry.apply(.importFile(RegistryFile(contentsOf: fixture.file(file))))
          }
        }
        try registry.write(to: prefix)
      } catch {
        try expectError(error)
        return
      }
      try expectNoError()
      try compareFiles("after", with: prefix)
    }

    func layers() -> [RegistryLayer] {
      (request.layers ?? []).map { layer in
        RegistryLayer(
          file: work.appending(path: "layers/\(layer.file)"), owns: layer.owns,
          includes32Bit: layer.includes32Bit ?? true)
      }
    }

    func registryLayers() throws {
      let prefix = try prefix()
      let layerFolder = work.appending(path: "layers", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: layerFolder, withIntermediateDirectories: true)
      for layer in request.layers ?? [] {
        try FileManager.default.copyItem(
          at: fixture.file(layer.file), to: layerFolder.appending(path: layer.file))
      }
      var registry = try PrefixRegistry(prefix: prefix)
      let composition = try RegistryLayers.compose(layers(), into: &registry)
      try registry.write(to: prefix)
      try compareFiles("composed", with: prefix)
      if let record = try expected("record.json") {
        let encoder = JSONEncoder()
        let actual = try JSONValue(data: encoder.encode(composition))
        let difference = JSONSubset.difference(expected: record, actual: actual)
        #expect(difference == nil, "\(fixture.name): record.json: \(difference?.description ?? "")")
      }
      let wrote = fixture.file("wine-wrote")
      guard FileManager.default.fileExists(atPath: wrote.path(percentEncoded: false)) else {
        return
      }
      for name in try FileManager.default.contentsOfDirectory(
        atPath: wrote.path(percentEncoded: false))
      {
        try? FileManager.default.removeItem(at: prefix.appending(path: name))
        try FileManager.default.copyItem(
          at: wrote.appending(path: name), to: prefix.appending(path: name))
      }
      _ = try RegistryLayers.splitIntoFiles(PrefixRegistry(prefix: prefix), from: composition)
      try compareFiles("split", with: layerFolder)
    }

    func packRegistry() throws {
      let prefix = try prefix()
      var registry = try PrefixRegistry(prefix: prefix)
      PerSessionKeys.removeForPacking(from: &registry, home: request.home ?? "/Users/nobody")
      try registry.write(to: prefix)
      try compareFiles("after", with: prefix)
    }

    func recordWrite() throws {
      let given = try #require(request.record)
      let image = work.appending(path: "wine-prefix.dmg")
      try Data((request.image ?? "").utf8).write(to: image)
      let version = WineVersion(id: given.version, has: Set(given.has.compactMap(WineFeature.init)))
      let record = try PrefixRecord(version: version, image: image, drives: given.drives)
      let url = work.appending(path: PrefixRecord.fileName)
      try record.write(to: url)
      let actual = try JSONValue(data: Data(contentsOf: url))
      let expected = try #require(try expected("wine-prefix.json"))
      let difference = JSONSubset.difference(expected: expected, actual: actual)
      #expect(difference == nil, "\(fixture.name): \(difference?.description ?? "")")
      if FileManager.default.fileExists(
        atPath: fixture.file("shadow.txt").path(percentEncoded: false))
      {
        #expect(try fixture.text("shadow.txt") == record.shadowName + "\n")
      }
      #expect(try PrefixRecord.read(from: url) == record)
    }

    func recordRead() throws {
      do {
        let record = try PrefixRecord.read(from: fixture.file(PrefixRecord.fileName))
        if let laidIn = request.unpackWith {
          try WineVersion(id: laidIn).checkUnpacking(packedWith: record.wine.version)
        }
        try expectNoError()
        let actual = try JSONValue(data: record.data)
        let expected = try #require(try expected("read.json"))
        let difference = JSONSubset.difference(expected: expected, actual: actual)
        #expect(difference == nil, "\(fixture.name): \(difference?.description ?? "")")
      } catch {
        try expectError(error)
      }
    }

    func installation() throws -> WineInstallation {
      WineInstallation(
        contents: URL(fileURLWithPath: try #require(request.contents), isDirectory: true),
        prefix: URL(fileURLWithPath: try #require(request.prefix), isDirectory: true),
        features: Set((request.has ?? []).compactMap(WineFeature.init)),
        phase: request.at == "launch" ? .launch : .build)
    }

    func environment() throws {
      let environment = WineEnvironment.make(
        for: try installation(), inherited: request.inherited ?? [:],
        gstreamerStore: request.gstreamerStore.map { URL(fileURLWithPath: $0, isDirectory: true) },
        variables: request.variables ?? [:],
        plugins: (request.plugins ?? []).map { URL(fileURLWithPath: $0) },
        accessory: request.accessory ?? false)
      let actual = try JSONValue(any: environment)
      let expected = try #require(try expected("environment.json"))
      let difference = JSONSubset.difference(expected: expected, actual: actual)
      #expect(difference == nil, "\(fixture.name): \(difference?.description ?? "")")
    }

    func command() throws {
      let installation = try installation()
      let command = try #require(request.command)
      do {
        let claimed = WineCommand.claims(command, in: installation)
        var actual: [String: Any] = ["claimed": claimed]
        if claimed {
          let reading = try WineCommand.read(command, in: installation)
          actual["program"] = reading.program.path(percentEncoded: false)
          actual["arguments"] = reading.arguments
        }
        try expectNoError()
        let expected = try #require(try expected("reading.json"))
        let difference = JSONSubset.difference(
          expected: expected, actual: try JSONValue(any: actual))
        #expect(difference == nil, "\(fixture.name): \(difference?.description ?? "")")
      } catch {
        try expectError(error)
      }
    }
  }
}

/// A `.reg` file as the fixtures compare it: by keys and values, not formatting.
struct RegistryComparison: Equatable {
  var keys: [String: [String: RegistryData]]
  var deleted: Set<String>

  init(_ file: RegistryFile) {
    keys = [:]
    deleted = []
    for entry in file.entries {
      switch entry {
      case .deleteKey(let path):
        deleted.insert(path.lowercased())
      case .key(let key):
        var values = keys[key.path.lowercased()] ?? [:]
        for value in key.values { values[value.name?.lowercased() ?? "@"] = value.data }
        keys[key.path.lowercased()] = values
      }
    }
  }

  func difference(from other: RegistryComparison) -> String {
    var lines: [String] = []
    for key in Set(keys.keys).union(other.keys.keys).sorted() where keys[key] != other.keys[key] {
      lines.append(
        "[\(key)] wanted \(keys[key].map { "\($0)" } ?? "none"), got \(other.keys[key].map { "\($0)" } ?? "none")"
      )
    }
    if deleted != other.deleted {
      lines.append("deleted keys wanted \(deleted.sorted()), got \(other.deleted.sorted())")
    }
    return lines.joined(separator: "\n")
  }
}

extension String {
  func trimmingSuffix(_ suffix: String) -> String {
    count > suffix.count && hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
  }
}
