import Foundation
import WrappaExtensionKit

/// A mode as `ADD --chmod` takes it, in `chmod`'s own syntax
/// (docs/wrapp/instructions/add.md § "ADD"): octal sets the whole mode; symbolic clauses
/// (`u+w`, `go-w`, `u=rwX,go=rX`) change each file's and folder's own.
package struct FileModeChange: Sendable, Equatable, ExpressibleByIntegerLiteral {
  /// One clause's operation: who it's for, and what it does to their bits.
  struct Operation: Sendable, Equatable {
    enum Kind: Character, Sendable { case add = "+", remove = "-", set = "=" }
    /// The class whose bits another's are copied from (`g=u`), if any.
    enum Copied: Character, Sendable { case user = "u", group = "g", other = "o" }

    var who: Int
    var kind: Kind
    var bits: Int
    var searchable: Bool
    var copied: Copied?
  }

  /// A mode set whole, or nil for symbolic clauses.
  let absolute: Int?
  let operations: [Operation]

  package init(integerLiteral mode: Int) {
    absolute = mode & 0o777
    operations = []
  }

  /// Whether `text` is an octal mode, which sets every file's mode whatever it was.
  package static func isAbsolute(_ text: String) -> Bool {
    text.count >= 3 && text.count <= 4 && Int(text, radix: 8) != nil && text.allSatisfy(\.isNumber)
  }

  package init(_ text: String) throws {
    if Self.isAbsolute(text) {
      guard let mode = Int(text, radix: 8), mode <= 0o777 else {
        throw Refusal("--chmod=\(text) isn't a mode from 000 to 777")
      }
      absolute = mode
      operations = []
      return
    }
    absolute = nil
    var operations: [Operation] = []
    for clause in text.split(separator: ",", omittingEmptySubsequences: false) {
      operations += try Self.parse(clause, in: text)
    }
    self.operations = operations
  }

  /// The bits each class a clause can name covers.
  private static let classes: [Character: Int] = ["u": 0o700, "g": 0o070, "o": 0o007, "a": 0o777]

  private static func parse(_ clause: Substring, in text: String) throws -> [Operation] {
    let refusal = Refusal(
      "--chmod=\(text) isn't an octal mode (755) or chmod's symbolic form (u+w, go=rX)")
    var rest = clause[...]
    var who = 0
    while let first = rest.first, let bits = classes[first] {
      who |= bits
      rest.removeFirst()
    }
    // With no class named, every class is meant: wrappa has no umask to leave out.
    if who == 0 { who = 0o777 }
    var operations: [Operation] = []
    while let first = rest.first {
      guard let kind = Operation.Kind(rawValue: first) else { throw refusal }
      rest.removeFirst()
      var operation = Operation(who: who, kind: kind, bits: 0, searchable: false)
      if let first = rest.first, let copied = Operation.Copied(rawValue: first) {
        operation.copied = copied
        rest.removeFirst()
      } else {
        while let first = rest.first, "rwxX".contains(first) {
          switch first {
          case "r": operation.bits |= 0o444
          case "w": operation.bits |= 0o222
          case "x": operation.bits |= 0o111
          default: operation.searchable = true
          }
          rest.removeFirst()
        }
      }
      operations.append(operation)
    }
    guard !operations.isEmpty else { throw refusal }
    return operations
  }

  /// The mode a file or folder whose mode is `mode` is given. `X` is execute for a folder,
  /// and for a file that some class may already execute.
  package func applied(to mode: Int, folder: Bool) -> Int {
    if let absolute { return absolute }
    var mode = mode & 0o777
    for operation in operations {
      var bits = operation.bits
      if operation.searchable && (folder || mode & 0o111 != 0) { bits |= 0o111 }
      if let copied = operation.copied {
        let shift = [Operation.Copied.user: 6, .group: 3, .other: 0][copied]!
        bits = ((mode >> shift) & 0o7) * 0o111
      }
      bits &= operation.who
      switch operation.kind {
      case .add: mode |= bits
      case .remove: mode &= ~bits
      case .set: mode = (mode & ~operation.who) | bits
      }
    }
    return mode
  }
}
