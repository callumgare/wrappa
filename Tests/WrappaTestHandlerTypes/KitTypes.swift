// The kit types wrappa-test-handler serves as one program, which the handlers/kit-* cases
// drive, over descriptor 3 and in-process (Tests/Fixtures/README.md, under `handlers/`). A
// library of their own, test-only, so the program and the tests' in-process transport link
// the same code, as a caller's in-process handlers do:
// docs/swift-api.md § "In-process handlers"
// What a type declares or does is what the kit cases' expected answers are written from.
//
// What each type is, for the cases:
//
// - INSTALL-FONTS (build only, revision "test-handler-1"): `--fonts` (a list of text,
//   required), `--verbose` (bool), and one argument, `destination` (a path in the app). It
//   refuses `comic-sans`; for each font, adds `https://fonts.example.com/<font>.zip` to the
//   destination, pinned (`sha256:` and 64 times the font's first letter if it's a hex
//   digit, else `0`: `a…` for arial, `0…` for times) and unpacked; declares the signal `installed`
//   (`count`, an integer), the program `ditto` and the URL
//   `https://fonts.example.com/catalogue.json`; does its work, "rewrite font table" (", verbosely"
//   with `--verbose`), which triggers `installed` with the number of fonts; then runs
//   `ditto <destination> <destination>.bak`.
// - GREET (launch only, no revision): `--name` (text, `world` by default); runs
//   `echo hello <name>`, with no work, so it's expanded.
// - CHILD-FD3 (build and launch): when described, starts `/bin/sh` with plain
//   `posix_spawn` (no close-on-exec default), which says whether descriptor 3 is open in
//   it, and refuses with `fd 3 in a child: open` or `… closed`.
// - MARK (build only, revision "test-handler-1"): one argument, `file` (a path in the app);
//   its work, "mark <file>", writes `marked by <the process's name>` to the file, so a
//   test sees which process ran it.
import Darwin
import Foundation
import WrappaExtensionKit

public struct TestHandlerProgram: WrappaHandlerProgram {
  public static let revision: String? = "test-handler-1"
  public static let handlers: [any WrappaHandler.Type] =
    [InstallFonts.self, Greet.self, ChildDescriptor.self, Mark.self] + providerTypes
}

public struct Mark: WrappaInstruction {
  public static let keyword = "MARK"
  public static let usableIn: Set<Use> = [.build]
  public static let revision: String? = "test-handler-1"

  @Argument(name: "file", kind: .text(.appRelativePath)) var file: String

  public init() {}

  public func body(_ step: any StepContext) async throws {
    let file = file
    try await step.work("mark \(file)") {
      // The process's name, so a test can tell the program's work from wrappa's own.
      try "marked by \(ProcessInfo.processInfo.processName)".write(
        to: try step.tree().appending(path: file), atomically: true, encoding: .utf8)
    }
  }
}

public struct InstallFonts: WrappaInstruction {
  public static let keyword = "INSTALL-FONTS"
  public static let usableIn: Set<Use> = [.build]
  public static let revision: String? = "test-handler-1"
  public static let events = [InstructionEvent("INSTALLED", fields: ["count": .integer])]

  @Option(name: "fonts", kind: .list(of: .text)) var fonts: [String]
  @Option(name: "verbose") var verbose = false
  @Argument(name: "destination", kind: .text(.appRelativePath)) var destination: String

  /// A font's made-up pin: its first letter's hex digit, 64 times.
  static func pin(_ font: String) -> String {
    let digit = font.first.flatMap { "abcdef".contains($0) ? $0 : nil } ?? "0"
    return "sha256:" + String(repeating: digit, count: 64)
  }

  public init() {}

  public func body(_ step: any StepContext) async throws {
    if fonts.contains("comic-sans") {
      throw step.refuse("INSTALL-FONTS won't install comic-sans")
    }
    for font in fonts {
      try await step.add(
        "https://fonts.example.com/\(font).zip", to: destination, checksum: Self.pin(font),
        unpack: true)
    }
    _ = try await step.fsAccess(program: "ditto")
    try await step.networkAccess("https://fonts.example.com/catalogue.json", checksum: nil)
    let count = fonts.count
    try await step.work(verbose ? "rewrite font table, verbosely" : "rewrite font table") {
      try await step.trigger("INSTALLED", ["count": .number(Double(count))])
    }
    try await step.run("ditto \(destination) \(destination).bak")
  }
}

public struct Greet: WrappaInstruction {
  public static let keyword = "GREET"
  public static let usableIn: Set<Use> = [.launch]

  @Option(name: "name") var name = "world"

  public init() {}

  public func body(_ step: any StepContext) async throws {
    try await step.run("echo hello \(name)")
  }
}

public struct ChildDescriptor: WrappaInstruction {
  public static let keyword = "CHILD-FD3"

  public init() {}

  public func body(_ step: any StepContext) async throws {
    throw step.refuse("fd 3 in a child: \(try Self.descriptorInChild())")
  }

  /// Starts `/bin/sh` as a handler might, inheriting what isn't close-on-exec, and
  /// reads whether descriptor 3 reached it.
  static func descriptorInChild() throws -> String {
    var pipe: [Int32] = [0, 0]
    guard Darwin.pipe(&pipe) == 0 else { return "no pipe" }
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_adddup2(&actions, pipe[1], 1)
    posix_spawn_file_actions_addclose(&actions, pipe[0])
    let script = "if (: <&3) 2>/dev/null; then echo open; else echo closed; fi"
    // The words' type is given apart from the map, for Swift 6.3, which otherwise reads
    // them as C strings.
    let words: [String] = ["/bin/sh", "-c", script]
    let argv: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) } + [nil]
    defer { argv.forEach { free($0) } }
    var pid: pid_t = 0
    let spawned = posix_spawn(&pid, "/bin/sh", &actions, nil, argv, environ)
    close(pipe[1])
    defer { close(pipe[0]) }
    guard spawned == 0 else { return "not started" }
    var output = [UInt8](repeating: 0, count: 64)
    let count = read(pipe[0], &output, output.count)
    var status: Int32 = 0
    waitpid(pid, &status, 0)
    return String(decoding: output[..<max(count, 0)], as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
