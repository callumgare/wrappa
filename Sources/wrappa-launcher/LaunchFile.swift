import Foundation

/// A launch the launcher can't run, with what to tell the person.
struct LaunchFailure: Error, CustomStringConvertible {
  var description: String

  init(_ description: String) {
    self.description = description
  }
}

/// The program a one-program launch starts, as `launch.json` records it.
struct ProgramLaunch: Equatable {
  /// The program's file, absolute: in the app or on this Mac.
  var executable: URL
  var arguments: [String]
}

/// Reading `Contents/Resources/wrappa/launch.json`.
///
/// See docs/building/planning.md § "Its schema" - `launch` and `format`.
enum LaunchFile {
  /// The one major this launcher reads.
  static let format = "wrappa-plan/1"

  /// Reads the app's launch, in the app whose `Contents/` folder is `contents`.
  static func read(contents: URL) throws -> ProgramLaunch {
    let file = contents.appending(path: "Resources/wrappa/launch.json")
    let data: Data
    do {
      data = try Data(contentsOf: file)
    } catch {
      throw LaunchFailure("can't read \(file.path(percentEncoded: false)): it isn't there")
    }
    return try parse(data, contents: contents)
  }

  /// Reads a launch from `launch.json`'s bytes.
  static func parse(_ data: Data, contents: URL) throws -> ProgramLaunch {
    guard
      let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
      let root = object as? [String: Any]
    else {
      throw LaunchFailure("launch.json isn't a JSON object")
    }
    try checkFormat(root["format"])
    guard let launch = root["launch"] else {
      throw LaunchFailure("launch.json has no launch")
    }
    if launch is NSNull {
      throw LaunchFailure("this app has no launch: it runs another executable (APP --executable)")
    }
    guard let launch = launch as? [String: Any] else {
      throw LaunchFailure("launch.json's launch isn't an object")
    }
    if launch["steps"] != nil {
      throw LaunchFailure("LAUNCH blocks come with M4: this launcher runs one program")
    }
    guard let program = launch["program"] as? [String: Any] else {
      throw LaunchFailure("launch.json's launch has neither a program nor steps")
    }
    return try parseProgram(program, contents: contents)
  }

  /// Refuses a major this launcher doesn't know, as a launch read wrongly could do anything.
  static func checkFormat(_ format: Any?) throws {
    guard let format = format as? String else {
      throw LaunchFailure("launch.json has no format")
    }
    let major = format.split(separator: ".", maxSplits: 1).first.map(String.init) ?? format
    guard major == Self.format else {
      throw LaunchFailure(
        "launch.json is in format \(format), which this launcher can't read (it reads \(Self.format))"
      )
    }
  }

  static func parseProgram(_ program: [String: Any], contents: URL) throws -> ProgramLaunch {
    guard let path = program["path"] as? String, !path.isEmpty else {
      throw LaunchFailure("launch.json's program has no path")
    }
    let executable =
      path.hasPrefix("/")
      ? URL(fileURLWithPath: path) : contents.appending(path: path)
    let written = program["arguments"] ?? [Any]()
    guard let written = written as? [Any] else {
      throw LaunchFailure("launch.json's program arguments aren't a list")
    }
    let arguments = try written.enumerated().map { index, argument in
      try parseArgument(argument, number: index + 1)
    }
    return ProgramLaunch(executable: executable, arguments: arguments)
  }

  /// An argument is a tagged value: `{"value": <JSON>}`, or an expression worked out
  /// when it's reached.
  static func parseArgument(_ argument: Any, number: Int) throws -> String {
    guard let tagged = argument as? [String: Any] else {
      throw LaunchFailure("argument \(number) isn't a tagged value")
    }
    if tagged["expression"] != nil {
      throw LaunchFailure(
        "argument \(number) is an expression, worked out when it's reached: not supported yet")
    }
    guard let value = tagged["value"] else {
      throw LaunchFailure("argument \(number) isn't a tagged value")
    }
    if let text = value as? String {
      return text
    }
    if let numeric = value as? NSNumber {
      // A boolean comes back as an NSNumber too: CFBoolean tells them apart.
      if CFGetTypeID(numeric) == CFBooleanGetTypeID() {
        return numeric.boolValue ? "true" : "false"
      }
      if let data = try? JSONSerialization.data(
        withJSONObject: numeric, options: [.fragmentsAllowed])
      {
        return String(decoding: data, as: UTF8.self)
      }
    }
    throw LaunchFailure("argument \(number) is neither text, a number nor a boolean")
  }
}
