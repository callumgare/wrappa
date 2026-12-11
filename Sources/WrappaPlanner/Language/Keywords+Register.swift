import WrappaExtensionKit

// REGISTER's forms, one keyword for each extension point: docs/extensions/extension-points.md
// § "REGISTER" (one that ends with a path is one line, and so is one with `--to`; any other
// opens a block), and docs/wrappfile/instructions.md § "REGISTER KIND".

extension Keyword {
  private static let checksum = SlotDeclaration.option("checksum", .text(.checksum))
  private static let path = SlotDeclaration.argument("path", .text(.hostRelativePath))

  /// A `REGISTER` keyword's: written where a stage's instructions are, and declaring.
  private static func register(
    _ point: String, _ forms: [KeywordForm], body: BodyRule = .context(.handler),
    contexts: Set<ContextKind> = ContextKind.build, milestone: String = "M3"
  ) -> Keyword {
    Keyword(
      name: "REGISTER " + point, contexts: contexts, forms: forms, body: body,
      declares: true, milestone: milestone)
  }

  /// A form ending with a handler's path, on one line.
  private static func line(_ slots: [SlotDeclaration], when: @escaping @Sendable ([String]) -> Bool)
    -> KeywordForm
  {
    KeywordForm(slots: slots + [checksum, path], matches: when)
  }

  /// A form opening a block, its handler.
  private static func block(
    _ slots: [SlotDeclaration], when: @escaping @Sendable ([String]) -> Bool
  ) -> KeywordForm {
    KeywordForm(opensBody: true, slots: slots, matches: when)
  }

  static let registerInstruction = register(
    "INSTRUCTION",
    [
      block([.argument("name")]) { plainWords($0).count == 1 },
      line([.argument("name")]) { _ in true },
    ], milestone: "M2d")

  static let registerUnpacker = register(
    "UNPACKER",
    [
      block([.option("extension", repeats: true), .option("magic", repeats: true)]) {
        plainWords($0).isEmpty
      },
      line([.option("extension", repeats: true), .option("magic", repeats: true)]) { _ in true },
    ])

  static let registerPathScheme = register(
    "PATH-SCHEME",
    [
      KeywordForm(
        slots: [
          .argument("name"), .option("short"), .option("match", required: true),
          .option("to", .text(.anyPath), required: true), .option("separator"),
        ], matches: { gives("to", $0) }),
      block([.argument("name"), .option("short")]) { plainWords($0).count == 1 },
      line([.argument("name"), .option("short")]) { _ in true },
    ])

  static let registerEditor = register(
    "EDITOR",
    [
      line([
        .option("option", repeats: true, required: true),
        .option("default-target", .text(.anyPath)),
      ]) { _ in
        true
      }
    ],
    body: .none)

  static let registerCommandRunner = register(
    "COMMAND-RUNNER",
    [
      KeywordForm(
        slots: [.option("match", required: true), .option("to", required: true)],
        matches: { gives("to", $0) }),
      block([.option("match", required: true)]) { plainWords($0).isEmpty },
      line([.option("match")]) { _ in true },
    ])

  static let registerMountType = register(
    "MOUNT-TYPE", [line([.argument("name")]) { _ in true }], body: .none)

  /// docs/extensions/extension-points.md § "REGISTER TOOL" - registered at a file's top
  /// level, as a tool belongs to the module, not to a stage or a build.
  static let registerTool = register(
    "TOOL", [line([.argument("name")]) { _ in true }], body: .none, contexts: [.topLevel])

  static let registerWatchable = register(
    "WATCHABLE", [line([.argument("keyword")]) { _ in true }], body: .none)

  /// `REGISTER KIND <name>`, a block of `FIELD`s: a declaration, registering no handler.
  static let registerKind = register(
    "KIND", [KeywordForm(opensBody: true, slots: [.argument("name")])],
    body: .context(.kind), milestone: "M2b")
}
