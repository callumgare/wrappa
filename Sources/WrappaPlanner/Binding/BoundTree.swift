import WrappaExtensionKit
import WrappaSyntax

/// A `.wap` file bound: each node with what it is, the body context it's in and its words read
/// into its slots, with what binding found wrong. It's what `lint` checks and `plan` plans.
/// See docs/architecture.md § "The parser and the planner".
package struct BoundTree: Sendable {
  package var nodes: [BoundStatement]
  /// What binding found wrong, in the order found.
  package var problems: [Problem]
  package var warnings: [Problem]
  /// The uses nothing could check without what comes later (a module's instruction, a
  /// code instruction's program).
  package var unchecked: [UncheckedUse]
}

/// One node, bound.
package struct BoundStatement: Sendable {
  /// What a node is.
  package enum Meaning: Sendable {
    /// A keyword of the language, or a code instruction's.
    case keyword(Keyword)
    /// A use of an instruction the `.wap` file registers (`REGISTER INSTRUCTION`).
    case custom(String)
    /// A use nothing can check yet: a module's instruction, or one whose program says
    /// its signature.
    case unchecked(String)
    /// A keyword nothing has, which binding reported.
    case unknown
  }

  package var syntax: Node
  package var meaning: Meaning
  /// Its line as written where the file's text isn't it: a code instruction's statement,
  /// the line its handler gave.
  package var written: String?
  /// For `RETURN <a node that makes one>`, the keyword of the node it returns.
  package var returned: Keyword?
  /// For `RETURN [--kind=<kind>] <INSTRUCTION> …`, the use of the instruction it returns, as a
  /// node of its own.
  package var returnedUse: Node?
  /// The body context it's written in.
  package var context: BodyContext
  /// Its options as written, each read by its slot where its value is known.
  package var options: [BoundOption]
  /// Its arguments, in order, each read by its slot.
  package var arguments: [BoundArgument]
  /// The form its words were read by, when its keyword is known.
  package var form: KeywordForm?
  /// Its body's nodes, or nil when it opens none.
  package var body: [BoundStatement]?
  /// The bodies of its further branches (`ELSE IF`, `ELSE`), in order.
  package var branches: [[BoundStatement]]
  /// Whether binding found nothing wrong with the node itself (its body aside).
  package var isWellFormed: Bool
}

/// An option as bound.
package struct BoundOption: Sendable {
  package var name: String
  package var value: BoundValue?
  package var location: SourceLocation
  /// Whether its form declares it, rather than taking it for someone else (a command
  /// runner's, an editor's, a signal's field, a module's param).
  package var declared: Bool
}

/// An argument as bound, with the slot it was read into.
package struct BoundArgument: Sendable {
  package var value: BoundValue
  package var slot: SlotDeclaration
  package var location: SourceLocation
}

/// A value as bound: known when written out, or worked out when it's planned.
package enum BoundValue: Sendable {
  /// A word with no `${…}`, read by its slot's kind.
  /// See docs/wrapp/types.md § "A value in a word".
  case literal(JSONValue)
  /// A word reading a value with `${…}`, worked out when planned.
  case word(Word)
  /// An option's value written as an expression (`--buttons=["Try Again", "Quit"]`).
  case expression(Expression)
}

/// A use no handler could check without planning, or without what's still to come
/// (docs/cli/lint.md § "What it checks").
public struct UncheckedUse: Sendable, Hashable, CustomStringConvertible {
  /// The instruction's keyword, as written.
  public var keyword: String
  /// Why it isn't checked.
  public var reason: String
  public var location: SourceLocation

  public init(keyword: String, reason: String, location: SourceLocation) {
    self.keyword = keyword
    self.reason = reason
    self.location = location
  }

  public var description: String { "\(location): \(keyword) isn't checked: \(reason)" }
}
