import Testing

@testable import WrappaExtensionKit

/// A code instruction declared as a third party would, to test what the kit derives.
private struct InstallFonts: WrappaInstruction {
  static let keyword = "INSTALL-FONTS"
  static let usableIn: Set<Use> = [.build]
  @Option(name: "fonts", kind: .list(of: .text)) var fonts: [String]
  @Option(name: "catalogue", kind: .text(.hostRelativePath)) var catalogue: String?
  @Option(name: "pack") var pack = false
  @Option(name: "ini", repeating: .text) var ini: [String]
  @Argument(name: "target", kind: .text(.wrappRelativePath)) var target: String

  func body(_ step: any StepContext) async throws {}
}

/// @see docs/extensions/executable-handlers.md § "WrappaExtensionKit"
@Suite struct SignatureTests {
  /// @see docs/extensions/extension-protocol.md § "Signatures"
  @Test func isDerivedFromTheDeclarations() {
    let json = InstallFonts.signature.json
    let properties = json["options"]?["properties"]
    #expect(properties?["fonts"] == ["type": "array", "items": ["type": "string"]])
    #expect(
      properties?["catalogue"] == ["type": "string", "format": "wrappa:host-relative-path"])
    #expect(properties?["pack"] == ["type": "boolean", "default": false])
    #expect(
      properties?["ini"]
        == ["type": "array", "items": ["type": "string"], "wrappa:repeat": true])
    #expect(json["options"]?["required"] == ["fonts"])
    #expect(json["options"]?["additionalProperties"] == false)
    #expect(json["arguments"]?["maxItems"] == 1)
    #expect(json["used-in"] == ["build"])
  }

  @Test func readsAUseIntoAFreshValue() throws {
    let made = try InstallFonts.make(
      InstructionUse(
        options: [
          .init(name: "fonts", value: ["arial"]), .init(name: "pack", value: nil),
          .init(name: "ini", value: "a"), .init(name: "ini", value: "b"),
        ],
        arguments: ["Resources/fonts/"]))
    #expect(made.fonts == ["arial"])
    #expect(made.pack)
    #expect(made.ini == ["a", "b"])
    #expect(made.catalogue == nil)
    #expect(made.target == "Resources/fonts/")
    let fresh = InstallFonts()
    #expect(fresh.pack == false)
  }

  /// @see docs/cli.md § "Check ids"
  @Test(arguments: [
    (
      InstructionUse(options: [.init(name: "colour", value: "red")], arguments: ["x"]),
      "unknown-option"
    ),
    (InstructionUse(options: [], arguments: ["x"]), "missing-option"),
    (
      InstructionUse(
        options: [.init(name: "fonts", value: []), .init(name: "fonts", value: [])],
        arguments: ["x"]), "repeated-option"
    ),
    (
      InstructionUse(options: [.init(name: "fonts", value: [])], arguments: []),
      "wrong-argument-count"
    ),
    (
      InstructionUse(options: [.init(name: "fonts", value: [])], arguments: ["x", "y"]),
      "wrong-argument-count"
    ),
    (
      InstructionUse(options: [.init(name: "fonts", value: "arial")], arguments: ["x"]),
      "wrong-kind"
    ),
    (
      InstructionUse(
        options: [.init(name: "fonts", value: []), .init(name: "catalogue", value: nil)],
        arguments: ["x"]),
      "wrong-kind"
    ),
  ])
  func reportsAUseThatDoesNotFit(use: InstructionUse, check: String) {
    #expect(throws: UseProblems.self) { try InstallFonts.make(use) }
    do {
      _ = try InstallFonts.make(use)
    } catch {
      #expect(error.problems.map(\.check).contains(check), "\(error.problems)")
    }
  }

  /// @see docs/wrappfile/types.md § "Booleans given bare"
  @Test func aBoolGivenAValue() throws {
    let made = try InstallFonts.make(
      InstructionUse(
        options: [.init(name: "fonts", value: []), .init(name: "pack", value: false)],
        arguments: ["x"]))
    #expect(made.pack == false)
  }
}

/// @see docs/wrappfile/syntax.md § "A raw command"
@Suite struct RawCommandTests {
  @Test func quotesAValueOutsideQuotesAsOneWord() throws {
    let command = RawCommand(parts: [
      .text("cp -R "), .value("/Volumes/Drift Disc 1", quoting: .none), .text("/Data x"),
    ])
    #expect(try command.shellText() == "cp -R '/Volumes/Drift Disc 1'/Data x")
  }

  @Test func quotesAListAsOneWordEach() throws {
    let command = RawCommand(parts: [.text("make "), .value(["-j", "it's"], quoting: .none)])
    #expect(try command.shellText() == #"make '-j' 'it'\''s'"#)
  }

  @Test func escapesInsideDoubleQuotes() throws {
    let command = RawCommand(parts: [
      .text("echo \""), .value(#"a "b" $c"#, quoting: .double), .text("\""),
    ])
    #expect(try command.shellText() == #"echo "a \"b\" \$c""#)
  }

  @Test func escapesInsideSingleQuotes() throws {
    let command = RawCommand(parts: [.text("echo '"), .value("it's", quoting: .single), .text("'")])
    #expect(try command.shellText() == #"echo 'it'\''s'"#)
  }

  @Test func refusesAnObject() {
    let command = RawCommand(parts: [.value(["a": 1], quoting: .none)])
    #expect(throws: RawCommandError.self) { try command.shellText() }
  }

  @Test func roundTripsThroughThePlansJSON() {
    let command = RawCommand(parts: [.text("echo "), .value(3, quoting: .none)])
    #expect(RawCommand(json: command.json) == command)
  }
}

/// A slot whose kind a `$ref` names, its `$defs` with it.
private let sessionKind = Schema(json: [
  "$ref": "#/$defs/session",
  "$defs": ["session": ["type": "object", "properties": ["prefix": ["type": "string"]]]],
])

private struct UseSession: WrappaInstruction {
  static let keyword = "USE-SESSION"
  static let usableIn: Set<Use> = [.build]
  @Option(name: "session", kind: sessionKind) var session: JSONValue?
  @Argument(name: "other", kind: sessionKind) var other: JSONValue

  func body(_ step: any StepContext) async throws {}
}

/// @see docs/wrappfile/types.md § "The JSON form" - each schema is a document of its own, the $defs its $refs use at its root
@Suite struct SignatureDefinitionsTests {
  @Test func aSlotsDefinitionsAreAtItsSchemasRoot() {
    let json = UseSession.signature.json
    let options = Schema(json: json["options"] ?? .null)
    #expect(options.unsupportedKeyword == nil, "\(options.json.jsonText)")
    #expect(options.defs["session"] != nil)
    let arguments = Schema(json: json["arguments"] ?? .null)
    #expect(arguments.defs["session"] != nil, "\(arguments.json.jsonText)")
    #expect(json["arguments"]?["prefixItems"]?.arrayValue?.first?["$defs"] == nil)
  }
}
