import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// An app folder with a bundle id, as `Contents/Info.plist` gives it.
private func makeApp(at app: URL, id: String) throws {
  let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
  let plist = try PropertyListSerialization.data(
    fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
  try plist.write(to: contents.appending(path: "Info.plist"))
}

/// What installing checks of a destination, and the parts the fixtures can't reach.
/// @see docs/swift-api.md § "Installing"
@Suite struct InstallingTests {
  /// docs/swift-api.md § "Installing" - .sameBundleID replaces an app with the same id;
  /// bundle ids compared ignoring case, as LaunchServices compares them.
  @Test func aBundleIDMatchesIgnoringCase() throws {
    let folder = try temporaryFolder("install")
    defer { FixtureTree.remove(folder) }
    let app = folder.appending(path: "Drift.app", directoryHint: .isDirectory)
    try makeApp(at: app, id: "com.Example.Drift")
    #expect(try Installing.check(app, replacing: .sameBundleID, appID: "com.example.drift"))
    #expect(throws: WrappaError.self) {
      try Installing.check(app, replacing: .sameBundleID, appID: "com.example.other")
    }
  }

  /// docs/swift-api.md § "Installing" - a destination that's a symbolic link is refused,
  /// never followed, whatever `replacing` allows.
  @Test func aDestinationThatsALinkIsRefused() throws {
    let folder = try temporaryFolder("install")
    defer { FixtureTree.remove(folder) }
    let app = folder.appending(path: "Real.app", directoryHint: .isDirectory)
    try makeApp(at: app, id: "com.example.drift")
    let link = folder.appending(path: "Drift.app")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
    for replacing in [BuildRequest.Destination.Replacing.sameBundleID, .anything] {
      do {
        try Installing.check(link, replacing: replacing, appID: "com.example.drift")
        Issue.record("a link was allowed with \(replacing)")
      } catch let error as WrappaError {
        #expect(error.code == .destinationTaken)
        #expect(error.summary.contains("symbolic link"))
      }
    }
  }

  /// docs/swift-api.md § "Installing" - a destination given with a trailing slash names
  /// the link, not what it leads to.
  @Test func aLinkGivenWithATrailingSlashIsStillRefused() throws {
    let folder = try temporaryFolder("install")
    defer { FixtureTree.remove(folder) }
    let app = folder.appending(path: "Real.app", directoryHint: .isDirectory)
    try makeApp(at: app, id: "com.example.drift")
    let link = folder.appending(path: "Drift.app")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
    let slashed = [
      URL(filePath: link.path(percentEncoded: false) + "/"),
      folder.appending(path: "Drift.app", directoryHint: .isDirectory),
    ]
    for destination in slashed {
      #expect(destination.path(percentEncoded: false).hasSuffix("/"))
      #expect {
        try Installing.check(destination, replacing: .anything, appID: "com.example.drift")
      } throws: { ($0 as? WrappaError)?.code == .destinationTaken }
      #expect(!Installing.normalized(destination).path(percentEncoded: false).hasSuffix("/"))
    }
  }

  /// docs/swift-api.md § "Failing" - destination-taken: what's there, its bundle id.
  @Test func aRefusalNamesWhatsThereAndItsID() throws {
    let folder = try temporaryFolder("install")
    defer { FixtureTree.remove(folder) }
    let app = folder.appending(path: "Drift.app", directoryHint: .isDirectory)
    try makeApp(at: app, id: "com.example.other")
    do {
      try Installing.check(app, replacing: .sameBundleID, appID: "com.example.drift")
      Issue.record("another id was allowed")
    } catch let error as WrappaError {
      #expect(error.foundBundleID == "com.example.other")
    }
  }

  /// docs/swift-api.md § "Installing" - an app that's running is refused, naming its
  /// processes: any process whose executable is inside the app's bundle.
  @Test func findsAProcessRunningFromInsideAnApp() async throws {
    let folder = try temporaryFolder("install")
    defer { FixtureTree.remove(folder) }
    let app = folder.appending(path: "Drift.app", directoryHint: .isDirectory)
    let program = app.appending(path: "Contents/MacOS/helper")
    try FileManager.default.createDirectory(
      at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: try testHelper(), to: program)
    let tag = "installing-\(UUID().uuidString)"
    let process = Process()
    process.executableURL = program
    process.arguments = ["--tag=\(tag)", "sleep", "300"]
    try process.run()
    defer {
      if process.isRunning { kill(process.processIdentifier, SIGKILL) }
      killTagged(tag)
    }
    var found: [WrappaError.RunningProcess] = []
    // Only a backstop: a loaded Mac can take seconds to start it.
    let deadline = Date().addingTimeInterval(60)
    while found.isEmpty, Date() < deadline {
      found = Installing.processes(inside: app)
      if found.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
    }
    #expect(found.map(\.pid) == [process.processIdentifier])
    do {
      try Installing.checkNotRunning(app)
      Issue.record("a running app wasn't refused")
    } catch let error as WrappaError {
      #expect(error.code == .appRunning)
      #expect(error.summary.contains("helper"))
      #expect(error.processes.map(\.pid) == [process.processIdentifier])
    }
    // Nothing runs from inside a folder beside it whose name starts the same.
    #expect(Installing.processes(inside: folder.appending(path: "Drift")).isEmpty)
  }

  /// docs/swift-api.md § "Installing" - a process whose first argument that isn't an
  /// option is a path inside the app counts as running from it, as a script inside it is
  /// run by `/bin/sh` (an `APP --executable` script).
  @Test func findsAScriptRunningFromInsideAnApp() async throws {
    let folder = try temporaryFolder("install")
    defer { FixtureTree.remove(folder) }
    let app = folder.appending(path: "Drift.app", directoryHint: .isDirectory)
    let script = app.appending(path: "Contents/MacOS/launch")
    try FileManager.default.createDirectory(
      at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
    // The shell waits on the helper, so it's the shell, running the script, that's found.
    try Data("#!/bin/sh\n\"$1\" --tag=\"$2\" sleep 300 &\nwait\n".utf8).write(to: script)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: script.path(percentEncoded: false))
    let tag = "installing-script-\(UUID().uuidString)"
    let process = Process()
    process.executableURL = script
    process.arguments = [try testHelper().path(percentEncoded: false), tag]
    try process.run()
    defer {
      if process.isRunning { kill(process.processIdentifier, SIGKILL) }
      killTagged(tag)
    }
    var found: [WrappaError.RunningProcess] = []
    // Only a backstop: a loaded Mac can take seconds to start it.
    let deadline = Date().addingTimeInterval(60)
    while found.isEmpty, Date() < deadline {
      found = Installing.processes(inside: app)
      if found.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
    }
    #expect(found.map(\.pid) == [process.processIdentifier])
    #expect(found.first?.executable.hasSuffix("Drift.app/Contents/MacOS/launch") == true)
    #expect {
      try Installing.checkNotRunning(app)
    } throws: { ($0 as? WrappaError)?.code == .appRunning }
  }

  /// docs/swift-api.md § "Installing" - a script running from inside the app is found
  /// however soon it's looked for: also while `/bin/sh` is starting the shell it stands
  /// for, when macOS can't read the process's arguments for a moment (`EIO`), which had
  /// let a check that looked then take the app as not running.
  @Test func aScriptIsFoundWhileItsShellStarts() async throws {
    let folder = try temporaryFolder("install")
    defer { FixtureTree.remove(folder) }
    let script = folder.appending(path: "Drift.app/Contents/MacOS/launch")
    try FileManager.default.createDirectory(
      at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("#!/bin/sh\n\"$1\" --tag=\"$2\" sleep 300 &\nwait\n".utf8).write(to: script)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: script.path(percentEncoded: false))
    let tag = "installing-shell-start-\(UUID().uuidString)"
    defer { killTagged(tag) }
    let expected = "Drift.app/Contents/MacOS/launch"
    // The moment is a few milliseconds after the script starts: each start is looked at
    // as closely as it can be for a while, a few times over.
    for _ in 0..<8 {
      let process = Process()
      process.executableURL = script
      process.arguments = [try testHelper().path(percentEncoded: false), tag]
      try process.run()
      let pid = process.processIdentifier
      // Looked at in a tight loop, on a thread of its own rather than the cooperative
      // pool's: until it's first seen (a loaded Mac may take a while to start it), then
      // for 0.3 s more, when a miss is the bug.
      let (seen, missed) = await withCheckedContinuation { continuation in
        DispatchQueue.global().async {
          let found = { Installing.scriptArgument(of: pid)?.hasSuffix(expected) == true }
          let backstop = Date().addingTimeInterval(60)
          var seen = false
          while !seen && Date() < backstop { seen = found() }
          var missed = 0
          let until = Date().addingTimeInterval(0.3)
          while seen && Date() < until {
            if !found() { missed += 1 }
          }
          continuation.resume(returning: (seen, missed))
        }
      }
      kill(pid, SIGKILL)
      _ = await waitForExit(process, timeout: .seconds(10))
      #expect(seen)
      #expect(missed == 0, "the running script was missed \(missed) times once found")
    }
  }

  /// docs/swift-api.md § "Failing" - no-space: the disk filled, naming the volume.
  @Test func aFullDiskIsNoSpace() {
    let mapped = WrappaError.mapped(
      POSIXError(.ENOSPC), on: testTemporaryDirectory)
    let error = mapped as? WrappaError
    #expect(error?.code == .noSpace)
    #expect(error?.volume?.isEmpty == false)
    // Anything else is given back as it is.
    #expect(WrappaError.mapped(POSIXError(.EACCES), on: URL(filePath: "/")) is POSIXError)
  }
}

