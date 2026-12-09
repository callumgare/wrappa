import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// Downloads for a build's steps: `ADD` of an `http` or `https` URL.
/// docs/wrappfile/instructions.md § "ADD"
/// docs/building/caching.md § "The download cache"
/// docs/isolation.md § "Requests wrappa makes"
package struct Downloader: Sendable {
  package var cache: DownloadCache
  /// Asked first for a pinned file, by its checksum (docs/swift-api.md § "Configuring").
  package var providers: [@Sendable (Checksum) async throws -> URL?]
  /// What a request that isn't pinned must be allowed by, its redirects too.
  package var access: Access
  /// The `User-Agent` sent, naming wrappa.
  package var userAgent: String
  /// A download going on: its URL, the bytes received and the total, if the server says.
  package var onProgress: @Sendable (String, Int64, Int64?) -> Void
  /// Something worth knowing that isn't an error.
  package var onWarning: @Sendable (String) -> Void
  /// How many times a 429 or 503 is waited on before the next URL is tried.
  package var waits = 3
  /// How many times a download cut short is resumed.
  package var resumes = 3

  package init(
    cache: DownloadCache, providers: [@Sendable (Checksum) async throws -> URL?] = [],
    access: Access, userAgent: String,
    onProgress: @escaping @Sendable (String, Int64, Int64?) -> Void = { _, _, _ in },
    onWarning: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.cache = cache
    self.providers = providers
    self.access = access
    self.userAgent = userAgent
    self.onProgress = onProgress
    self.onWarning = onWarning
  }

  /// Downloads a URL into `target` (a file that mustn't exist yet), and returns the
  /// checksum of what it got.
  ///
  /// Pinned, it's looked for in the download cache first (after the providers), then the
  /// URL and each mirror are tried in order, and what one gives is checked and kept in
  /// the cache. Not pinned, it's downloaded each time and never cached, each redirect
  /// checked as a request of its own. When every URL fails, it throws `DownloadFailed`
  /// listing each URL and why.
  @discardableResult
  package func download(
    _ url: String, checksum: Checksum?, mirrors: [String], to target: URL, scratch: URL
  ) async throws -> Checksum {
    let manager = FileManager.default
    try manager.createDirectory(
      at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let checksum else {
      let partial = target.deletingLastPathComponent()
        .appending(path: ".partial-\(UUID().uuidString)")
      do {
        try await fetch(url, into: partial, pinned: false)
      } catch let failure as FetchFailure {
        try? manager.removeItem(at: partial)
        throw DownloadFailed(failures: [.init(url: url, reason: failure.reason)])
      }
      try manager.moveItem(at: partial, to: target)
      chmod(target.path(percentEncoded: false), 0o644)
      return try Checksum.ofFile(target)
    }
    if let file = try await cached(checksum, scratch: scratch) {
      try place(file, at: target)
      return checksum
    }
    guard let root = cache.writableRoot(for: checksum) else {
      throw CacheError("no download cache folder can be written")
    }
    let held = try await cache.lock(checksum, in: root)
    defer { withExtendedLifetime(held) {} }
    // Another build may have put it there while this one waited for the lock.
    if let file = try cache.find(checksum, scratch: scratch) {
      try place(file, at: target)
      return checksum
    }
    var failures: [DownloadFailed.Failure] = []
    for candidate in [url] + mirrors {
      let partial = cache.partial(checksum, in: root)
      do {
        try await fetch(candidate, into: partial, pinned: true)
        let got = try Checksum.ofFile(partial)
        guard got == checksum else {
          try? manager.removeItem(at: partial)
          failures.append(
            .init(
              url: candidate, reason: "it doesn't match the checksum: it's \(got), not \(checksum)")
          )
          continue
        }
        let file = try cache.put(partial, as: checksum, in: root)
        try place(file, at: target)
        return checksum
      } catch let failure as FetchFailure {
        try? manager.removeItem(at: partial)
        failures.append(.init(url: candidate, reason: failure.reason))
      } catch {
        try? manager.removeItem(at: partial)
        throw error
      }
    }
    throw DownloadFailed(failures: failures)
  }

  /// A file a provider gives that matches, or one in the cache.
  private func cached(_ checksum: Checksum, scratch: URL) async throws -> URL? {
    for provider in providers {
      guard let file = try await provider(checksum) else { continue }
      if (try? Checksum.ofFile(file)) == checksum { return file }
      onWarning(
        "the download provider's \(file.path(percentEncoded: false)) doesn't match \(checksum): it's passed over"
      )
    }
    return try cache.find(checksum, scratch: scratch)
  }

  /// Puts a copy of a file at the target (a clone on APFS), mode 644.
  private func place(_ file: URL, at target: URL) throws {
    try FileManager.default.copyItem(at: file, to: target)
    chmod(target.path(percentEncoded: false), 0o644)
  }

  /// Fetches one URL into a file, waiting on a 429 or 503 as `Retry-After` says and
  /// resuming with `Range` where the connection breaks. Throws `FetchFailure` saying why
  /// it failed.
  func fetch(_ url: String, into file: URL, pinned: Bool) async throws {
    guard let parsed = URL(string: url), let host = parsed.host?.lowercased() else {
      throw FetchFailure(reason: "it isn't a URL")
    }
    try await HostQueue.shared.run(host) {
      var waited = 0
      var resumed = 0
      var offset: Int64 = 0
      FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: nil)
      while true {
        try Task.checkCancellation()
        let outcome = try await Transfer.run(
          parsed, into: file, from: offset, pinned: pinned, access: access,
          userAgent: userAgent, onProgress: onProgress)
        switch outcome {
        case .finished:
          return
        case .status(let status, let retryAfter) where status == 429 || status == 503:
          guard waited < waits else {
            throw FetchFailure(reason: "HTTP \(status), still after waiting \(waits) times")
          }
          waited += 1
          offset = 0
          try await Task.sleep(for: .seconds(retryAfter ?? 1))
        case .status(let status, _):
          throw FetchFailure(reason: "HTTP \(status)")
        case .redirectRefused(let to):
          throw FetchFailure(
            reason:
              "it redirected to \(to), which isn't allowed: allow it (--allow-net-req), or pin the download with --checksum"
          )
        case .interrupted(let received, let resumable, let reason):
          guard resumable, received > 0, resumed < resumes else {
            throw FetchFailure(reason: reason)
          }
          resumed += 1
          offset = received
        }
      }
    }
  }
}

