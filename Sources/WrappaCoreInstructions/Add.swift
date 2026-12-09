import Foundation
import WrappaExtensionKit

/// `ADD`: puts a file or folder in the tree (docs/wrappfile/instructions.md § "ADD").
///
/// From a path of the Mac's, or another stage's (`stage://`); a download, unpacking and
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
    let stage = Self.stagePath(source)
    if stage == nil && source.contains("://") {
      throw core.notYetSupported("ADD from \(source)")
    }
    let mode = try chmod.map { try Self.mode($0) }

    // docs/wrappfile/instructions.md § "ADD" - a stage's path is always allowed: it's read
    // from that stage's tree, built first.
    let read = stage == nil ? try await step.fsAccess(source, checksum: checksum) : nil
    try await step.work("add") {
      let contents = try step.tree()
      let from = try read ?? Self.stageFile(stage!, in: core)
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

  /// `stage://<stage>/<path>`'s stage and path, or nil for another source
  /// (docs/wrappfile/paths.md § "`stage://`" - the stage's name ends at the first `/`).
  static func stagePath(_ source: String) -> (stage: String, path: String)? {
    guard source.hasPrefix("stage://") else { return nil }
    let rest = source.dropFirst("stage://".count)
    guard let slash = rest.firstIndex(of: "/") else { return (String(rest), "") }
    return (String(rest[..<slash]), String(rest[rest.index(after: slash)...]))
  }

  /// The file a stage's path names, in its tree, which it mustn't leave through a link.
  static func stageFile(_ stage: (stage: String, path: String), in core: any CoreStepContext)
    throws -> URL
  {
    let contents = try core.stageContents(stage.stage)
    let file = try AppPath.resolve(stage.path, in: contents)
    let real = Access.realPath(file)
    // Bounded at the stage's Contents/, as a step's tree is (docs/wrappfile/paths.md § "`stage://`").
    let tree = Access.realPath(contents)
    guard real.pathComponents.starts(with: tree.pathComponents) else {
      throw Refusal("stage://\(stage.stage)/\(stage.path) leads out of that stage's tree")
    }
    guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
      throw Refusal("stage://\(stage.stage)/\(stage.path) isn't in that stage's tree")
    }
    return file
  }

  /// A mode written in octal, as `--chmod` takes it.
  static func mode(_ text: String) throws -> Int {
    guard let mode = Int(text, radix: 8), mode <= 0o777 else {
      throw Refusal("--chmod=\(text) isn't a mode from 000 to 777")
    }
    return mode
  }
}
