import Darwin
import Foundation
import WrappaLauncherRevision

// The launcher every built app carries. It runs the launch the build recorded.
// See docs/app-runtime.md § "Launching". M1 starts one program and waits for it; its
// windows, log, Dock and stores come later.

/// Says why the launch failed and exits unsuccessfully.
func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("wrappa-launcher: error: \(message)\n".utf8))
  exit(1)
}

/// The app's `Contents/` folder: the launcher is `Contents/MacOS/<executable>`.
func contentsFolder() throws -> URL {
  var size: UInt32 = 0
  _ = _NSGetExecutablePath(nil, &size)
  var buffer = [CChar](repeating: 0, count: Int(size) + 1)
  guard _NSGetExecutablePath(&buffer, &size) == 0 else {
    throw LaunchFailure("can't find the launcher's own path")
  }
  // The real path, so a launcher reached through a link finds its own app.
  guard let real = realpath(buffer, nil) else {
    throw LaunchFailure("can't find the launcher's own path")
  }
  defer { free(real) }
  return URL(fileURLWithPath: String(cString: real))
    .deletingLastPathComponent()  // MacOS
    .deletingLastPathComponent()
}

// docs/implementation-notes.md § "The package's layers" - the launcher prints its
// revision for `--revision`.
if CommandLine.arguments.dropFirst().first == "--revision" {
  print(LauncherRevision.value)
  exit(0)
}

do {
  let contents = try contentsFolder()
  let launch = try LaunchFile.read(contents: contents)
  exit(try run(launch, contents: contents))
} catch let failure as LaunchFailure {
  fail(failure.description)
} catch {
  fail("\(error)")
}
