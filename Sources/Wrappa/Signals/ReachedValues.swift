import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaPlanner
import WrappaSyntax
import WrappaValues

/// Works out, as the build runs, a value known only when reached, with `TaggedValues`, as
/// the launcher does, its problem reported as planning reports one
/// (docs/execution-model.md § "When a value is known").
enum ReachedValues {
  /// A value worked out, its reads given by `resolve`; throws a problem naming what went
  /// wrong, as planning would have.
  static func evaluate(
    _ tagged: JSONValue, at location: SourceLocation, resolve: (String) -> JSONValue?
  ) throws(Problem) -> JSONValue {
    do {
      return try TaggedValues.evaluate(
        tagged, at: location.plan, paths: GivenPaths.full, resolve: resolve)
    } catch {
      throw Problem(error)
    }
  }
}