/// One URL failed, and why.
struct FetchFailure: Error {
  var reason: String
}

/// Every URL of a download failed (docs/swift-api.md § "Failing" - `download-failed`).
package struct DownloadFailed: Error, Sendable, CustomStringConvertible {
  package struct Failure: Sendable, Hashable {
    package var url: String
    package var reason: String
  }

  package var failures: [Failure]

  package var description: String {
    "the download failed: "
      + failures.map { "\($0.url): \($0.reason)" }.joined(separator: "; ")
  }
}

/// One HTTP request, its body written to a file as it comes.
final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  enum Outcome {
    case finished
    case status(Int, retryAfter: Double?)
    case redirectRefused(String)
    case interrupted(received: Int64, resumable: Bool, reason: String)
  }

  private let lock = NSLock()
  private let url: URL
  private let file: URL
  private let offset: Int64
  private let pinned: Bool
  private let access: Access
  private let onProgress: @Sendable (String, Int64, Int64?) -> Void
  private var handle: FileHandle?
  private var received: Int64 = 0
  private var total: Int64?
  private var resumable = false
  private var outcome: Outcome?
  private var refused: String?
  private var lastProgress = Date.distantPast
  private var continuation: CheckedContinuation<Outcome, Never>?

  private init(
    url: URL, file: URL, offset: Int64, pinned: Bool, access: Access,
    onProgress: @escaping @Sendable (String, Int64, Int64?) -> Void
  ) {
    self.url = url
    self.file = file
    self.offset = offset
    self.pinned = pinned
    self.access = access
    self.onProgress = onProgress
  }

  static func run(
    _ url: URL, into file: URL, from offset: Int64, pinned: Bool, access: Access,
    userAgent: String, onProgress: @escaping @Sendable (String, Int64, Int64?) -> Void
  ) async throws -> Outcome {
    let transfer = Transfer(
      url: url, file: file, offset: offset, pinned: pinned, access: access,
      onProgress: onProgress)
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    configuration.httpShouldSetCookies = false
    configuration.timeoutIntervalForRequest = 60
    let session = URLSession(configuration: configuration, delegate: transfer, delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    var request = URLRequest(url: url)
    request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
    if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
    let task = session.dataTask(with: request)
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        transfer.lock.withLock { transfer.continuation = continuation }
        task.resume()
      }
    } onCancel: {
      task.cancel()
    }
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    // docs/isolation.md § "When it's checked" - a redirect is a request of its own, unless
    // the download is pinned, when the checksum alone decides.
    let to = request.url?.absoluteString ?? ""
    if pinned || access.allowsRequest(to) {
      completionHandler(request)
    } else {
      lock.withLock { refused = to }
      completionHandler(nil)
    }
  }

  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
  ) {
    let http = response as? HTTPURLResponse
    let status = http?.statusCode ?? 0
    let disposition: URLSession.ResponseDisposition = lock.withLock {
      if let refused {
        outcome = .redirectRefused(refused)
        return .cancel
      }
      guard (200..<300).contains(status) else {
        let retryAfter = http?.value(forHTTPHeaderField: "Retry-After").flatMap(Self.seconds)
        outcome = .status(status, retryAfter: retryAfter)
        return .cancel
      }
      resumable = http?.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() == "bytes"
      // A 206 goes on from where it was; a 200 starts again.
      let start: Int64 = status == 206 && offset > 0 ? offset : 0
      received = start
      let length = response.expectedContentLength
      total = length >= 0 ? start + length : nil
      do {
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(start))
        try handle.seekToEnd()
        self.handle = handle
        return .allow
      } catch {
        outcome = .interrupted(received: 0, resumable: false, reason: "\(error)")
        return .cancel
      }
    }
    completionHandler(disposition)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    var progress: (Int64, Int64?)?
    lock.withLock {
      do {
        try handle?.write(contentsOf: data)
        received += Int64(data.count)
      } catch {
        outcome = .interrupted(received: received, resumable: false, reason: "\(error)")
        dataTask.cancel()
      }
      // At most once a second (docs/wrappfile/states-and-signals.md § "The builder's events").
      if Date().timeIntervalSince(lastProgress) >= 1 {
        lastProgress = Date()
        progress = (received, total)
      }
    }
    if let progress { onProgress(url.absoluteString, progress.0, progress.1) }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    let (continuation, outcome): (CheckedContinuation<Outcome, Never>?, Outcome) = lock.withLock {
      try? handle?.close()
      handle = nil
      let result: Outcome
      if let outcome = self.outcome {
        result = outcome
      } else if let refused {
        result = .redirectRefused(refused)
      } else if let error {
        result = .interrupted(
          received: received, resumable: resumable, reason: error.localizedDescription)
      } else if let total, received < total {
        result = .interrupted(
          received: received, resumable: resumable,
          reason: "the connection ended after \(received) of \(total) bytes")
      } else {
        result = .finished
      }
      let continuation = self.continuation
      self.continuation = nil
      return (continuation, result)
    }
    continuation?.resume(returning: outcome)
  }

  /// `Retry-After` as seconds: a number of them, or an HTTP date. At most 10 minutes.
  static func seconds(_ value: String) -> Double? {
    let trimmed = value.trimmingCharacters(in: .whitespaces)
    if let seconds = Double(trimmed) { return min(max(seconds, 0), 600) }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "GMT")
    formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
    guard let date = formatter.date(from: trimmed) else { return nil }
    return min(max(date.timeIntervalSinceNow, 0), 600)
  }
}
