import Foundation
import Synchronization
import WrappaCoreInstructions
import WrappaExtensionKit

/// The programs a plan's steps use, as found on the search path, and the `PATH` each
/// step is given, kept for the length of one plan: the same names, search path and
/// allowed paths find the same programs, so a plan of many steps (custom instructions
/// using each other many times over) looks each up once rather than reading the disk
/// for every step (docs/isolation.md § "How one is resolved").
final class ProgramLookups: Sendable {
  struct Key: Hashable, Sendable {
    let names: [String]
    let searchPath: [String]
    let access: Access
  }

  struct Found: Sendable {
    let programs: [ResolvedProgram]
    let path: [String]
  }

  private let found = Mutex<[Key: Found]>([:])

  /// What was found for a key, if it has been looked up in this plan.
  func lookup(_ key: Key) -> Found? {
    found.withLock { $0[key] }
  }

  /// Keeps what was found; a lookup that failed isn't kept, so it fails again where it's
  /// next used, naming that step.
  func keep(_ result: Found, for key: Key) {
    found.withLock { $0[key] = result }
  }
}
