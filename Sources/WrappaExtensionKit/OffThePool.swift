import Foundation

/// Runs work that waits, on a program (`hdiutil`, `tar`), a lock or a pause, on a thread
/// of its own, so it doesn't hold one of the few threads every task shares: a build's
/// steps and watchers, and a launch's, run on those. For synchronous code an async caller
/// reaches, such as `DiskImages` and `WineKit`, which stand alone and wait as they must.
@discardableResult
package func offThePool<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws
  -> T
{
  try await withCheckedThrowingContinuation { continuation in
    Thread.detachNewThread { continuation.resume(with: Result { try work() }) }
  }
}
