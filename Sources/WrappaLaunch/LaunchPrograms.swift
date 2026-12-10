import Darwin
import Foundation
import WrappaCoreInstructions

/// Looks for the programs a launch's steps use on the Mac the app is opened on, as the Mac
/// that opens an app may not be the one that built it
/// (docs/app-runtime.md § "Before the first step"): a path in the app under its
/// `Contents/`, an absolute path as it is, a bare name on the launcher's own `PATH`, and a
/// script's interpreter, read from its first line now.
struct LaunchPrograms: Sendable {
  /// The app's `Contents/`.
  let contents: URL
  /// The launcher's own `PATH`, its folders in order.
  let searchPath: [String]

  init(contents: URL, environment: [String: String]) {
    self.contents = contents
    searchPath = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
  }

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
    if let name = shebang.envName {
      guard lookUp(name) != nil else {
        throw LaunchFailure(
          "the program \(program.name) can't be run: its interpreter \(name), named by its "
            + "first line (#!\(shebang.line)), is on no folder of the PATH the app was opened "
            + "with (\(searchPath.joined(separator: ":")))")
      }
      return
    }
    guard Self.isRunnable(shebang.interpreter) else {
      throw LaunchFailure(
        "the program \(program.name) can't be run: its interpreter \(shebang.interpreter), "
          + "named by its first line, isn't on this Mac or can't be run")
    }
  }

  /// The program's file, found and checked to be one that can be run.
  private func find(_ program: WrittenProgram) throws(LaunchFailure) -> URL {
    guard let path = program.path else {
      guard let found = lookUp(program.name) else {
        throw LaunchFailure(
          "the program \(program.name) isn't on this Mac: it's on no folder of the PATH the app "
            + "was opened with (\(searchPath.joined(separator: ":")))")
      }
      return found
    }
    let outside = path.hasPrefix("/")
    let file = outside ? URL(fileURLWithPath: path) : contents.appending(path: path)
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

  /// A bare name's file: the first on the `PATH` that's a file that can be run, as the
  /// shell finds it.
  func lookUp(_ name: String) -> URL? {
    for folder in searchPath where folder.hasPrefix("/") {
      let file = URL(fileURLWithPath: folder, isDirectory: true).appending(path: name)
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
