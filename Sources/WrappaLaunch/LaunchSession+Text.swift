import Darwin
import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaValues

/// What a launch reads of the Mac, how it words a program's ending, and a one-program
/// launch's program and arguments.
extension LaunchSession {
  /// What a launch's value reads, known when the app is opened: the Mac it's opened on
  /// (docs/wrappfile/value-expressions.md § "The Mac").
  static func read(_ name: String) -> JSONValue? {
    switch name {
    case "platform.arch": .string(HostMac.arch)
    case "platform.macos": .string(HostMac.macos)
    default: nil
    }
  }

  /// How a program ended, for the log and the error window.
  static func ending(of program: SpawnedProcess, status: Int32) -> String {
    if let signal = program.endingSignal {
      return "was ended by signal \(signal) (\(name(of: signal)))"
    }
    return "exited with status \(status)"
  }

  /// A signal's name: `SIGTERM`.
  static func name(of signal: Int32) -> String {
    let names: [Int32: String] = [
      SIGHUP: "SIGHUP", SIGINT: "SIGINT", SIGQUIT: "SIGQUIT", SIGABRT: "SIGABRT",
      SIGKILL: "SIGKILL", SIGBUS: "SIGBUS", SIGSEGV: "SIGSEGV", SIGPIPE: "SIGPIPE",
      SIGALRM: "SIGALRM", SIGTERM: "SIGTERM",
    ]
    return names[signal] ?? "signal \(signal)"
  }

  /// The program's file: at its place under `Contents/`, or its absolute path, checked to
  /// be there and runnable (docs/app-runtime.md § "Launching").
  func checkedProgram(_ path: String) throws(LaunchFailure) -> URL {
    let outside = path.hasPrefix("/")
    let executable =
      outside ? URL(fileURLWithPath: path) : settings.app.contents.appending(path: path)
    let file = executable.path(percentEncoded: false)
    var isFolder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: file, isDirectory: &isFolder) else {
      throw LaunchFailure(
        "the program \(path) isn't \(outside ? "on this Mac" : "in the app"), so it can't be run")
    }
    guard !isFolder.boolValue, access(file, X_OK) == 0 else {
      throw LaunchFailure("the program \(path) can't be run: it isn't an executable file")
    }
    return executable
  }

  /// An argument as text: a value written as text, or an expression worked out on this
  /// Mac (docs/wrappfile/instructions.md § "LAUNCH").
  func text(of argument: JSONValue, number: Int) throws(LaunchFailure) -> String {
    let at = PlanLocation(file: "launch.json", line: 0, column: 0)
    do throws(ValueProblem) {
      let value: JSONValue
      if let known = argument["value"] {
        value = known
      } else if let expression = argument["expression"] {
        value = try TaggedValues.evaluate(expression, at: at) { Self.read($0) }
      } else {
        throw ValueProblem(check: "wrong-kind", message: "it isn't a tagged value", at: at)
      }
      return try ValueText.text(of: value, at: at)
    } catch {
      throw LaunchFailure("the program's argument \(number) can't be worked out: \(error.message)")
    }
  }
}
