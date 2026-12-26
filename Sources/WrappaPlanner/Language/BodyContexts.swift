import WrappaExtensionKit

/// A kind of body: what may be written in it, and what each node there is.
///
/// See docs/wrapp/blocks-and-scope.md § "Body contexts".
package enum BodyContext: String, Sendable, CaseIterable {
  case topLevel = "the top level"
  case stage = "a stage"
  /// A `REGISTER` block's body (any extension point's but `KIND`).
  case handler = "a REGISTER block"
  /// An `ON`'s body in the top level, a stage or a handler: `TRIGGER`s, and `IF`s around them.
  case buildOn = "a build's ON body"
  /// `ON BUILD END`'s body.
  case buildEnd = "ON BUILD END's body"
  /// A `LAUNCH` block's body.
  case launch = "a LAUNCH block"
  /// An `ON`'s body in a launch.
  case launchOn = "a launch's ON body"
  /// A `SIGNAL` block: its `PARAM`s, one `ON` naming its watcher, then `FIELD`s.
  case signal = "a SIGNAL block"
  /// A `REGISTER KIND` block: `FIELD`s.
  case kind = "a REGISTER KIND block"

  /// The body contexts a build's steps are written in (docs/wrapp/blocks-and-scope.md
  /// § "Body contexts" - a handler holds what a stage holds).
  package static let build: Set<BodyContext> = [.topLevel, .stage, .handler]
  /// The body contexts a launch's steps are written in.
  package static let launches: Set<BodyContext> = [.launch, .launchOn]
  /// Where an instruction that does work in a build can be: what a stage holds, and a
  /// build's end, which holds what a stage does but declarations, `APP`, `LAUNCH` and `ON`.
  package static let buildSteps: Set<BodyContext> = build.union([.buildEnd])
  /// Where a declaration a launch may make too (`CONST`, `STATE`, `SIGNAL`) can be.
  package static let declarations: Set<BodyContext> = build.union(launches)

  /// The body contexts a code instruction's `used-in` expands to
  /// (docs/wrapp/blocks-and-scope.md § "Body contexts" - `build` to the top level, a stage,
  /// a handler and a build's end, `launch` to a launch and its `ON` bodies).
  package static func of(_ uses: Set<Use>) -> Set<BodyContext> {
    var contexts: Set<BodyContext> = []
    if uses.contains(.build) { contexts.formUnion(buildSteps) }
    if uses.contains(.launch) { contexts.formUnion(launches) }
    return contexts
  }

  /// Whether a body of this context runs in a launch, where values are known when reached.
  package var isLaunch: Bool { Self.launches.contains(self) }
}

/// The plain blocks, whose bodies are the context around them, narrowed
/// (docs/wrapp/blocks-and-scope.md § "Plain blocks").
package enum PlainBlock: String, Sendable {
  case ifBlock = "IF"
  case forLoop = "FOR"
  case repeatLoop = "REPEAT"
  case whileLoop = "WHILE"
  case tryBlock = "TRY"
  case layerHint = "LAYER-HINT"

  /// Whether a `REGISTER` or `USE` may not be in it, so what a keyword means never
  /// depends on a value (docs/wrapp/blocks-and-scope.md § "Scope blocks").
  package var isControl: Bool { self != .layerHint }
  /// Whether it runs its body again, so its body may declare nothing, and `BREAK` leaves it.
  package var isLoop: Bool { [.forLoop, .repeatLoop, .whileLoop].contains(self) }
}

/// What a block's body is.
package enum BodyRule: Sendable {
  /// The line opens no body.
  case none
  /// A plain block: the context around it.
  case plain(PlainBlock)
  /// A body of its own context: a stage, a handler, a launch, a signal, a kind, a build's end.
  case context(BodyContext)
  /// An `ON`'s: a launch's `ON` body in a launch, a build's elsewhere.
  case on
}
