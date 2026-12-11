import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit

// A plan's handler as a launch runs it: the app's copy of a program, or a core module's
// handlers, compiled into the launcher, at the revision the app was built with
// (docs/extensions/executable-handlers.md § "In a launch").
extension LaunchSession {
  /// The handler `handler` names: nil when it names none. A core module's the launcher
  /// doesn't have, or has at another revision than the app was built with, fails the
  /// step, naming the module, its folder and both revisions.
  func launchHandler(_ handler: JSONValue?, at node: LaunchNode) throws(LaunchFailure)
    -> HandlerImplementation?
  {
    switch launchHandler(handler) {
    case .success(let implementation): return implementation
    case .failure(let unusable): throw failure(node, unusable.description)
    }
  }

  /// The handler `handler` names, or why the launcher can't run it.
  func launchHandler(_ handler: JSONValue?) -> Result<HandlerImplementation?, ExecuteFailed> {
    guard let handler, handler != .null else { return .success(nil) }
    if let module = handler["core"]?.stringValue {
      let path = handler["path"]?.stringValue ?? CoreModuleText.handlersPath
      let revision = handler["revision"]?.stringValue ?? ""
      guard let set = settings.coreHandlers.set(module: module, path: path) else {
        return .failure(
          ExecuteFailed(
            "its handler is \(path) of the core module \(module), at revision \(revision), "
              + "and this app's launcher has no core module \(module): rebuild the app"))
      }
      guard set.revision == revision else {
        return .failure(
          ExecuteFailed(
            "its handler is \(path) of the core module \(module), at revision \(revision) as "
              + "the app was built, and this app's launcher has it at revision "
              + "\(set.revision): rebuild the app"))
      }
      return .success(.core(set))
    }
    guard let program = handler["program"]?.stringValue else { return .success(nil) }
    return .success(.executable(settings.app.contents.appending(path: program)))
  }
}
