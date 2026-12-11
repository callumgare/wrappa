#if M5G_PENDING
  import Foundation
  import Testing

  /// A handler written outside the package compiles against the kit's public interface
  /// alone: a file type-checked by `swiftc` against the built `WrappaExtensionKit` module,
  /// with no package name, so nothing the kit marks `package` or internal is seen, as a
  /// third party's package depending on wrappa's by URL sees it.
  /// @see docs/swift-api.md § "Where it lives" - WrappaExtensionKit is what an executable handler written in Swift links, and only it
  /// @see docs/extensions/executable-handlers.md § "WrappaExtensionKit"
  @Suite struct KitPublicAPITests {
    /// One handler of each extension point, and a program serving them all.
    static let source = #"""
      import Foundation
      import WrappaExtensionKit

      struct InstallFonts: WrappaInstruction {
        static let keyword = "INSTALL-FONTS"
        static let usableIn: Set<Use> = [.build]
        static let revision: String? = "1"
        @Option(name: "fonts", kind: .list(of: .text)) var fonts: [String]
        @Argument(name: "destination", kind: .text(.wrappRelativePath)) var destination: String
        init() {}
        func body(_ step: any StepContext) async throws {
          try await step.fsAccess(program: "ditto")
          try await step.work("install \(fonts.count) fonts") {}
        }
      }

      struct Audit: WrappaTool {
        static let name = "audit"
        static let returns: Schema? = .list(of: .text)
        @Option(name: "verbose") var verbose = false
        @Argument(name: "app", kind: .text(.hostRelativePath)) var app: String
        init() {}
        func run(_ tool: ToolContext) async throws -> JSONValue {
          .array([.string(app), .string(tool.temp.path), tool.params["account"] ?? .null])
        }
      }

      struct PortOpen: WrappaWatchable {
        static let keyword = "PORT-OPEN"
        static let fields: [String: Schema] = ["port": .integer]
        @Argument(name: "port", kind: .integer) var port: Int
        init() {}
        func watch(_ watching: Watching) async throws {
          try await watching.trigger(["port": .number(Double(port))])
        }
      }

      struct Drive: WrappaMountType {
        static let name = "drive"
        static let usableIn: Set<Use> = [.build]
        static let replacesTarget = false
        @Option(name: "letter") var letter: String
        init() {}
        var writes: [String] { ["SharedSupport/prefix/dosdevices/\(letter):"] }
        func place(_ step: any StepContext) async throws { try await step.work("drive") {} }
        func remove(_ step: any StepContext) async throws { try await step.work("no drive") {} }
      }

      struct Registry: WrappaEditor {
        init() {}
        func body(_ step: any StepContext, editing edit: EditorUse) async throws {
          _ = (edit.target, edit.options.map(\.name), edit.create)
          try await step.work("edit") {}
        }
      }

      struct Cabinets: WrappaUnpacker {
        init() {}
        static func matches(_ file: URL, name: String) async throws -> Bool { name.hasSuffix(".cab") }
        func body(_ step: any StepContext, unpacking: Unpacking) async throws {
          _ = (unpacking.source, unpacking.destination)
          try await step.work("unpack") {}
        }
      }

      struct Gog: WrappaPathScheme {
        static let name = "gog"
        init() {}
        func resolve(_ path: String, use: PathUse, context: RequestContext) async throws
          -> PathResolution
        {
          _ = (context.usedIn, context.states, context.folder, context.json)
          return use == .source ? .download : .notMine
        }
        func download(_ path: String, into temp: URL, _ step: any StepContext) async throws -> URL {
          try await step.networkAccess("https://gog.example.com/", checksum: nil)
          return temp.appending(path: "file")
        }
      }

      struct Wine: WrappaCommandRunner {
        init() {}
        func resolve(_ command: JSONValue, context: RequestContext) async throws
          -> CommandResolution
        {
          command.stringValue?.hasPrefix("wine ") == true ? .handle : .notMine
        }
        func body(_ step: any StepContext, running run: CommandUse) async throws {
          _ = (run.command, run.options, run.process)
          if run.process != nil {
            try await step.process(ready: false, stop: ["prefix": "p"])
          }
          try await step.work("run") {
            try await step.started("/bin/sh", pid: 1)
            try await step.ready()
            _ = try await step.belongsTo(1, process: nil)
            try await step.setAside("Resources/x")
          }
        }
        func stop(_ input: JSONValue, pid: Int32) async throws {}
      }

      @main struct Handlers: WrappaHandlerProgram {
        static let revision: String? = "1"
        static let handlers: [any WrappaHandler.Type] = [
          InstallFonts.self, Audit.self, PortOpen.self, Drive.self, Registry.self, Cabinets.self,
          Gog.self, Wine.self,
        ]
      }
      """#

    /// The folder holding the built kit's module: the nearest above this test binary.
    static func kitModuleFolder() throws -> URL {
      var info = Dl_info()
      let found = dladdr(#dsohandle, &info) != 0
      let path = try #require(found ? info.dli_fname : nil, "can't find the test binary")
      var folder = URL(fileURLWithPath: String(cString: path)).deletingLastPathComponent()
      for _ in 0..<6 {
        for candidate in [folder, folder.appending(path: "Modules")] {
          let module = candidate.appending(path: "WrappaExtensionKit.swiftmodule")
          if FileManager.default.fileExists(atPath: module.path(percentEncoded: false)) {
            return candidate
          }
        }
        folder.deleteLastPathComponent()
      }
      Issue.record("no WrappaExtensionKit.swiftmodule above \(String(cString: path))")
      throw CancellationError()
    }

    @Test func aHandlerOutsideThePackageCompilesAgainstTheKitAlone() throws {
      let folder = FileManager.default.temporaryDirectory
        .appending(path: "kit-public-\(UUID().uuidString)", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: folder) }
      let file = folder.appending(path: "Handlers.swift")
      try Self.source.write(to: file, atomically: true, encoding: .utf8)
      let output = folder.appending(path: "out")
      FileManager.default.createFile(atPath: output.path(percentEncoded: false), contents: nil)
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
      process.arguments = [
        "swiftc", "-typecheck", "-parse-as-library", "-I",
        try Self.kitModuleFolder().path(percentEncoded: false), file.path(percentEncoded: false),
      ]
      let handle = try FileHandle(forWritingTo: output)
      process.standardOutput = handle
      process.standardError = handle
      try process.run()
      process.waitUntilExit()
      let said = String(decoding: try Data(contentsOf: output), as: UTF8.self)
      #expect(process.terminationStatus == 0, "\(said)")
    }
  }
#endif
