import Foundation
import Testing

/// One spec-first fixture case: a folder under `Tests/Fixtures/<area>/`, holding a
/// `case.json` and whatever its boundary needs (a `.wap` file, an expected plan, …).
public struct FixtureCase: Sendable, CustomTestStringConvertible {
  /// The case's area, the folder it's in.
  public var area: String
  /// The case's name, its folder's.
  public var name: String
  /// The case's folder.
  public var folder: URL
  /// What `case.json` says.
  public var info: Info

  /// What a case's `case.json` holds.
  public struct Info: Decodable, Sendable, Equatable {
    /// The requirements the case tests, as `docs/<file>.md § "<heading>"`. Empty only
    /// for a case testing something the docs don't state.
    public var cites: [String]
    /// A sentence saying what the case shows.
    public var about: String?
    /// The Mac the case is planned for, given rather than read from the real one.
    public var mac: Mac?
    /// What the case asks of wrappa: the app id, allowed paths, inputs, and so on, in
    /// the form its boundary's test reads.
    public var request: JSONValue?
  }

  /// The facts about a Mac that a plan reads.
  public struct Mac: Decodable, Sendable, Equatable {
    /// `arm64` or `x86_64`.
    public var arch: String?
    /// The macOS version, such as `"15.4"`.
    public var macos: String?
    /// The person's home folder.
    public var home: String?
  }

  public var testDescription: String { "\(area)/\(name)" }

  /// Every case in an area, sorted by name. An area that's missing or holds no case is
  /// an error, as a parameterised test would otherwise pass with no arguments.
  public static func all(in area: String) throws -> [FixtureCase] {
    try all(in: area, under: Repo.fixtures)
  }

  /// Every case in an area of a given fixtures folder.
  public static func all(in area: String, under fixtures: URL) throws -> [FixtureCase] {
    let areaFolder = fixtures.appending(path: area, directoryHint: .isDirectory)
    let manager = FileManager.default
    guard
      let names = try? manager.contentsOfDirectory(
        at: areaFolder, includingPropertiesForKeys: [.isDirectoryKey])
    else {
      throw FixtureError.noSuchArea(area)
    }
    let cases = try names.filter { url in
      (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { folder in
      try FixtureCase(area: area, folder: folder)
    }
    if cases.isEmpty {
      throw FixtureError.emptyArea(area)
    }
    return cases
  }

  /// Reads the case in a folder.
  public init(area: String, folder: URL) throws {
    self.area = area
    self.folder = folder
    self.name = folder.lastPathComponent
    let caseFile = folder.appending(path: "case.json")
    guard let data = try? Data(contentsOf: caseFile) else {
      throw FixtureError.missingCaseFile("\(area)/\(folder.lastPathComponent)")
    }
    do {
      self.info = try JSONDecoder().decode(Info.self, from: data)
    } catch {
      throw FixtureError.badCaseFile("\(area)/\(folder.lastPathComponent)", "\(error)")
    }
  }

  /// A file in the case's folder.
  public func file(_ name: String) -> URL {
    folder.appending(path: name)
  }

  /// The text of a file in the case's folder.
  public func text(_ name: String) throws -> String {
    try String(contentsOf: file(name), encoding: .utf8)
  }

  /// The placeholders an expected file may use: `$CASE_DIR`, the case's folder as its real
  /// path, links followed as wrappa follows a path it's given (a copy under `$TMPDIR` is in
  /// `/private/var/folders`), and `$HOME`, the case's `mac.home`.
  public var placeholders: [String: String] {
    var placeholders = ["$CASE_DIR": realFolder]
    if let home = info.mac?.home {
      placeholders["$HOME"] = home
    }
    return placeholders
  }

  /// The case's folder with every link followed, and no trailing `/`.
  public var realFolder: String {
    let path = folder.path(percentEncoded: false)
    guard let real = realpath(path, nil) else { return path.trimmingSuffix("/") }
    defer { free(real) }
    return String(cString: real)
  }

  /// A JSON file in the case's folder, its placeholders replaced.
  public func expectedJSON(_ name: String) throws -> JSONValue {
    try JSONValue(data: Data(contentsOf: file(name))).replacing(placeholders)
  }
}

/// Why fixtures couldn't be read.
public enum FixtureError: Error, Equatable, CustomStringConvertible {
  case noSuchArea(String)
  case emptyArea(String)
  case missingCaseFile(String)
  case badCaseFile(String, String)

  public var description: String {
    switch self {
    case .noSuchArea(let area): "no fixture area Tests/Fixtures/\(area)"
    case .emptyArea(let area): "fixture area Tests/Fixtures/\(area) holds no case"
    case .missingCaseFile(let name): "fixture case \(name) has no case.json"
    case .badCaseFile(let name, let reason): "fixture case \(name)'s case.json: \(reason)"
    }
  }
}

extension String {
  fileprivate func trimmingSuffix(_ suffix: String) -> String {
    hasSuffix(suffix) && count > suffix.count ? String(dropLast(suffix.count)) : self
  }
}
