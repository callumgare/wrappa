import Darwin
import Foundation
import WrappaCoreInstructions

/// Looks for the programs a launch's steps use on the Mac the app is opened on, as the Mac
/// that opens an app may not be the one that built it
/// (docs/app-runtime.md § "Before the first step"): a path in the app under its
/// `Contents/`, an absolute path as it is, a bare name on the launcher's own `PATH` as the
/// step's `/bin/sh` looks for it, and a script's interpreter, read from its first line now.
struct LaunchPrograms: Sendable {
  /// The app's `Contents/`, each step's working folder.
  let contents: URL
  /// The launcher's own `PATH`; nil without one.
  let path: String?

  /// The folders `/bin/sh` (bash) looks on when it's run with no `PATH`: its own default,
  /// which it doesn't pass on to what it runs.
  static let shellDefaultPath = "/usr/gnu/bin:/usr/local/bin:/bin:/usr/bin:."
  /// The folders `execvp` looks on with no `PATH` (`_PATH_DEFPATH`), as `env` does for a
  /// script's `#!/usr/bin/env` line.
  static let execDefaultPath = "/usr/bin:/bin"

  init(contents: URL, environment: [String: String]) {
    self.contents = contents
    path = environment["PATH"]
  }

  /// The folders a step's shell looks for a bare first word on, as its `PATH` gives them.
  var searchPath: String { path ?? Self.shellDefaultPath }

  /// The programs a launch is sure to use: those of its steps reached whatever happens,
  /// outside every `IF`, `TRY` and loop, each with the step that uses it.
  static func unconditional(_ steps: [LaunchNode]) -> [(program: WrittenProgram, step: LaunchNode)]
  {
    steps.flatMap { step in step.programs.map { ($0, step) } }
  }

  /// Checks a program is on this Mac and can be run, and its interpreter if it's a script;
  /// throws why not, naming it.
  func check(_ program: WrittenProgram) throws(LaunchFailure) {
    let file = try find(program)
    guard let shebang = Shebang.read(file) else { return }
    if let call = shebang.envCall {
      let (folders, named) = envSearchPath(call)
      guard lookUp(call.name, on: folders) != nil else {
        let place =
          call.name.contains("/")
          ? "isn't on this Mac or can't be run"
          : "is on no folder of \(named) (\(folders))"
        throw LaunchFailure(
          "the program \(program.name) can't be run: its interpreter \(call.name), named by "
            + "its first line (#!\(shebang.line)), \(place)")
      }
      return
    }
    guard Self.isRunnable(resolve(shebang.interpreter).path(percentEncoded: false)) else {
      throw LaunchFailure(
        "the program \(program.name) can't be run: its interpreter \(shebang.interpreter), "
          + "named by its first line, isn't on this Mac or can't be run")
    }
  }

  /// Where `env` looks for what a script's first line names, and what that's called in a
  /// failure.
  private func envSearchPath(_ call: EnvCall) -> (folders: String, named: String) {
    if let alternative = call.alternativePath { return (alternative, "env's -P") }
    switch call.path {
    case .inherited:
      return (path ?? Self.execDefaultPath, "the PATH the app was opened with")
    case .unset: return (Self.execDefaultPath, "env's default PATH")
    case .given(let given): return (given, "the PATH its first line gives")
    }
  }

  /// The program's file, found and checked to be one that can be run.
  private func find(_ program: WrittenProgram) throws(LaunchFailure) -> URL {
    guard let path = program.path else {
      guard let found = lookUp(program.name, on: searchPath) else {
        throw LaunchFailure(
          "the program \(program.name) isn't on this Mac: it's on no folder of the PATH the "
            + "app was opened with (\(searchPath))")
      }
      return found
    }
    let outside = path.hasPrefix("/")
    let file = resolve(path)
    var isFolder: ObjCBool = false
    guard
      FileManager.default.fileExists(
        atPath: file.path(percentEncoded: false), isDirectory: &isFolder)
    else {
      throw LaunchFailure(
        "the program \(program.name) isn't \(outside ? "on this Mac" : "in the app"), so it "
          + "can't be run")
    }
    guard !isFolder.boolValue, Self.isRunnable(file.path(percentEncoded: false)) else {
      throw LaunchFailure(
        "the program \(program.name) can't be run: it isn't an executable file")
    }
    return file
  }

  /// A path as a step's command reads it: an absolute one as it is, another from the
  /// working folder, `Contents/`.
  private func resolve(_ path: String) -> URL {
    path.hasPrefix("/") ? URL(fileURLWithPath: path) : contents.appending(path: path)
  }

  /// A name's file as the shell and `execvp` find it: one with a `/` as it is, from the
  /// working folder; a bare one the first of the folders that's a file that can be run, an
  /// empty folder or a relative one read from the working folder.
  func lookUp(_ name: String, on folders: String) -> URL? {
    if name.contains("/") {
      let file = resolve(name)
      return Self.isRunnable(file.path(percentEncoded: false)) ? file : nil
    }
    for folder in folders.split(separator: ":", omittingEmptySubsequences: false) {
      let base = folder.isEmpty ? contents : resolve(String(folder))
      let file = base.appending(path: name)
      if Self.isRunnable(file.path(percentEncoded: false)) { return file }
    }
    return nil
  }

  /// Whether a path is a file this account can run.
  static func isRunnable(_ path: String) -> Bool {
    var isFolder: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder)
      && !isFolder.boolValue && access(path, X_OK) == 0
  }
}
