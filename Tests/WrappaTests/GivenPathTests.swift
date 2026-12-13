import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// A kind with a path in a field.
private let media = """
  REGISTER KIND media
    FIELD disc --kind=host-relative-path
  END

  """

/// A path as the plan writes it, its links followed when it's there (a module's folder is
/// written as found); nil for a relative one, which wasn't resolved.
private func standard(_ path: String?) -> String? {
  guard let path, path.hasPrefix("/") else { return nil }
  guard let real = realpath(path, nil) else { return path }
  defer { free(real) }
  return String(cString: real)
}

/// A path in a folder, links in the folder followed (`realpath`, as Foundation's
/// `resolvingSymlinksInPath` drops `/private`).
private func full(_ folder: URL, _ path: String) -> String {
  guard let real = realpath(folder.path(percentEncoded: false), nil) else { return "" }
  defer { free(real) }
  return URL(fileURLWithPath: String(cString: real)).appending(path: path)
    .path(percentEncoded: false)
}

/// The text a plan's `RUN echo <path>` echoes.
private func echoed(_ command: String?) -> String? {
  guard let command, command.hasPrefix("RUN echo ") else { return nil }
  return String(command.dropFirst("RUN echo ".count)).trimmingCharacters(
    in: CharacterSet(charactersIn: "'"))
}

/// Every path in text with a meaning is resolved where the value is given, in the folder of
/// the Wrappfile whose line gives it, through the records and lists that hold it.
/// @see docs/wrappfile/types.md § "Text with a meaning" - checked, and resolved, where it's
/// given
@Suite struct GivenPathTests {
  /// @see docs/wrappfile/instructions.md § "TRIGGER"
  @Test func aTriggersDataHasItsPathsInFull() async throws {
    let flow = try FlowCase(
      media + """
        APP --default-id=a.b
        SIGNAL got
          ON MANUAL TRIGGER
          FIELD p --kind=host-relative-path
          FIELD s --kind=media
          FIELD d --kind=host-relative-path --default=assets/d
        END
        TRIGGER got --p=assets/x --s={disc: "assets/y"}
        RUN /usr/bin/true
        LAUNCH /usr/bin/true
        """)
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    let data = try #require(plan.signals.first { $0.name == "got" }?.triggers?.first?.data)
    #expect(standard(data["p"]?.stringValue) == full(flow.folder, "assets/x"))
    #expect(standard(data["s"]?["disc"]?.stringValue) == full(flow.folder, "assets/y"))
    #expect(standard(data["d"]?.stringValue) == full(flow.folder, "assets/d"))
  }

  @Test func aLaunchsTriggersDataHasItsPathsInFull() async throws {
    let flow = try FlowCase(
      media + """
        APP --default-id=a.b
        RUN /usr/bin/true
        LAUNCH
          SIGNAL got
            ON MANUAL TRIGGER
            FIELD s --kind=media
          END
          TRIGGER got --s={disc: "assets/y"}
        END
        """)
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    let trigger = try #require(plan.json["launch"]?["statements"]?.arrayValue?.last)
    let disc = trigger.jsonText
    #expect(disc.contains(full(flow.folder, "assets/y")) || disc.contains("/assets/y\""), "\(disc)")
    #expect(!disc.contains("\"assets/y\""), "\(disc)")
  }

  /// @see docs/wrappfile/instructions.md § "STATE"
  @Test(arguments: [
    "STATE st --kind=media", "CONST st --kind=media", "STATE st --kind=list --of=media",
  ])
  func aDeclarationsValueHasItsPathsInFull(declaration: String) async throws {
    let list = declaration.contains("list")
    let namespace = declaration.hasPrefix("CONST") ? "const" : "state"
    let flow = try FlowCase(
      media + """
        APP --default-id=a.b
        \(declaration) = \(list ? "[{disc: \"assets/z\"}]" : "{disc: \"assets/z\"}")
        RUN echo ${\(namespace).st\(list ? "[0]" : "").disc}
        LAUNCH /usr/bin/true
        """)
    defer { flow.remove() }
    let commands = try await flow.commands()
    #expect(standard(echoed(commands.first)) == full(flow.folder, "assets/z"), "\(commands)")
  }

