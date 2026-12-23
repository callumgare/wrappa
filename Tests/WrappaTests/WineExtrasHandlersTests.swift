import Foundation
import Testing
import WineKit
import WrappaExtensionKit
import WrappaTestSupport

@testable import WrappaWineHandlers

/// The wine module's M6f handlers' own rules, which no fixture reaches: what winetricks'
/// stand-in curl hands over, the checksum it's given, CPU-IDLE's duration and Wine
/// folder, and the registry editor's file for regedit.
@Suite struct WineExtrasHandlersTests {
  /// @see docs/modules/wine/prefix.md § "Winetricks" - exactly: the SHA-256 winetricks gives the same URL on its line in the script
  @Test func aDownloadsChecksumIsReadFromItsLineInTheScript() throws {
    let folder = testTemporaryDirectory.appending(
      path: "wrappa-winetricks-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let script = folder.appending(path: "winetricks")
    let hash = String(repeating: "ab", count: 32)
    try Data(
      """
      load_cnc_ddraw()
      {
          w_download https://example.com/cnc-ddraw.zip \(hash.uppercased())
          w_download https://example.com/other.zip
      }
      """.utf8
    ).write(to: script)
    #expect(WinetricksRequests.sha256(of: "https://example.com/cnc-ddraw.zip", in: script) == hash)
    #expect(WinetricksRequests.sha256(of: "https://example.com/other.zip", in: script) == nil)
    #expect(WinetricksRequests.sha256(of: "https://example.com/absent.zip", in: script) == nil)
  }

  /// A URL that's the start of a longer one on another line isn't given that line's
  /// checksum: the URL is matched as a whole word.
  /// @see docs/modules/wine/prefix.md § "Winetricks" - exactly: the SHA-256 winetricks gives the same URL on its line in the script
  @Test func aDownloadsChecksumIsReadOnlyForTheWholeURL() throws {
    let folder = testTemporaryDirectory.appending(
      path: "wrappa-winetricks-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let script = folder.appending(path: "winetricks")
    let hash = String(repeating: "cd", count: 32)
    try Data("    w_download https://example.com/a.zip.sig \(hash)\n".utf8).write(to: script)
    #expect(WinetricksRequests.sha256(of: "https://example.com/a.zip", in: script) == nil)
    #expect(WinetricksRequests.sha256(of: "https://example.com/a.zip.sig", in: script) == hash)
  }

  /// The stand-in curl takes curl's options as winetricks passes them: its URL the one
  /// argument that isn't an option's value, `-o` made absolute from where it runs, and
  /// the handler's answer its exit status.
  /// @see docs/modules/wine/prefix.md § "Winetricks" - exactly: the stand-in curl takes curl's own options as winetricks passes them
  @Test(arguments: [(0, Int32(0)), (22, Int32(22))])
  func theStandInCurlHandsOverItsURLAndFile(answer: Int, exits: Int32) async throws {
    let folder = testTemporaryDirectory.appending(
      path: "wrappa-curl-\(UUID().uuidString)", directoryHint: .isDirectory)
    let requests = folder.appending(path: "requests", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: requests, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let curl = folder.appending(path: "curl")
    try WinetricksFolder.write(WinetricksFolder.curlStandIn, to: curl)
    let process = Process()
    process.executableURL = curl
    process.arguments = [
      "--connect-timeout", "30", "-L", "-o", "thing.cab", "-C", "-", "--header", "Accept: */*",
      "https://example.com/thing.cab",
    ]
    process.currentDirectoryURL = folder
    process.environment = ["PATH": "/usr/bin:/bin", "WRAPPA_WINETRICKS_REQUESTS": requests.path]
    // Neither output is inherited, so a stand-in left waiting can't hold the test run's own.
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    // It waits for an answer that won't come once the folder is gone.
    defer { if process.isRunning { process.terminate() } }
    var asked: [String] = []
    // A new script's first run can wait while macOS checks it, a while on a busy Mac.
    let deadline = ContinuousClock.now + .seconds(120)
    while asked.isEmpty && ContinuousClock.now < deadline {
      let found = try FileManager.default.contentsOfDirectory(
        at: requests, includingPropertiesForKeys: nil
      ).first { $0.pathExtension == "request" }
      if let found {
        asked = try String(contentsOf: found, encoding: .utf8).split(separator: "\n").map(
          String.init)
        let id = found.deletingPathExtension().lastPathComponent
        try FileManager.default.removeItem(at: found)
        try Data("\(answer)\n".utf8).write(to: requests.appending(path: "\(id).status"))
      } else {
        try await Task.sleep(for: .milliseconds(25))
      }
    }
    let status = await waitForExit(process)
    let here = realPath(folder)
    #expect(asked.count == 3)
    #expect(asked.first == "download")
    #expect(asked.dropFirst().first == "https://example.com/thing.cab")
    let file = asked.last.map { URL(fileURLWithPath: $0) }
    #expect(file?.lastPathComponent == "thing.cab")
    #expect(file.map { realPath($0.deletingLastPathComponent()) } == here)
    #expect(status == exits)
  }

  /// @see docs/modules/wine/running-programs.md § "Signals" - exactly: WINE::CPU-IDLE [<duration>] (10 seconds by default) takes its duration as an argument
  @Test func cpuIdlesDurationIsDockersFormat() throws {
    #expect(try CPUIdle.seconds("10s") == 10)
    #expect(try CPUIdle.seconds("1m30s") == 90)
    #expect(try CPUIdle.seconds("500ms") == 0.5)
    #expect(throws: (any Error).self) { try CPUIdle.seconds("10 seconds") }
    #expect(CPUIdle.defaultDuration == 10)
  }

  /// @see docs/modules/wine/running-programs.md § "Signals" - exactly: Wine's processes are those run from the same Wine as that process's program
  @Test func cpuIdleFindsTheWineItsProcessWasRunFrom() {
    let wine = CPUIdle.wineFolder(of: "/Apps/Game.app/Contents/SharedSupport/wine/bin/wine")
    #expect(wine?.path == "/Apps/Game.app/Contents/SharedSupport/wine")
    #expect(CPUIdle.wineFolder(of: "/usr/bin/true") == nil)
  }

  /// CPU time is counted per process: one that exits in a second never hides what the
  /// others used in it, and one new counts all it used.
  /// @see docs/modules/wine/running-programs.md § "Signals" - exactly: under 2% of one core over each second
  @Test func cpuIdleCountsEachProcessOnItsOwn() {
    // 1 ended, having used 5 s; 2 used 0.5 s more in the second; 3 is new, with 0.25 s.
    let used = WineProcesses.used(from: [1: 5, 2: 1], to: [2: 1.5, 3: 0.25])
    #expect(used == 0.75)
    #expect(WineProcesses.used(from: [1: 5], to: [:]) == 0)
  }

  /// @see docs/modules/wine/registry.md § "Editing the registry" - exactly, at build: the file (Windows Registry Editor Version 5.00, UTF-16 with its byte-order mark, the edits in order)
  @Test func theFileForRegeditHoldsTheEditsInOrder() throws {
    let file = RegistryEditor.regeditFile([
      try RegistryEdit.set(#"HKCU\Software\Fixture\Name=value"#),
      try RegistryEdit.remove(#"HKLM\Software\Gone\"#),
    ])
    let text = file.text
    #expect(text.hasPrefix("Windows Registry Editor Version 5.00"))
    let set = try #require(text.range(of: #"[HKEY_CURRENT_USER\Software\Fixture]"#))
    let removed = try #require(text.range(of: #"[-HKEY_LOCAL_MACHINE\Software\Gone]"#))
    #expect(set.upperBound <= removed.lowerBound)
    #expect(text.contains(#""Name"="value""#))
  }

  /// Wine's regedit reads `REGEDIT4` in the ANSI code page, so the file is Version 5.00,
  /// UTF-16 little-endian with its byte-order mark, and text that isn't ASCII survives.
  /// @see docs/modules/wine/registry.md § "Editing the registry" - exactly, at build: the file (Windows Registry Editor Version 5.00, UTF-16 with its byte-order mark, the edits in order)
  @Test func theFileForRegeditIsUTF16WithItsByteOrderMark() throws {
    let data = RegistryEditor.regeditFile([
      try RegistryEdit.set(#"HKCU\Software\Fixture\Name=Café 東京"#)
    ]).data
    #expect(Array(data.prefix(2)) == [0xFF, 0xFE])
    let text = try #require(String(data: data.dropFirst(2), encoding: .utf16LittleEndian))
    #expect(text.hasPrefix("Windows Registry Editor Version 5.00\r\n"))
    #expect(text.contains(#""Name"="Café 東京""#))
    let read = try RegistryFile(data: data)
    #expect(
      read.key(#"HKEY_CURRENT_USER\Software\Fixture"#)?.value("Name")?.data
        == .string("Café 東京"))
  }

  /// @see docs/modules/wine/registry.md § "Editing the registry" - exactly, at build: through regedit only for the server's own prefix
  @Test func onlyTheModulesPrefixIsEditedThroughRegedit() {
    #expect(RegistryEditor.isThePrefix("SharedSupport/wine-prefix"))
    #expect(RegistryEditor.isThePrefix("./SharedSupport/wine-prefix/"))
    #expect(!RegistryEditor.isThePrefix("SharedSupport/other-prefix"))
  }

  /// @see docs/modules/wine/registry.md § "Editing the registry" - exactly, at build: <hash> the first 16 hex digits of the SHA-256 of its options as written
  @Test func regeditsFileIsNamedByItsOptions() {
    let one = RegistryEditor.hash([.init(option: "registry", value: "HKCU\\A\\b=1")])
    #expect(one.count == 16 && one.allSatisfy(\.isHexDigit))
    #expect(one == RegistryEditor.hash([.init(option: "registry", value: "HKCU\\A\\b=1")]))
    #expect(one != RegistryEditor.hash([.init(option: "registry", value: "HKCU\\A\\b=2")]))
  }
}
