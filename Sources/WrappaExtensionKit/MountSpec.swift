import Foundation

/// A mount as a `RUN --mount` or a `MOUNT` writes it: its type and settings, read from a
/// word (`type=bind,source=a.iss,target=a.iss`) or an object
/// (docs/wrapp/instructions/run.md § "RUN" - it's a word, or an object). A `MOUNT`'s
/// options are read into the object (`InstructionUse.mount`).
package struct MountSpec: Sendable, Hashable {
  /// wrappa's own types (docs/wrapp/instructions/run.md § "RUN").
  package enum Kind: String, Sendable, Hashable {
    case store, bind, fetch
  }

  package var kind: Kind
  /// Where it's placed: a path in the app, from `Contents/`, as written.
  package var target: String
  /// A `store`'s or `bind`'s source, as written: a store's name, a `store://` path, a path
  /// of the Mac's, or a `stage://` path.
  package var source: String?
  /// `store`: a clone of what the store holds in place of a link to it.
  package var snapshot = false
  /// `store`: whether the step's key has a fingerprint of what the store holds.
  package var rebuildOnContentsChange = true
  /// `fetch`: its URL, its hash (hex), and its mirrors, in order.
  package var url: String?
  package var sha256: String?
  package var mirrors: [String] = []
  /// `fetch`: `unpack=true` (nil path) or `unpack=<path in archive>`.
  package var unpack: Unpack?

  package enum Unpack: Sendable, Hashable {
    case all
    case path(String)
  }

  /// The store a mount's source names, and the path in it: a `store` mount's `downloads`,
  /// or `store://sign-in/config`'s `sign-in` and `config`, for a `store` or a `bind`
  /// mount (docs/wrapp/paths.md § "`store://`" - written in a store or bind mount's
  /// `source=`). A `bind`'s source without the scheme is a path of the Mac's.
  package var storeSource: (store: String, path: String)? {
    guard let source else { return nil }
    switch kind {
    case .store: return StorePath.split(source) ?? (source, "")
    case .bind: return StorePath.split(source)
    case .fetch: return nil
    }
  }

  /// A mount read from what's written: a word, its settings split at commas, a setting
  /// given twice a list and one given bare `true`; or an object with a field for each.
  /// Throws a message saying what's wrong.
  package static func parse(_ value: JSONValue) throws(MountProblem) -> MountSpec {
    var settings: [String: [JSONValue]] = [:]
    switch value {
    case .string(let word):
      for part in word.split(separator: ",", omittingEmptySubsequences: false) {
        guard !part.isEmpty else {
          throw MountProblem("--mount=\(word): an empty setting between commas")
        }
        if let equals = part.firstIndex(of: "=") {
          let name = String(part[..<equals])
          settings[name, default: []].append(.string(String(part[part.index(after: equals)...])))
        } else {
          settings[String(part), default: []].append(.bool(true))
        }
      }
    case .object(let fields):
      for (name, field) in fields {
        settings[name] = field.arrayValue ?? [field]
      }
    default:
      throw MountProblem("a mount is a word (type=…,target=…) or an object, not \(value.jsonText)")
    }
    return try read(settings)
  }

  private static func read(_ given: [String: [JSONValue]]) throws(MountProblem) -> MountSpec {
    var settings = Settings(values: given)
    guard let type = try settings.one("type") else {
      throw MountProblem("a mount says its type: type=store, type=bind or type=fetch")
    }
    guard let kind = Kind(rawValue: type) else {
      if type.contains("::") {
        throw MountProblem("\(type): a module's mount types come with REGISTER MOUNT-TYPE")
      }
      throw MountProblem("\(type) isn't a mount type: store, bind or fetch")
    }
    guard let target = try settings.one("target"), !target.isEmpty else {
      throw MountProblem(
        "a mount says where it's placed: target=<path in the app>", check: "missing-option")
    }
    var spec = MountSpec(kind: kind, target: target)
    // Read on every kind, so one whose source isn't a store is reported as such
    // (rebuild-without-store) rather than as an unknown setting
    // (docs/wrapp/instructions/run.md § "RUN").
    spec.rebuildOnContentsChange = try settings.flag("rebuild-on-contents-change", default: true)
    switch kind {
    case .store:
      spec.source = try settings.one("source")
      spec.snapshot = try settings.flag("snapshot", default: false)
      guard spec.source != nil else {
        throw MountProblem(
          "a store mount names its store: source=<store>", check: "missing-option")
      }
    case .bind:
      spec.source = try settings.one("source")
      guard spec.source != nil else {
        throw MountProblem(
          "a bind mount names what it clones in: source=<path>", check: "missing-option")
      }
    case .fetch:
      try readFetch(&settings, into: &spec)
    }
    if let unknown = settings.values.keys.sorted().first {
      throw MountProblem("a \(type) mount has no setting \(unknown)", check: "unknown-option")
    }
    return spec
  }

  /// A fetch's settings: its URL, hash, mirrors and what it unpacks.
  private static func readFetch(_ settings: inout Settings, into spec: inout MountSpec)
    throws(MountProblem)
  {
    spec.url = try settings.one("url")
    spec.sha256 = try settings.one("sha256")
    for mirror in settings.values.removeValue(forKey: "mirror") ?? [] {
      guard let text = mirror.stringValue else {
        throw MountProblem("the mount's mirror= is a URL")
      }
      spec.mirrors.append(text)
    }
    if let values = settings.values.removeValue(forKey: "unpack") {
      guard values.count == 1 else { throw MountProblem("the mount's unpack= is given once") }
      switch values[0] {
      case .bool(true), .string("true"): spec.unpack = .all
      case .bool(false), .string("false"): spec.unpack = nil
      case .string(let path) where !path.isEmpty: spec.unpack = .path(path)
      default: throw MountProblem("the mount's unpack= is true or a path in the archive")
      }
    }
    guard spec.url != nil, let hash = spec.sha256 else {
      throw MountProblem(
        "a fetch mount gives its url= and its sha256=", check: "missing-option")
    }
    guard hash.count == 64, hash.allSatisfy(\.isHexDigit) else {
      throw MountProblem("the mount's sha256=\(hash) isn't a SHA-256 in hex")
    }
    spec.sha256 = hash.lowercased()
  }

  /// A mount's settings as read, each taken as it's used, so what's left is unknown.
  private struct Settings {
    var values: [String: [JSONValue]]

    mutating func one(_ name: String) throws(MountProblem) -> String? {
      guard let given = values.removeValue(forKey: name) else { return nil }
      guard given.count == 1, let text = given[0].stringValue else {
        throw MountProblem("the mount's \(name)= is given once, as text")
      }
      return text
    }

    mutating func flag(_ name: String, default value: Bool) throws(MountProblem) -> Bool {
      guard let given = values.removeValue(forKey: name) else { return value }
      guard given.count == 1 else { throw MountProblem("the mount's \(name) is given once") }
      switch given[0] {
      case .bool(let set): return set
      case .string("true"): return true
      case .string("false"): return false
      default: throw MountProblem("the mount's \(name) is true or false")
      }
    }
  }
}

