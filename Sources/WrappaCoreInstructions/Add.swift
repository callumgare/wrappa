import Foundation
import WrappaExtensionKit

/// `ADD`: puts a file or folder in the tree (docs/wrappfile/instructions.md § "ADD").
///
/// In M1, from a path of the Mac's only; a download, another stage's path, unpacking and
/// mirrors come in M3.
public struct Add: WrappaInstruction {
  public static let keyword = "ADD"
  public static let usableIn: Set<Use> = [.build]

  @Option(name: "checksum", kind: .text(.checksum)) var checksum: String?
  @Option(name: "mirror", repeating: .text(.url)) var mirrors: [String]
  @Option(name: "unpack", repeating: .any) var unpack: [JSONValue]
  @Option(name: "chmod", kind: Schema.text.pattern("^0?[0-7]{3}$")) var chmod: String?
  @Option(name: "rebuild-on-contents-change") var rebuildOnContentsChange = true
  @Argument(name: "source", kind: .text(.hostRelativePath)) var source: String
  @Argument(name: "destination", kind: .text(.wrappRelativePath)) var destination: String

  public init() {}

  public func body(_ step: any StepContext) async throws {
    guard let core = step as? any CoreStepContext else {
      throw step.refuse("ADD is wrappa's own")
    }
    if !mirrors.isEmpty { throw core.notYetSupported("ADD --mirror") }
    if !unpack.isEmpty { throw core.notYetSupported("ADD --unpack") }
    if source.contains("://") { throw core.notYetSupported("ADD from \(source)") }
    let mode = try chmod.map { try Self.mode($0) }

    let from = try await step.fsAccess(source, checksum: checksum)
    try await step.work("add") {
      let contents = try step.tree()
      let added = try FileCopy.add(from, to: destination, in: contents, mode: mode)
      // What's checked is what's in the tree, not the source read again
      // (docs/wrappfile/instructions.md § "ADD" - a folder is checked as it's added).
      if let checksum, let file = added.first, added.count == 1 {
        do {
          try FileChecksum.verify(file, matches: checksum)
        } catch {
          try? AppTree.removeTree(file)
          throw error
        }
      } else if checksum != nil {
        throw core.notYetSupported("a folder's checksum (its NAR hash)")
      }
    }
  }

  /// A mode written in octal, as `--chmod` takes it.
  static func mode(_ text: String) throws -> Int {
    guard let mode = Int(text, radix: 8), mode <= 0o777 else {
      throw Refusal("--chmod=\(text) isn't a mode from 000 to 777")
    }
    return mode
  }
}
