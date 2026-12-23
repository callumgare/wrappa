import Foundation
import Testing
import WrappaTestSupport

/// The package's targets are split by who needs them.
@Suite(.serialized) struct BoundaryTests {

  /// @see docs/architecture.md § "Two rules the tests keep" - the launcher links
  /// `WrappaExecutor` and core modules' instruction code only.
  @Test func theLauncherCarriesNoParserOrPlanner() async throws {
    let package = try await DescribedPackage.root.value
    let closure = package.closure(of: "wrappa-launcher")
    #expect(
      closure == [
        "wrappa-launcher", "WrappaLaunch", "WrappaExecutor", "WrappaCoreInstructions",
        "WrappaExtensionKit", "WrappaValues", "WrappaRuntime", "CWrappaSystem",
        "WrappaLauncherRevision", "WrappaCoreModules", "WrappaTestcoreHandlers",
        "WrappaRosettaHandlers", "RosettaKit", "DiskImages", "WrappaWineHandlers", "WineKit",
      ])
    #expect(!closure.contains("WrappaSyntax"))
    #expect(!closure.contains("WrappaPlanner"))
    #expect(!closure.contains("Wrappa"))
    // docs/modules/wine.md § "The libraries" - wrappa's launcher links WineKit, and would
    // link WineHostKit only once its launch shows Wine's windows.
    #expect(!closure.contains("WineHostKit"))
    #expect(!closure.contains("WineHostProtocol"))
  }

  /// What the planner and the launcher both compute needs neither the parser nor the
  /// planner: it carries its own place in a `.wap` file.
  @Test func theValuesNeedOnlyTheExtensionKit() async throws {
    let package = try await DescribedPackage.root.value
    #expect(package.closure(of: "WrappaValues") == ["WrappaValues", "WrappaExtensionKit"])
  }

  /// AppKit stays in the launcher's own target and `WineHostKit`: the launch's logic, what
  /// runs steps and the values beside them never import it, so they're tested without
  /// windows. Every other target in `Sources/` is checked, so a new one is too.
  @Test func onlyTheLauncherTargetMayUseAppKit() async throws {
    let package = try await DescribedPackage.root.value
    let checked = package.paths.filter { name, path in
      path.hasPrefix("Sources/") && !["wrappa-launcher", "WineHostKit"].contains(name)
    }
    #expect(checked.count > 10, "\(checked.keys.sorted())")
    for (target, path) in checked.sorted(by: { $0.key < $1.key }) {
      // A C target has no Swift.
      for file in try swiftFiles(in: Repo.root.appending(path: path), allowingNone: true) {
        let modules = importedModules(in: try String(contentsOf: file, encoding: .utf8))
        // Cocoa and SwiftUI bring AppKit with them.
        for framework in ["AppKit", "Cocoa", "SwiftUI"] {
          #expect(
            !modules.contains(framework),
            "\(target)'s \(file.lastPathComponent) imports \(framework)")
        }
      }
    }
  }

  /// `CWrappaSystem` declares macOS's own C libraries and depends on nothing; the
  /// launcher may link it, as everything it links is in `/usr/lib` (the launcher's
  /// linked libraries are checked in LauncherResourceTests).
  @Test func theSystemDeclarationsStandAlone() async throws {
    let package = try await DescribedPackage.root.value
    #expect(package.closure(of: "CWrappaSystem") == ["CWrappaSystem"])
    #expect(package.closure(of: "wrappa-launcher").contains("CWrappaSystem"))
  }

  /// @see docs/own-launcher.md § "WrappaRuntime"
  @Test func theRuntimeNeedsNoPlannerAndNoAppKit() async throws {
    let package = try await DescribedPackage.root.value
    #expect(package.closure(of: "WrappaRuntime") == ["WrappaRuntime"])
    let folder = Repo.root.appending(path: try #require(package.paths["WrappaRuntime"]))
    for file in try swiftFiles(in: folder) {
      let modules = importedModules(in: try String(contentsOf: file, encoding: .utf8))
      // Cocoa and SwiftUI bring AppKit with them.
      for framework in ["AppKit", "Cocoa", "SwiftUI"] {
        #expect(!modules.contains(framework), "\(file.lastPathComponent) imports \(framework)")
      }
    }
  }

  /// @see docs/swift-api.md § "Where it lives" - the public products.
  @Test func onlyThePublicTargetsAreProducts() async throws {
    let package = try await DescribedPackage.root.value
    #expect(package.productMemberships["WrappaTestSupport"] == [])
    #expect(package.productMemberships["WrappaRuntime"]?.contains("WrappaRuntime") == true)
    #expect(package.productMemberships["Wrappa"]?.contains("Wrappa") == true)
    #expect(
      package.productMemberships["WrappaExtensionKit"]?.contains("WrappaExtensionKit") == true)
    // docs/swift-api.md § "Where it lives" - one for each core module, and the libraries a
    // core module is built on.
    #expect(package.productMemberships["WrappaRosetta"]?.contains("WrappaRosetta") == true)
    #expect(package.productMemberships["RosettaKit"]?.contains("RosettaKit") == true)
    #expect(package.productMemberships["WineKit"]?.contains("WineKit") == true)
    // docs/internals/wine.md § "Disk images" - DiskImages is no product of
    // its own, only part of those that use it.
    #expect(package.productMemberships["DiskImages"]?.contains("DiskImages") != true)
  }

  /// @see docs/modules/wine.md § "The libraries" - plain Swift, with no AppKit, depending on none of wrappa's targets and named without "wrappa"
  @Test func wineKitStandsAlone() async throws {
    let package = try await DescribedPackage.root.value
    #expect(package.closure(of: "WineKit") == ["WineKit", "DiskImages"])
    #expect(package.closure(of: "DiskImages") == ["DiskImages"])
    for target in ["WineKit", "DiskImages"] {
      #expect(!target.lowercased().contains("wrappa"))
    }
  }

  /// @see docs/modules/wine.md § "The libraries" - `WineHostKit` depends on `WineKit`, and adds Wine's host mode
  @Test func wineHostKitStandsOnWineKitAlone() async throws {
    let package = try await DescribedPackage.root.value
    #expect(
      Set(package.closure(of: "WineHostKit"))
        == ["WineHostKit", "WineHostProtocol", "WineKit", "DiskImages"])
    #expect(package.closure(of: "WineHostProtocol") == ["WineHostProtocol"])
    #expect(package.productMemberships["WineHostKit"]?.contains("WineHostKit") == true)
    for target in ["WineHostKit", "WineHostProtocol"] {
      #expect(!target.lowercased().contains("wrappa"))
    }
    // It needs AppKit, so the module never links it.
    for user in ["WrappaWineHandlers", "WrappaWine", "WrappaCoreModules", "Wrappa"] {
      #expect(!package.closure(of: user).contains("WineHostKit"), "\(user) links WineHostKit")
    }
    let folder = Repo.root.appending(path: try #require(package.paths["WineHostKit"]))
    for file in try swiftFiles(in: folder) {
      let text = try String(contentsOf: file, encoding: .utf8)
      for module in importedModules(in: text) {
        #expect(
          !module.lowercased().contains("wrappa"), "\(file.lastPathComponent) imports \(module)")
      }
      for layout in ["Application Support/wrappa", "stores/", "cafe.cals.wrappa.wine."] {
        #expect(
          !text.contains(layout), "\(file.lastPathComponent) knows wrappa's stores (\(layout))")
      }
    }
  }

  /// @see Sources/RosettaKit/RosettaKit.docc/RosettaKit.md § "Overview" - plain Swift, with no AppKit, depending on none of wrappa's other targets and named without "wrappa"
  @Test func rosettaKitStandsAlone() async throws {
    let package = try await DescribedPackage.root.value
    #expect(package.closure(of: "RosettaKit") == ["RosettaKit"])
    #expect(!"RosettaKit".lowercased().contains("wrappa"))
  }

  /// The kits import none of wrappa's modules and no AppKit, and `WineKit` knows nothing
  /// of where wrappa keeps a store: the caller gives each store's folder, its lock held.
  /// @see docs/internals/wine.md § "The session at launch" - The library is given the store's folder with its lock held, and takes no lock of its own
  @Test(arguments: ["WineKit", "RosettaKit", "DiskImages"])
  func aKitImportsNothingOfWrappasAndNoAppKit(_ target: String) async throws {
    let package = try await DescribedPackage.root.value
    let folder = Repo.root.appending(path: try #require(package.paths[target]))
    for file in try swiftFiles(in: folder) {
      let text = try String(contentsOf: file, encoding: .utf8)
      for module in importedModules(in: text) {
        #expect(
          !module.lowercased().contains("wrappa"), "\(file.lastPathComponent) imports \(module)")
        #expect(
          !["AppKit", "Cocoa", "SwiftUI"].contains(module),
          "\(file.lastPathComponent) imports \(module)")
      }
      for layout in ["Application Support/wrappa", "stores/", "cafe.cals.wrappa.wine."] {
        #expect(
          !text.contains(layout), "\(file.lastPathComponent) knows wrappa's stores (\(layout))")
      }
    }
  }

  /// The import scans find a module however it's imported.
  @Test func importsAreFoundHoweverTheyreWritten() {
    let source = """
      import Foundation
      import struct AppKit.NSRect
      @testable import WrappaLaunch
      @_exported import WineHostProtocol
      public import Cocoa.Something
      import class SwiftUI.View
      // import Commented
      let important = "import Nothing"
      """
    #expect(
      importedModules(in: source) == [
        "Foundation", "AppKit", "WrappaLaunch", "WineHostProtocol", "Cocoa", "SwiftUI",
      ])
  }

  /// The test handler and its kit types are the tests' alone: in no library, only the
  /// test executables' own implicit products, which `swift test` builds beside the tests.
  @Test func theTestHandlerIsNeverAProduct() async throws {
    let package = try await DescribedPackage.root.value
    let testExecutables: Set = [
      "wrappa-test-handler", "wrappa-test-helper", "wrappa-testcore-handler",
      "wrappa-rosetta-handler", "wine-host-test-driver",
    ]
    for target in [
      "wrappa-test-handler", "WrappaTestHandlerTypes", "wrappa-test-helper",
      "wrappa-testcore-handler", "wrappa-rosetta-handler", "wine-host-test-driver",
    ] {
      let memberships = try #require(package.productMemberships[target], "\(target) is a target")
      #expect(
        Set(memberships).isSubset(of: testExecutables), "\(target) is in \(memberships)")
    }
  }

  /// The core modules' table depends on their handlers and what they're written against
  /// alone, and the handlers on the kit and the public libraries alone, as a third party's
  /// program would: the wine module's tools take a store's lock through `WrappaRuntime`, as
  /// a caller's own tools would.
  /// @see docs/internals/handlers.md § "Core modules, compiled in"
  @Test func theCoreModulesTableNeedsOnlyTheirHandlers() async throws {
    let package = try await DescribedPackage.root.value
    #expect(
      package.closure(of: "WrappaCoreModules") == [
        "WrappaCoreModules", "WrappaCoreInstructions", "WrappaExtensionKit", "CWrappaSystem",
        "WrappaTestcoreHandlers", "WrappaRosettaHandlers", "RosettaKit", "DiskImages",
        "WrappaWineHandlers", "WineKit", "WrappaRuntime",
      ])
    #expect(
      Set(package.closure(of: "WrappaWineHandlers")) == [
        "WrappaWineHandlers", "WrappaExtensionKit", "WineKit", "DiskImages",
        "WrappaRosettaHandlers", "RosettaKit", "WrappaRuntime",
      ])
    #expect(
      package.closure(of: "WrappaTestcoreHandlers") == [
        "WrappaTestcoreHandlers", "WrappaExtensionKit",
      ])
    #expect(
      package.closure(of: "WrappaRosettaHandlers") == [
        "WrappaRosettaHandlers", "WrappaExtensionKit", "RosettaKit",
      ])
  }

  /// testcore, a core module only tests have, is in debug builds alone: its handlers, its
  /// program and its `CoreModule` type are each wholly inside `#if DEBUG`, so a release
  /// build of wrappa, its launcher or the CLI has none of it.
  /// @see docs/testing.md § "testcore and the modules' stand-ins"
  @Test func testcoreIsInDebugBuildsAlone() throws {
    let files =
      try swiftFiles(in: Repo.root.appending(path: "Tests/WrappaTestcoreHandlers"))
      + swiftFiles(in: Repo.root.appending(path: "Tests/WrappaTestcoreHandler"))
      + [Repo.root.appending(path: "Sources/Wrappa/CoreModules/Testcore.swift")]
    #expect(files.count >= 3)
    for file in files {
      let code = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty && !$0.hasPrefix("//") }
      #expect(code.first == "#if DEBUG", "\(file.lastPathComponent) starts outside #if DEBUG")
      #expect(code.last == "#endif", "\(file.lastPathComponent) ends outside #if DEBUG")
    }
  }

  /// @see docs/swift-api.md § "Where it lives" - the kit depends on none of wrappa's other
  /// targets, and on Foundation alone
  @Test func theExtensionKitStandsAlone() async throws {
    let package = try await DescribedPackage.root.value
    #expect(package.closure(of: "WrappaExtensionKit") == ["WrappaExtensionKit"])
    let folder = Repo.root.appending(path: try #require(package.paths["WrappaExtensionKit"]))
    for file in try swiftFiles(in: folder) {
      let text = try String(contentsOf: file, encoding: .utf8)
      for module in importedModules(in: text) {
        #expect(
          ["Foundation", "Darwin"].contains(module), "\(file.lastPathComponent) imports \(module)")
      }
    }
  }

  /// The test that plays a caller's own launcher reaches Wine through the libraries a
  /// caller has, never wrappa's own launch: it imports nothing of `WrappaLaunch`, and names
  /// none of its types.
  /// @see Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - through `WineKit`
  @Test func theOwnLauncherTestUsesNothingOfWrappaLaunch() async throws {
    let package = try await DescribedPackage.root.value
    let test = Repo.root.appending(path: "Tests/WrappaTests/OwnLauncherTests.swift")
    let text = try String(contentsOf: test, encoding: .utf8)
    #expect(!importedModules(in: text).contains("WrappaLaunch"), "it imports WrappaLaunch")
    let launch = Repo.root.appending(path: try #require(package.paths["WrappaLaunch"]))
    let declaration =
      /^(?:@\w+ )*(?:(?:public|package|internal|fileprivate|private|final) )*(?:struct|class|enum|protocol|actor|typealias) (\w+)/
      .anchorsMatchLineEndings()
    var names: Set<String> = []
    for file in try swiftFiles(in: launch) {
      let source = try String(contentsOf: file, encoding: .utf8)
      for match in source.matches(of: declaration) { names.insert(String(match.1)) }
    }
    #expect(names.contains("LaunchSession"), "WrappaLaunch's types are found")
    let used = Set(
      text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }).map(String.init))
    #expect(used.isDisjoint(with: names), "it names \(used.intersection(names).sorted())")
  }
}

