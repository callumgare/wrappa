import Darwin
import Foundation
import WrappaTestSupport

@testable import WineKit

/// A temporary folder for one test, removed when it's done with.
final class TemporaryFolder {
  let url: URL

  init(_ name: String = "winekit") throws {
    url = FileManager.default.temporaryDirectory
      .appending(path: "\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }

  deinit { try? FileManager.default.removeItem(at: url) }

  func folder(_ path: String) throws -> URL {
    let folder = url.appending(path: path, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }
}

/// A Wine with no Wine in it: an app's `Contents` whose `SharedSupport/wine/bin/` holds a
/// fake `wineserver` and copies of `wrappa-test-helper` that stand in for Wine's
/// programs, with a prefix beside it (docs/implementation-notes.md § "Testing Wine").
///
/// The fake `wineserver` is a `/bin/sh` script answering `-k`, `-k9` and `-w`, logging
/// each call to `calls.log`. A running server is a real process, as the process list
/// finds one: a daemon of the helper's copy in Wine's folder whose first argument is
/// `wineserver`, its id in `running` beside the script. `-k` and `-k9` kill it (with
/// `SIGKILL`, as a daemon started from a test may ignore `SIGTERM`) and wait until it's
/// gone; `ignore-k` keeps it running at `-k`.
final class FakeWine {
  let root: TemporaryFolder
  let installation: WineInstallation
  private(set) var started: [pid_t] = []

  init() throws {
    root = try TemporaryFolder("fake-wine")
    let contents = try root.folder("Test.app/Contents")
    let prefix = try root.folder("Test.app/Contents/SharedSupport/wine-prefix")
    installation = WineInstallation(
      contents: contents, prefix: prefix, features: [], phase: .build)
    let bin = try root.folder("Test.app/Contents/SharedSupport/wine/bin")
    let script = """
      #!/bin/sh
      here=$(dirname "$0")
      echo "$*" >> "$here/calls.log"
      stop() {
        pid=$(cat "$here/running")
        kill "$1" "$pid" 2>/dev/null
        while kill -0 "$pid" 2>/dev/null; do sleep 0.02; done
        rm -f "$here/running"
      }
      case "$1" in
        -k) [ -f "$here/running" ] || exit 1
            [ -f "$here/ignore-k" ] || stop -KILL; exit 0 ;;
        -k9) [ -f "$here/running" ] || exit 1
             stop -KILL; exit 0 ;;
        -w) while [ -f "$here/running" ]; do sleep 0.05; done; exit 0 ;;
      esac
      exit 2

      """
    try write(script, to: bin.appending(path: "wineserver"), executable: true)
    try FileManager.default.copyItem(
      at: try testHelper(), to: bin.appending(path: "wine-program"))
  }

  deinit {
    if let server = serverPID { kill(server, SIGKILL) }
    for pid in started {
      kill(pid, SIGKILL)
      var status: Int32 = 0
      waitpid(pid, &status, 0)
    }
  }

  var bin: URL { installation.wine.appending(path: "bin", directoryHint: .isDirectory) }

  var environment: [String: String] {
    WineEnvironment.make(for: installation, inherited: ["PATH": "/usr/bin:/bin"])
  }

  /// The running server's process id.
  var serverPID: pid_t? {
    let text = try? String(contentsOf: bin.appending(path: "running"), encoding: .utf8)
    return text.flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
  }

  /// Whether a server is running.
  var serverRunning: Bool { serverPID != nil }

  /// Starts a server: runs the daemon, and waits until it's on its own.
  func startServer() async {
    guard serverPID == nil else { return }
    let ready = bin.appending(path: "running")
    let first = try? startProgram(
      "wineserver", folder: URL(fileURLWithPath: "/"),
      ["--ready=\(ready.path)", "daemonize", "sleep", "600s"])
    if let first { _ = await waitForEnd(first) }
    // Only a backstop: a loaded Mac can take seconds to start it.
    let deadline = ContinuousClock.now + .seconds(60)
    while serverPID == nil && ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(20))
    }
  }

  /// Stops the running server, if there is one.
  func stopServer() async {
    if let pid = serverPID { await Self.stopServer(pid, flag: bin.appending(path: "running")) }
  }

  /// Kills a server and waits until it's gone, then marks it stopped.
  static func stopServer(_ pid: pid_t, flag: URL) async {
    kill(pid, SIGKILL)
    let deadline = ContinuousClock.now + .seconds(60)
    while kill(pid, 0) == 0 && ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(20))
    }
    try? FileManager.default.removeItem(at: flag)
  }

  var ignoresK: Bool {
    get { FileManager.default.fileExists(atPath: bin.appending(path: "ignore-k").path) }
    set { setFlag("ignore-k", newValue) }
  }

  private func setFlag(_ name: String, _ on: Bool) {
    let file = bin.appending(path: name)
    if on {
      FileManager.default.createFile(atPath: file.path, contents: Data())
    } else {
      try? FileManager.default.removeItem(at: file)
    }
  }

  /// The fake server's calls, in order.
  var calls: [String] {
    let text = (try? String(contentsOf: bin.appending(path: "calls.log"), encoding: .utf8)) ?? ""
    return text.split(separator: "\n").map(String.init)
  }

  /// Starts one of "Wine's programs": the helper copy in Wine's folder, given a Windows
  /// name as its first argument, working in `folder` (the prefix's drive, by default).
  @discardableResult
  func startProgram(
    _ windowsName: String, folder: URL? = nil, executable: URL? = nil,
    _ arguments: [String] = [
      "sleep", "60s",
    ]
  ) throws -> pid_t {
    let workingFolder = folder ?? installation.prefix
    let program = executable ?? bin.appending(path: "wine-program")
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_addchdir_np(&actions, workingFolder.path)
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0)
    posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
    let words = [windowsName] + arguments
    var argv: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) } + [nil]
    defer { for word in argv { free(word) } }
    var pid: pid_t = 0
    let status = posix_spawn(&pid, program.path, &actions, nil, &argv, nil)
    guard status == 0 else {
      throw WineError("\(windowsName) couldn't be started: posix_spawn gave \(status)")
    }
    // Darwin's posix_spawn makes the process with its new image at once: there's no
    // moment when it's still a copy of this test.
    started.append(pid)
    return pid
  }

  /// Whether a started program has ended, reaping it if it has.
  func hasEnded(_ pid: pid_t) -> Bool {
    var status: Int32 = 0
    let reaped = waitpid(pid, &status, WNOHANG)
    // Once reaped (here or elsewhere) its id may name another process, so the deinit
    // never signals or waits for it.
    guard reaped == pid || reaped < 0 else { return false }
    started.removeAll { $0 == pid }
    return true
  }

  /// Waits for a program to end; the deadline is only a backstop.
  func waitForEnd(_ pid: pid_t, seconds: Double = 60) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while ContinuousClock.now < deadline {
      if hasEnded(pid) { return true }
      try? await Task.sleep(for: .milliseconds(20))
    }
    return hasEnded(pid)
  }

  func server(
    leftovers: Set<String> = [], heavilyLoaded: Bool = false,
    periods: WineServer.Periods = WineServer.Periods(grace: 1, stop: 1, poll: 0.05)
  ) -> WineServer {
    WineServer(
      installation: installation, runner: PlainWineProgramRunner(), environment: environment,
      leftovers: leftovers, periods: periods, isHeavilyLoaded: { heavilyLoaded })
  }
}

func write(_ text: String, to url: URL, executable: Bool = false) throws {
  try FileManager.default.createDirectory(
    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  try text.write(to: url, atomically: true, encoding: .utf8)
  if executable {
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
  }
}