  /// @see docs/wrappfile/instructions.md § "SET"
  @Test func aSetsValueHasItsPathsInFull() async throws {
    let flow = try FlowCase(
      media + """
        APP --default-id=a.b
        STATE st --kind=media = {disc: "assets/z"}
        SET st = {disc: "assets/w"}
        RUN echo ${state.st.disc}
        LAUNCH /usr/bin/true
        """)
    defer { flow.remove() }
    let commands = try await flow.commands()
    #expect(standard(echoed(commands.first)) == full(flow.folder, "assets/w"), "\(commands)")
  }

  @Test func aLaunchsStateHasItsPathsInFull() async throws {
    let flow = try FlowCase(
      media + """
        APP --default-id=a.b
        RUN /usr/bin/true
        LAUNCH
          STATE st --kind=media = {disc: "assets/z"}
        END
        """)
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    let state = try #require(plan.json["launch"]?["statements"]?.arrayValue?.first).jsonText
    #expect(!state.contains("\"assets/z\""), "\(state)")
    #expect(state.contains("/assets/z\""), "\(state)")
  }

  /// A default is written where its declaration is: a record's paths in that file's folder.
  /// @see docs/wrappfile/input.md § "Declaring one" - a relative host-relative-path default
  /// is in the Wrappfile's folder
  @Test func aDefaultsRecordHasItsPathsInFull() async throws {
    let flow = try FlowCase(
      media + """
        INPUT i --kind=media --default={disc: "assets/i"}
        APP --default-id=a.b
        RUN echo ${input.i.disc}
        LAUNCH /usr/bin/true
        """)
    defer { flow.remove() }
    let commands = try await flow.commands()
    #expect(standard(echoed(commands.first)) == full(flow.folder, "assets/i"), "\(commands)")
  }

  /// A module's kind, given a value by its importer: the importer's folder; a field left
  /// out, its default, the module's.
  /// @see docs/wrappfile/types.md § "REGISTER KIND" - a path in one of its fields is resolved
  /// where the value is given
  @Test func aModulesKindGivenByTheImporterIsInTheImportersFolder() async throws {
    let flow = try FlowCase(
      """
      USE ./mods/m.wrappfile
      APP --default-id=a.b
      STATE st --kind=m::media = {disc: "assets/z"}
      STATE left --kind=m::media = {}
      SIGNAL got
        ON MANUAL TRIGGER
        FIELD s --kind=m::media
      END
      TRIGGER got --s={disc: "assets/y"}
      RUN echo ${state.st.disc}
      RUN echo ${state.left.disc}
      M::SHOW {}
      LAUNCH /usr/bin/true
      """,
      files: [
        "mods/assets/m.txt": "m\n",
        "mods/m.wrappfile": """
        REGISTER KIND media
          FIELD disc --kind=host-relative-path --default=assets/m.txt
        END
        REGISTER INSTRUCTION show
          PARAM m --kind=media
          ADD ${param.m.disc} m.txt
        END

        """,
      ])
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    let commands = try await flow.commands()
    #expect(standard(echoed(commands.first)) == full(flow.folder, "assets/z"), "\(commands)")
    #expect(
      standard(echoed(commands.dropFirst().first)) == full(flow.folder, "mods/assets/m.txt"),
      "\(commands)")
    let data = try #require(plan.signals.first { $0.name == "got" }?.triggers?.first?.data)
    #expect(standard(data["s"]?["disc"]?.stringValue) == full(flow.folder, "assets/y"))
    let added = plan.steps.first { $0.keyword == "ADD" }?.arguments.first?.stringValue
    #expect(standard(added) == full(flow.folder, "mods/assets/m.txt"))
  }

  /// A module's params: one given on its `USE`, in the importer's folder; a default, the
  /// module's.
  /// @see docs/modules/overview.md § "Its params"
  @Test func aModulesParamsAreInTheFolderOfTheFileGivingThem() async throws {
    let flow = try FlowCase(
      """
      USE ./mods/m.wrappfile --given=["assets/g"]
      APP --default-id=a.b
      M::SHOW
      LAUNCH /usr/bin/true
      """,
      files: [
        "mods/m.wrappfile": """
        PARAM given --kind=list --of=host-relative-path
        PARAM left --kind=list --of=host-relative-path --default=["assets/l"]
        REGISTER INSTRUCTION show
          RUN echo ${param.given[0]}
          RUN echo ${param.left[0]}
        END

        """
      ])
    defer { flow.remove() }
    let commands = try await flow.commands()
    #expect(standard(echoed(commands.first)) == full(flow.folder, "assets/g"), "\(commands)")
    #expect(
      standard(echoed(commands.dropFirst().first)) == full(flow.folder, "mods/assets/l"),
      "\(commands)")
  }

  /// A custom instruction's `PARAM` default is its definition's: a record's paths in the
  /// folder of the file defining it.
  /// @see docs/wrappfile/instructions.md § "PARAM"
  @Test func aParamsDefaultRecordIsInTheDefiningFilesFolder() async throws {
    let flow = try FlowCase(
      """
      USE ./mods/m.wrappfile
      APP --default-id=a.b
      M::SHOW
      LAUNCH /usr/bin/true
      """,
      files: [
        "mods/m.wrappfile": media + """
          REGISTER INSTRUCTION show
            PARAM m --kind=media --default={disc: "assets/q"}
            RUN echo ${param.m.disc}
          END

          """
      ])
    defer { flow.remove() }
    let commands = try await flow.commands()
    #expect(standard(echoed(commands.first)) == full(flow.folder, "mods/assets/q"), "\(commands)")
  }
}