/// The modules a Swift file imports, however each import is written: `import X`,
/// `import X.Y`, `import struct X.Y`, `@testable import X`, `public import X`.
func importedModules(in source: String) -> [String] {
  let modifiers: Set = ["public", "package", "internal", "fileprivate", "private"]
  let kinds: Set = ["typealias", "struct", "class", "enum", "protocol", "let", "var", "func"]
  var modules: [String] = []
  for line in source.split(separator: "\n") {
    var words = line.split(whereSeparator: \.isWhitespace).map(String.init)[...]
    while let first = words.first, first.hasPrefix("@") || modifiers.contains(first) {
      words = words.dropFirst()
    }
    guard words.first == "import" else { continue }
    words = words.dropFirst()
    if let kind = words.first, kinds.contains(kind) { words = words.dropFirst() }
    guard let path = words.first?.split(separator: ";").first,
      let module = path.split(separator: ".").first
    else { continue }
    modules.append(String(module))
  }
  return modules
}

func swiftFiles(in folder: URL, allowingNone: Bool = false) throws -> [URL] {
  guard
    let enumerator = FileManager.default.enumerator(
      at: folder, includingPropertiesForKeys: nil)
  else { throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: folder.path]) }
  let files = enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
  // A check over no files would pass whatever they held.
  if files.isEmpty && !allowingNone {
    throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: folder.path])
  }
  return files
}
