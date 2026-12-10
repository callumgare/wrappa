import Darwin
import WrappaExecutor
import WrappaExtensionKit
import WrappaValues

/// What a launch reads of the Mac, and how it words a program's ending.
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
}