extension InstructionUse {
  /// A `MOUNT`'s mount as an object: its argument its `type`, each option a setting, one
  /// given more than once a list and one given bare `true`
  /// (docs/wrapp/instructions/mount.md § "MOUNT").
  package var mount: JSONValue {
    var fields: [String: [JSONValue]] = ["type": Array(arguments.prefix(1))]
    for option in options {
      let value = option.value ?? .bool(true)
      fields[option.name, default: []] += value.arrayValue ?? [value]
    }
    return .object(fields.mapValues { $0.count == 1 ? $0[0] : .array($0) })
  }
}

/// What's wrong with a mount as written.
package struct MountProblem: Error, Sendable, CustomStringConvertible {
  /// The check that found it (docs/check-ids.md).
  package var check: String
  package var message: String

  package init(_ message: String, check: String = "wrong-kind") {
    self.check = check
    self.message = message
  }

  package var description: String { message }
}

/// `store://<store>/<path>` (docs/wrapp/paths.md § "`store://`").
package enum StorePath {
  /// A `store://` path's store and the path in it, or nil for anything else.
  package static func split(_ text: String) -> (store: String, path: String)? {
    guard text.hasPrefix("store://") else { return nil }
    let rest = text.dropFirst("store://".count)
    guard let slash = rest.firstIndex(of: "/") else { return (String(rest), "") }
    return (String(rest[..<slash]), String(rest[rest.index(after: slash)...]))
  }

  /// A path in a store's folder with its `.` and `..` worked out, a folder's trailing
  /// `/` kept; nil when a `..` leaves the folder, as nothing beside it (its lock,
  /// `store.json`) is the store's (docs/wrapp/paths.md § "`store://`").
  package static func normalize(_ path: String) -> String? {
    var parts: [Substring] = []
    for part in path.split(separator: "/", omittingEmptySubsequences: true) {
      switch part {
      case ".": continue
      case "..":
        guard !parts.isEmpty else { return nil }
        parts.removeLast()
      default: parts.append(part)
      }
    }
    let joined = parts.joined(separator: "/")
    return path.hasSuffix("/") && !joined.isEmpty ? joined + "/" : joined
  }
}
