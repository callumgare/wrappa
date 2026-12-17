import Testing
import WrappaExtensionKit

@testable import WrappaPlanner

/// Every option wrapper the kit offers, as a third party would declare them.
private struct EveryOption: WrappaInstruction {
  static let keyword = "EVERY-OPTION"
  static let usableIn: Set<Use> = [.build, .launch]
  static let returns: Schema? = .object
  @Option(name: "given", kind: .text(.appRelativePath)) var given: String
  @Option(name: "defaulted") var defaulted = 3
  @Option(name: "flag") var flag = false
  @Option(name: "maybe", kind: .handle(.process)) var maybe: String?
  @Option(name: "ini", repeating: .text) var ini: [String]
  @Option(name: "counts", repeating: .integer) var counts: [Int]
  @Option(name: "fonts", kind: .list(of: .text)) var fonts: [String]?
  @Argument(name: "target", kind: .text(.appRelativePath)) var target: String
  @Argument(name: "extra") var extra: String?

  func body(_ step: any StepContext) async throws {}
}

/// The variadic argument wrapper, which an instruction has after its fixed arguments.
private struct EveryArgument: WrappaInstruction {
  static let keyword = "EVERY-ARGUMENT"
  @Argument(name: "first") var first: String
  @Argument(name: "rest", variadic: .number) var rest: [Double]

  func body(_ step: any StepContext) async throws {}
}

/// What the kit declares is what wrappa reads back from the signature it answers with:
/// every wrapper's signature is one wrappa's own check takes.
/// @see docs/extensions/extension-protocol.md § "Signatures"
@Suite struct KitSignatureRoundTripTests {
  private func read(_ signature: Signature) throws -> CodeSignature {
    do {
      return try CodeSignature(json: signature.json)
    } catch {
      Issue.record("wrappa refused the kit's signature: \(error.message)")
      throw error
    }
  }

  private func sameSlots(_ kit: Signature, _ read: CodeSignature) {
    let wrappas = Set(CodeSignature.wrappasOptions.map(\.name))
    let options = read.slots.filter { $0.role == .option && !wrappas.contains($0.name) }
    #expect(options.map(\.name).sorted() == kit.options.map(\.name).sorted())
    for declared in kit.options {
      guard let got = options.first(where: { $0.name == declared.name }) else { continue }
      // The slot's schema keeps the option's `default` beside its kind.
      let kind = got.schema.json.objectValue?.filter { $0.key != "default" }
      #expect(kind == declared.schema.json.objectValue, "--\(declared.name)'s kind")
      #expect(got.repeats == declared.repeats, "--\(declared.name) repeating")
      #expect(got.required == declared.required, "--\(declared.name) required")
      #expect(got.defaultValue == declared.defaultValue, "--\(declared.name)'s default")
    }
    let arguments = read.slots.filter { $0.role == .argument }
    #expect(arguments.count == kit.arguments.count)
    for (got, declared) in zip(arguments, kit.arguments) {
      #expect(got.schema == declared.schema, "\(declared.name)'s kind")
      #expect(got.required == declared.required, "\(declared.name) required")
      #expect(got.variadic == declared.variadic, "\(declared.name) variadic")
    }
  }

  @Test func everyOptionWrapperIsReadBack() throws {
    let kit = EveryOption.signature
    let read = try read(kit)
    sameSlots(kit, read)
    #expect(read.usedIn == kit.usedIn)
    #expect(read.returns == kit.returns)
  }

  @Test func theVariadicArgumentIsReadBack() throws {
    let kit = EveryArgument.signature
    let read = try read(kit)
    sameSlots(kit, read)
  }

  /// @see docs/wrapp/types.md § "The JSON form" - the subset is strict
  @Test func wrappaRepeatIsTakenOnlyOnAnOptionsProperty() {
    let nested: JSONValue = [
      "options": [
        "type": "object",
        "properties": [
          "ini": [
            "type": "array", "items": ["type": "string", "wrappa:repeat": true],
          ]
        ],
      ]
    ]
    #expect(throws: SignatureUnreadable.self) { try CodeSignature(json: nested) }
  }
}