/// @see docs/wrapp/instructions/app.md § "APP" - LSMinimumSystemVersion is raised to 15.0
/// when it's lower, compared as a version.
@Suite struct InfoPlistTests {
  @Test(arguments: [
    ("10.13", true), ("14.9.9", true), ("15", false), ("15.0", false), ("15.0.1", false),
    ("26.0", false), ("fifteen", true), ("", true),
  ])
  func comparesVersionsAsVersions(version: String, lower: Bool) {
    #expect(InfoPlist.isLower(version, than: "15.0") == lower)
  }
}

/// @see docs/swift-api.md § "Reading an app"
@Suite struct AppInfoTests {
  /// docs/swift-api.md § "Reading an app" - given something that isn't an app, it throws
  /// invalid-request.
  @Test func somethingThatIsntAnAppIsAnInvalidRequest() throws {
    let folder = try temporaryFolder("info")
    defer { FixtureTree.remove(folder) }
    #expect {
      try AppInfo(at: folder)
    } throws: { ($0 as? WrappaError)?.code == .invalidRequest }
  }
}

/// docs/internals/building.md § "Signing the app" - one already signed ad hoc with exactly the entitlements it
/// would be given is left as it is, read from its own signature.
@Suite struct MachOSignatureTests {
  @Test func readsAnAdHocSignaturesEntitlements() async throws {
    let folder = try temporaryFolder("macho")
    defer { FixtureTree.remove(folder) }
    let tool = folder.appending(path: "tool")
    try FileManager.default.copyItem(at: URL(filePath: "/bin/echo"), to: tool)
    // Apple's own signature isn't ad hoc.
    #expect(MachOSignature.adHocEntitlements(of: tool) == nil)
    let entitlements = folder.appending(path: "e.plist")
    try PropertyListSerialization.data(
      fromPropertyList: ["com.apple.security.cs.allow-jit": true], format: .xml, options: 0
    ).write(to: entitlements)
    let signed = try await runProgram(
      "/usr/bin/codesign",
      [
        "--force", "--sign", "-", "--entitlements", entitlements.path(percentEncoded: false),
        tool.path(percentEncoded: false),
      ])
    #expect(signed.status == 0, "\(signed.errorOutput)")
    #expect(MachOSignature.adHocEntitlements(of: tool) == ["com.apple.security.cs.allow-jit"])
    let plain = try await runProgram(
      "/usr/bin/codesign", ["--force", "--sign", "-", tool.path(percentEncoded: false)])
    #expect(plain.status == 0, "\(plain.errorOutput)")
    #expect(MachOSignature.adHocEntitlements(of: tool) == [])
    // Not Mach-O at all.
    #expect(MachOSignature.adHocEntitlements(of: entitlements) == nil)
  }
}