/// A path in the app with a scheme is left as written where it's given, not normalized as
/// a relative one, so it's still that scheme's where a path is taken.
/// @see docs/wrappfile/types.md § "Text with a meaning" - a path with a scheme stays as
/// written where it's given
@Suite struct GivenSchemePathTests {
  /// A declarative scheme for paths in the app.
  static let demo = """
    REGISTER PATH-SCHEME demo --match=^ --to=Resources/demo/
    APP --default-id=a.b

    """

  @Test(arguments: [
    "CONST t --kind=wrapp-relative-path", "STATE t --kind=wrapp-relative-path",
    "CONST t --kind=list --of=wrapp-relative-path",
  ])
  func aDeclarationsValueKeepsItsScheme(declaration: String) async throws {
    let list = declaration.contains("list")
    let namespace = declaration.hasPrefix("CONST") ? "const" : "state"
    let flow = try FlowCase(
      """
      APP --default-id=a.b
      \(declaration) = \(list ? "[\"stage://base/x\"]" : "\"stage://base/x\"")
      RUN echo ${\(namespace).t\(list ? "[0]" : "")}
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let commands = try await flow.commands()
    #expect(echoed(commands.first) == "stage://base/x", "\(commands)")
  }

  /// @see docs/wrappfile/instructions.md § "PARAM"
  @Test func aParamsValueKeepsItsScheme() async throws {
    let flow = try FlowCase(
      """
      APP --default-id=a.b
      REGISTER INSTRUCTION show
        PARAM p --kind=wrapp-relative-path
        RUN echo ${param.p}
      END
      SHOW stage://base/x
      LAUNCH /usr/bin/true
      """)
    defer { flow.remove() }
    let commands = try await flow.commands()
    #expect(echoed(commands.first) == "stage://base/x", "\(commands)")
  }

  /// @see docs/wrappfile/paths.md § "Where a path can have a scheme" - a code instruction's
  /// options and arguments of a path's kind, resolved before its handler is asked
  @Test func aValuePassedToACodeInstructionIsResolvedByItsScheme() async throws {
    let flow = try FlowCase(
      Self.demo + """
        CONST t --kind=wrapp-relative-path = "demo://x.txt"
        REGISTER INSTRUCTION put
          PARAM to --kind=wrapp-relative-path
          ADD f.txt ${param.to}
        END
        ADD f.txt ${const.t}
        PUT demo://y.txt
        LAUNCH /usr/bin/true
        """, files: ["f.txt": "f\n"])
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    let added = plan.steps.filter { $0.keyword == "ADD" }.map { $0.arguments.last?.stringValue }
    #expect(added == ["Resources/demo/x.txt", "Resources/demo/y.txt"], "\(added)")
  }
}
