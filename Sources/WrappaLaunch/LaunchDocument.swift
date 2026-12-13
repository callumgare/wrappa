import Foundation
import WrappaExtensionKit
import WrappaValues

/// What the app keeps as `Contents/Resources/wrappa/launch.json`, read by the launcher:
/// the plan's `format`, `launch`, `stores` and `app`
/// (docs/building/planning.md § "Its schema"). It's read here, apart from the planner's `Plan` decoding, which the launcher
/// can't link; a test keeps the two readers of one format in step.
package struct LaunchDocument: Sendable, Equatable {
  /// The one major this launcher reads.
  package static let format = "wrappa-plan/1"

  package var format: String
  /// What the app runs; nil for an app built with `APP --executable`, which records none.
  package var launch: Launch?
  package var stores: [Store]
  package var app: App

  /// A launch: one program, or a block's nodes.
  package enum Launch: Sendable, Equatable {
    /// A path in the app, from `Contents/`, or an absolute path, and its arguments, each
    /// tagged (`{"value": …}` or `{"expression": …}`).
    case program(path: String, arguments: [JSONValue])
    /// A block's nodes, as planned; the states the target had at the build's end; and the
    /// signals declared outside it that it names.
    case steps([JSONValue], states: [String: JSONValue], signals: [JSONValue])
  }

  /// A store the build or the launch uses, as the launch needs it to make, check and lock
  /// it.
  package struct Store: Sendable, Equatable {
    package var names: [String]
    package var key: String
    package var retention: String
    package var sharedBy: String
    /// Its lock's key and sharing; nil without one.
    package var lock: (key: String, sharedBy: String)? {
      lockKey.map { ($0, lockSharedBy ?? sharedBy) }
    }
    var lockKey: String?
    var lockSharedBy: String?
    /// Whether the launch reads it; a store only the build uses isn't made or locked at
    /// launch.
    package var launch: Bool
  }

  /// The app the launch is of.
  package struct App: Sendable, Equatable {
    package var id: String?
    package var name: String?
  }

  /// Reads `launch.json` from the app whose `Contents/` folder is `contents`.
  package static func read(contents: URL) throws(LaunchFailure) -> LaunchDocument {
    let file = contents.appending(path: "Resources/wrappa/launch.json")
    let data: Data
    do {
      data = try Data(contentsOf: file)
    } catch {
      throw LaunchFailure(
        "can't read the app's launch: \(file.path(percentEncoded: false)) isn't there")
    }
    return try decode(data)
  }

  /// Reads a launch from `launch.json`'s bytes. Its format is checked before anything
  /// else, as a launch of another major read wrongly could do anything.
  package static func decode(_ data: Data) throws(LaunchFailure) -> LaunchDocument {
    let json: JSONValue
    do {
      json = try JSONDecoder().decode(JSONValue.self, from: data)
    } catch {
      throw LaunchFailure("can't read the app's launch: launch.json isn't JSON")
    }
    guard json.objectValue != nil else {
      throw LaunchFailure("can't read the app's launch: launch.json isn't a JSON object")
    }
    guard let format = json["format"]?.stringValue else {
      throw LaunchFailure("can't read the app's launch: launch.json has no format")
    }
    let major = format.split(separator: ".", maxSplits: 1).first.map(String.init) ?? format
    guard major == Self.format else {
      throw LaunchFailure(
        "can't read the app's launch: it's in format \(format), which this launcher can't "
          + "read (it reads \(Self.format))")
    }
    return LaunchDocument(
      format: format, launch: try launch(json["launch"]),
      stores: try (json["stores"]?.arrayValue ?? []).map(store),
      app: App(id: json["app"]?["id"]?.stringValue, name: json["app"]?["name"]?.stringValue))
  }

  private static func launch(_ value: JSONValue?) throws(LaunchFailure) -> Launch? {
    guard let value, value != .null else { return nil }
    if let program = value["program"] {
      guard let path = program["path"]?.stringValue, !path.isEmpty else {
        throw LaunchFailure("can't read the app's launch: its program has no path")
      }
      let arguments = program["arguments"] ?? .array([])
      guard let list = arguments.arrayValue else {
        throw LaunchFailure("can't read the app's launch: its program's arguments aren't a list")
      }
      return .program(path: path, arguments: list)
    }
    if let steps = value["statements"]?.arrayValue {
      return .steps(
        steps, states: value["states"]?.objectValue ?? [:],
        signals: value["signals"]?.arrayValue ?? [])
    }
    throw LaunchFailure("can't read the app's launch: it's neither a program nor steps")
  }

  private static func store(_ value: JSONValue) throws(LaunchFailure) -> Store {
    guard let key = value["key"]?.stringValue, let retention = value["retention"]?.stringValue,
      let sharedBy = value["shared-by"]?.stringValue
    else {
      throw LaunchFailure("can't read the app's launch: a store has no key, retention or sharing")
    }
    let lock = value["lock"].flatMap { $0 == .null ? nil : $0 }
    return Store(
      names: (value["names"]?.arrayValue ?? []).compactMap(\.stringValue), key: key,
      retention: retention, sharedBy: sharedBy, lockKey: lock?["key"]?.stringValue,
      lockSharedBy: lock?["shared-by"]?.stringValue, launch: value["launch"]?.boolValue ?? false)
  }
}