/// docs/swift-api.md § "Staging"
@Suite struct StagingTests {
  /// docs/swift-api.md § "Staging" - a StagedApp dropped without being installed or
  /// discarded is removed, its index entry with it.
  @Test func aStagedAppDroppedIsRemoved() async throws {
    let (wrappa, request, folder) = try building(
      """
      APP --default-id=com.example.dropped
      RUN true
      LAUNCH /usr/bin/true
      """)
    defer { FixtureTree.remove(folder) }
    var unplaced = request
    unplaced.destination = nil
    var staged: StagedApp? = try await wrappa.build(unplaced)
    let app = try #require(staged?.url)
    #expect(FileManager.default.fileExists(atPath: app.path(percentEncoded: false)))
    staged = nil
    // docs/swift-api.md § "Staging" - removed in the background, once it's freed.
    await BackgroundRemoval.waitForAll()
    let caches = folder.appending(path: "caches")
    for name in ["staging", "staging-index", "builds"] {
      let held =
        (try? FileManager.default.contentsOfDirectory(
          atPath: caches.appending(path: name).path(percentEncoded: false))) ?? []
      #expect(held.isEmpty, "\(name) holds \(held)")
    }
  }

  /// docs/swift-api.md § "Building" - a cancelled build removes its staging.
  @Test func aCancelledBuildLeavesNoStaging() async throws {
    let (wrappa, request, folder) = try building(
      """
      APP --default-id=com.example.cancelled
      RUN sleep 30
      LAUNCH /usr/bin/true
      """)
    defer { FixtureTree.remove(folder) }
    let build = wrappa.startBuild(request)
    for try await event in build.events
    where event.kind == .statementReached && event.fields["ends"] == true {
      build.cancel()
    }
    await #expect(throws: CancellationError.self) { try await build.result }
    let caches = folder.appending(path: "caches")
    for name in ["staging", "staging-index", "builds"] {
      let held =
        (try? FileManager.default.contentsOfDirectory(
          atPath: caches.appending(path: name).path(percentEncoded: false))) ?? []
      #expect(held.isEmpty, "\(name) holds \(held)")
    }
    let out =
      (try? FileManager.default.contentsOfDirectory(
        atPath: folder.appending(path: "Out").path(percentEncoded: false))) ?? []
    #expect(out.isEmpty, "Out holds \(out)")
  }
}
