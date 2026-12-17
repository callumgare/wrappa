import Darwin
import Foundation
import Testing

@_spi(Testing) @testable import WineKit

/// A program's output, streamed to a caller's own launcher
/// (Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - running programs).
@Suite struct WineRunTests {
  /// A run of `/bin/sh -c script`, its output in a file of its own.
  static func run(
    _ script: String, in folder: TemporaryFolder, buffered: Int = WineRun.bufferedLines
  )
    throws -> WineRun
  {
    let output = folder.url.appending(path: "out-\(UUID().uuidString).log")
    FileManager.default.createFile(atPath: output.path, contents: nil)
    let program = try PlainWineProgramRunner().start(
      WineProgramLaunch(
        executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script],
        environment: [:], output: output))
    return WineRun(
      program: program, output: output, started: Date(), cleanExit: nil, prefix: folder.url,
      buffered: buffered)
  }

  static func all(_ stream: AsyncStream<String>) async -> [String] {
    var lines: [String] = []
    for await line in stream { lines.append(line) }
    return lines
  }

  /// @see Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - following starts when the output is first asked for
  @Test func followingStartsWhenTheOutputIsFirstAskedFor() async throws {
    let folder = try TemporaryFolder()
    let run = try Self.run("echo one; echo two; printf three", in: folder)
    #expect(await run.wait() == 0)
    #expect(!run.isFollowing)
    // Asked for after the program has ended, it's all there, from the start.
    #expect(await Self.all(run.output) == ["one", "two", "three"])
    #expect(run.isFollowing)
  }

  /// @see Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - the stream keeps the newest 4096 lines
  @Test func aSlowReaderLosesTheOldestLines() async throws {
    #expect(WineRun.bufferedLines == 4096)
    let folder = try TemporaryFolder()
    let run = try Self.run(
      #"i=1; while [ $i -le 30 ]; do echo "line $i"; i=$((i+1)); done"#,
      in: folder, buffered: 10)
    #expect(await run.wait() == 0)
    let stream = run.output
    // Nothing is read until the whole file has been followed.
    await run.followed()
    #expect(await Self.all(stream) == (21...30).map { "line \($0)" })
  }

  /// @see Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - a line's `\r` is taken off
  @Test func aLinesCarriageReturnIsTakenOff() async throws {
    let folder = try TemporaryFolder()
    let run = try Self.run(#"printf 'one\r\ntwo\r\r\nthree\r'"#, in: folder)
    #expect(await Self.all(run.output) == ["one", "two\r", "three"])
  }

  /// What `bin/wine` wrote before it ended is all read, even when the run is let go while
  /// it's read: its file stays until the reading is done.
  /// @see Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - what's in the file when it ends is read
  @Test func whatsWrittenBeforeTheEndIsReadEvenWithTheRunLetGo() async throws {
    let folder = try TemporaryFolder()
    var run: WineRun? = try Self.run(
      #"i=1; while [ $i -le 2000 ]; do echo "line $i"; i=$((i+1)); done"#, in: folder)
    let file = try #require(run?.outputFile)
    let stream = try #require(run?.output)
    run = nil
    let lines = await Self.all(stream)
    #expect(lines.count == 2000)
    #expect(lines.last == "line 2000")
    var removed = false
    for _ in 0..<100 where !removed {
      removed = !FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
      if !removed { try await Task.sleep(for: .milliseconds(20)) }
    }
    #expect(removed, "the file is removed once the run and its reading are done")
  }

  /// @see Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - its own variables over it
  @Test func theCallersVariablesOverrideWineKits() throws {
    let wine = try FakeWine()
    var installation = wine.installation
    installation.phase = .launch
    installation.features = [.activationPolicy]
    let environment = WineEnvironment.make(
      for: installation, inherited: ["DYLD_LIBRARY_PATH": "/given"],
      variables: [
        "WINEDEBUG": "+all", "WINEMAC_ACTIVATION_POLICY": "regular",
        "DYLD_FALLBACK_LIBRARY_PATH": "/mine", "WINEPREFIX": "/elsewhere", "USER": "me",
      ], accessory: true)
    #expect(environment["WINEDEBUG"] == "+all")
    #expect(environment["WINEMAC_ACTIVATION_POLICY"] == "regular")
    #expect(environment["DYLD_FALLBACK_LIBRARY_PATH"] == "/mine")
    #expect(environment["WINEPREFIX"] != "/elsewhere")
    #expect(environment["USER"] == WinePrefix.user)
  }
}
