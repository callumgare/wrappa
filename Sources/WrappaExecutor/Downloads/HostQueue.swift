import Foundation

/// One download at a time from each site, in each process using wrappa
/// (docs/building/what-builds-keep.md § "The download cache" - downloading is polite). Two builds
/// run by two processes may each have one.
package actor HostQueue {
  package static let shared = HostQueue()

  private var busy: Set<String> = []
  private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]

  /// Runs `body` once no other download from the host is running.
  package func run<T: Sendable>(_ host: String, _ body: @Sendable () async throws -> T)
    async throws -> T
  {
    await take(host)
    defer { give(host) }
    return try await body()
  }

  private func take(_ host: String) async {
    if !busy.contains(host) {
      busy.insert(host)
      return
    }
    await withCheckedContinuation { waiting[host, default: []].append($0) }
  }

  private func give(_ host: String) {
    if var queue = waiting[host], !queue.isEmpty {
      let next = queue.removeFirst()
      waiting[host] = queue
      next.resume()  // the host stays busy, now the next one's
    } else {
      busy.remove(host)
    }
  }
}
