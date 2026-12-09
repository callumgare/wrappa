import Foundation
import Testing
import WrappaRuntime
import WrappaTestSupport

@testable import Wrappa

/// What a store case checks on disk once it ran: `stores.json`
/// (Tests/Fixtures/stores/README.md).
extension StoreFixtureRun {
  /// `stores.json`: each path, or each path a glob matches, as it says.
  func checkStores() throws {
    guard case .object(let wanted)? = try expected("stores.json") else { return }
    for (pattern, expected) in wanted.sorted(by: { $0.key < $1.key }) {
      let isGlob = pattern.contains("*")
      let paths = Self.expand(pattern).filter { !isGlob || Self.exists($0) }
      if expected == .object(["$absent": .bool(true)]) {
        for path in paths {
          #expect(!Self.exists(path), "\(path) is there")
        }
        continue
      }
      #expect(!paths.isEmpty, "nothing matches \(pattern)")
      for path in paths {
        if case .object(let file)? = expected["file"] {
          checkFile(path, file)
        } else if case .object(let store)? = expected["store"] {
          try checkStore(path, store)
        } else {
          Issue.record("stores.json: \(pattern) is none of $absent, file and store")
        }
      }
    }
  }

  func checkFile(_ path: String, _ expected: [String: WrappaTestSupport.JSONValue]) {
    var info = stat()
    guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
      Issue.record("\(path) isn't a file")
      return
    }
    let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    if case .string(let contents)? = expected["contents"] {
      #expect(text == contents, "\(path) holds \(text)")
    }
    if let json = expected["json"] {
      let actual = try? WrappaTestSupport.JSONValue(text: text)
      let difference = actual.flatMap { JSONSubset.difference(expected: json, actual: $0) }
      #expect(
        actual != nil && difference == nil,
        "\(path): \(difference.map { "\($0)" } ?? "not JSON"): \(text)")
    }
  }

  func checkStore(_ path: String, _ expected: [String: WrappaTestSupport.JSONValue]) throws {
    let folder = URL(fileURLWithPath: path)
    var isFolder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue
    else {
      Issue.record("no store's folder at \(path)")
      return
    }
    if case .object(let contents)? = expected["contents"] {
      for (relative, wanted) in contents {
        let file = folder.appending(path: "contents").appending(path: relative)
          .path(percentEncoded: false)
        if wanted == .object(["$absent": .bool(true)]) {
          #expect(!Self.exists(file), "\(file) is there")
        } else if case .string(let text)? = wanted["contents"] {
          let found = try? String(contentsOfFile: file, encoding: .utf8)
          #expect(found == text, "\(file) holds \(found ?? "nothing")")
        } else {
          #expect(Self.exists(file), "\(file) isn't there")
        }
      }
    }
    let link = folder.appending(path: "lock").path(percentEncoded: false)
    if let lock = expected["lock"] {
      checkLock(link, lock, folder: folder)
    }
    if let wanted = expected["store-json"] {
      let data = try Data(contentsOf: folder.appending(path: "store.json"))
      let actual = try WrappaTestSupport.JSONValue(data: data)
      let difference = JSONSubset.difference(expected: wanted, actual: actual)
      #expect(difference == nil, "\(path)/store.json: \(difference.map { "\($0)" } ?? "")")
      // Read back as a caller's own launcher would: the recorded declaration gives this
      // folder, and checks.
      let recorded = try StoreDeclaration(jsonText: data)
      if recorded.retention != .session {
        let location = try StoreLocation(
          app: recorded.app ?? "com.example.reading-back", key: recorded.key,
          retention: recorded.retention, sharedBy: recorded.sharedBy, lock: recorded.lock,
          roots: roots, session: nil)
        #expect(
          location.folder.standardizedFileURL.path(percentEncoded: false).trimmingTrailingSlash
            == folder.standardizedFileURL.path(percentEncoded: false).trimmingTrailingSlash)
        #expect(throws: Never.self) { try location.checkDeclaration() }
      }
    }
  }

  func checkLock(_ link: String, _ expected: WrappaTestSupport.JSONValue, folder: URL) {
    let text = try? FileManager.default.destinationOfSymbolicLink(atPath: link)
    guard case .object(let wanted) = expected else {
      #expect(!Self.exists(link), "\(link) is there")
      return
    }
    guard let text else {
      Issue.record("\(link) isn't a link")
      return
    }
    if case .string(let exact)? = wanted["link"] {
      #expect(text == exact, "\(link) is \(text)")
    }
    if case .bool(let relative)? = wanted["relative"] {
      #expect(!text.hasPrefix("/") == relative, "\(link) is \(text)")
    }
    if case .string(let target)? = wanted["resolves-to"] {
      let resolved =
        (text.hasPrefix("/") ? URL(fileURLWithPath: text) : folder.appending(path: text))
        .standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
      let wantedPath = URL(fileURLWithPath: target).standardizedFileURL.resolvingSymlinksInPath()
        .path(percentEncoded: false)
      #expect(resolved == wantedPath, "\(link) resolves to \(resolved)")
    }
  }

  /// The paths a pattern names: `*` matches any run of characters within one component,
  /// dotfiles included. A pattern without one names itself.
  static func expand(_ pattern: String) -> [String] {
    var paths = [""]
    for component in pattern.split(separator: "/").map(String.init) {
      var next: [String] = []
      for base in paths {
        if component.contains("*") {
          let names =
            (try? FileManager.default.contentsOfDirectory(atPath: base.isEmpty ? "/" : base)) ?? []
          for name in names.sorted() where fnmatch(component, name, 0) == 0 {
            next.append(base + "/" + name)
          }
        } else {
          next.append(base + "/" + component)
        }
      }
      paths = next
    }
    return paths
  }

  static func exists(_ path: String) -> Bool {
    var info = stat()
    return lstat(path, &info) == 0
  }

  /// `2s`, `500ms`, `1m`.
  static func duration(_ text: String) -> Duration? {
    if text.hasSuffix("ms"), let value = Double(text.dropLast(2)) {
      return .milliseconds(value)
    }
    if text.hasSuffix("s"), let value = Double(text.dropLast()) { return .seconds(value) }
    if text.hasSuffix("m"), let value = Double(text.dropLast()) { return .seconds(value * 60) }
    return nil
  }
}

extension WrappaTestSupport.JSONValue {
  fileprivate subscript(key: String) -> WrappaTestSupport.JSONValue? {
    if case .object(let object) = self { object[key] } else { nil }
  }
}

extension String {
  fileprivate var trimmingTrailingSlash: String {
    count > 1 && hasSuffix("/") ? String(dropLast()) : self
  }
}
