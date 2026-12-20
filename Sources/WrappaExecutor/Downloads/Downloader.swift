import Foundation
import Synchronization
import WrappaRuntime
import WrappaCoreInstructions
import WrappaExtensionKit

/// Downloads for a build's steps: `ADD` of an `http` or `https` URL.
/// docs/wrapp/instructions.md § "ADD"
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
  /// How many times a download cut short is resumed or started again.
  package var resumes = 3
  /// The paths and URLs a registered path scheme's handler downloads, not wrappa, by the
  /// path: each writes the file it got at the place it's given. What it gets is then
  /// wrappa's, as a URL's is: checked, and kept in the download cache
  /// (docs/extensions/extension-points.md § "Downloading").
  package var handlers: [String: @Sendable (URL) async throws -> Void] = [:]
  /// Who holds a download's lock while this downloads it, written in the lock's file.
  /// docs/building/caching.md § "The download cache"
  package var holder: LockHolder?
  /// A download's lock another holds, waited for: its checksum and holder, as its file
  /// records it.
  package var onLockWaiting: @Sendable (Checksum, LockHolder?) -> Void = { _, _ in }
  /// The lock waited for is taken.
  package var onLockTaken: @Sendable (Checksum) -> Void = { _ in }
  /// The wait for the lock ended without it: `timed-out` or `cancelled`.
  package var onLockGivenUp: @Sendable (Checksum, String) -> Void = { _, _ in }
  /// A download starts: the first URL it tries.
  package var onStarted: @Sendable (String) -> Void = { _ in }
  /// It ends, however it ends.
  package var onFinished: @Sendable (DownloadReport) -> Void = { _ in }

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

  /// The name a handler's download is given in its temporary folder: the URL's, as an
  /// `ADD` names a download, or `download` when it gives none that can be a file's name
  /// (none at all, `.`, `..`, or one holding `/` once percent-decoded)
  /// (docs/extensions/extension-protocol.md § "`download`: getting a file").
  package static func name(of url: String) -> String {
    RequestURL.name(of: url) ?? "download"
  }

  /// A file named `name` directly in `folder`: refused unless it's one name, which can't
  /// lead out of the folder, so a download is never written anywhere else.
  package static func target(named name: String, in folder: URL) throws -> URL {
    guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
      throw Refusal("\(name) can't be a downloaded file's name")
    }
    let target = folder.appending(path: name)
    guard
      HostPath.normalized(target.deletingLastPathComponent()) == HostPath.normalized(folder)
    else {
      throw Refusal("\(name) can't be a downloaded file's name")
    }
    return target
  }

  /// Downloads a URL into `target` (a file that mustn't exist yet), and returns the
  /// checksum of what it got.
  ///
  /// Pinned, it's looked for in the download cache first (after the providers), then the
  /// URL and each mirror are tried in order, and what one gives is checked and kept in
  /// the cache. Not pinned, it's downloaded each time and never cached, each redirect
  /// checked as a request of its own. When every URL fails, it throws `DownloadFailed`
  /// listing each URL and why. `headers`, a declared download's, are sent with each
  /// request for `url` itself, not its mirrors, but one redirected to another origin
  /// (docs/extensions/extension-protocol.md § "A download's headers").
  @discardableResult
  package func download(
    _ url: String, checksum: Checksum?, mirrors: [String], to target: URL, scratch: URL,
    headers: [String: String] = [:]
  ) async throws -> Checksum {
    // docs/swift-api.md § "Every start has its finish" - a download that starts ends,
    // succeeded, failed or cancelled.
    let started = Date()
    onStarted(url)
    let tried = TriedURL(url)
    do {
      let (got, fromCache) = try await obtain(
        url, checksum: checksum, mirrors: mirrors, to: target, scratch: scratch,
        headers: headers, tried: tried)
      let size = (try? target.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey]))
        .flatMap { $0.isDirectory == true ? nil : $0.fileSize }
      onFinished(
        DownloadReport(
          url: tried.url, outcome: .succeeded, size: size.map(Int64.init),
          duration: Date().timeIntervalSince(started), fromCache: fromCache))
      return got
    } catch let failed as DownloadFailed {
      onFinished(
        DownloadReport(
          url: failed.failures.last?.url ?? tried.url, outcome: .failed,
          duration: Date().timeIntervalSince(started), fromCache: false, error: failed))
      throw failed
    } catch {
      onFinished(
        DownloadReport(
          url: tried.url, outcome: error is CancellationError ? .cancelled : .failed,
          duration: Date().timeIntervalSince(started), fromCache: false, error: error))
      throw error
    }
  }

  /// What `download` does, and whether the file came from the download cache (or a
  /// provider).
  private func obtain(
    _ url: String, checksum: Checksum?, mirrors: [String], to target: URL, scratch: URL,
    headers: [String: String], tried: TriedURL
  ) async throws -> (Checksum, fromCache: Bool) {
    let manager = FileManager.default
    try manager.createDirectory(
      at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let checksum else {
      let partial = target.deletingLastPathComponent()
        .appending(path: ".partial-\(UUID().uuidString)")
      do {
        try await fetch(url, into: partial, pinned: false, headers: headers)
      } catch let failure as FetchFailure {
        try? manager.removeItem(at: partial)
        throw DownloadFailed(failures: [.init(url: url, reason: failure.reason)])
      }
      try manager.moveItem(at: partial, to: target)
      // docs/extensions/extension-points.md § "Downloading" - a handler's download may be
      // a folder, checked by its folder checksum.
      if Self.isFolder(target) { return (try NAR.checksum(of: target), false) }
      chmod(target.path(percentEncoded: false), 0o644)
      return (try Checksum.ofFile(target), false)
    }
    if let file = try await cached(checksum, scratch: scratch) {
      try place(file, at: target)
      return (checksum, true)
    }
    guard let root = cache.writableRoot(for: checksum) else {
      throw CacheError("no download cache folder can be written")
    }
    let held = try await lock(checksum, in: root)
    defer { withExtendedLifetime(held) {} }
    // Another build may have put it there while this one waited for the lock.
    if let file = try cache.find(checksum, scratch: scratch) {
      try place(file, at: target)
      return (checksum, true)
    }
    var failures: [DownloadFailed.Failure] = []
    for candidate in [url] + mirrors {
      tried.url = candidate
      let partial = cache.partial(checksum, in: root)
      do {
        try await fetch(
          candidate, into: partial, pinned: true, headers: candidate == url ? headers : [:])
        // docs/extensions/extension-points.md § "Downloading" - a folder a handler
        // downloaded is checked by its folder checksum, as ADD checks one, and isn't kept
        // in the download cache, which holds files: it's got again each time.
        if Self.isFolder(partial) {
          let got = try NAR.checksum(of: partial)
          guard got == checksum else {
            try? manager.removeItem(at: partial)
            failures.append(
              .init(
                url: candidate,
                reason: "it doesn't match the checksum: it's \(got), not \(checksum)",
                answered: "it doesn't match the checksum \(checksum)"))
            continue
          }
          try manager.moveItem(at: partial, to: target)
          return (checksum, false)
        }
        let got = try Checksum.ofFile(partial)
        guard got == checksum else {
          try? manager.removeItem(at: partial)
          failures.append(
            .init(
              url: candidate, reason: "it doesn't match the checksum: it's \(got), not \(checksum)",
              answered: "it doesn't match the checksum \(checksum)"))
          continue
        }
        if let file = try cache.put(partial, as: checksum, in: root) {
          try place(file, at: target)
        } else {
          // One appeared meanwhile: it's kept, and this build uses the copy it checked.
          defer { try? manager.removeItem(at: partial) }
          try place(partial, at: target)
        }
        return (checksum, false)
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

  /// A hash's lock, its wait reported: waiting, then taken or given up.
  /// docs/swift-api.md § "Locks"
  private func lock(_ checksum: Checksum, in root: URL) async throws -> HeldLock {
    let waited = Mutex(false)
    let onLockWaiting = self.onLockWaiting
    do {
      let held = try await cache.lock(checksum, in: root, holder: holder) { holder in
        waited.withLock { $0 = true }
        onLockWaiting(checksum, holder)
      }
      if waited.withLock({ $0 }) { onLockTaken(checksum) }
      return held
    } catch {
      if waited.withLock({ $0 }) {
        onLockGivenUp(checksum, error is CancellationError ? "cancelled" : "timed-out")
      }
      throw error
    }
  }

  /// Whether what's at a path is a folder, its own (not a link to one).
  static func isFolder(_ url: URL) -> Bool {
    let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    return values?.isDirectory == true && values?.isSymbolicLink != true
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
  ///
  /// A resume asks for the same file with `If-Range` (its strong ETag, or its
  /// Last-Modified) and takes a 206 only when its `Content-Range` starts where the file
  /// ended; anything else starts again. Unpinned, it's resumed only where the server
  /// named the file so, as no checksum would catch two files spliced together.
  func fetch(_ url: String, into file: URL, pinned: Bool, headers: [String: String] = [:])
    async throws
  {
    if let handler = handlers[url] {
      // docs/extensions/extension-points.md § "Downloading" - a handler's failure is the
      // download's, with its text.
      do {
        try await handler(file)
      } catch let cancelled as CancellationError {
        throw cancelled
      } catch {
        throw FetchFailure(reason: "\(error)")
      }
      return
    }
    guard let parsed = URL(string: url), let host = parsed.host?.lowercased() else {
      throw FetchFailure(reason: "it isn't a URL")
    }
    try await HostQueue.shared.run(host) {
      var waited = 0
      var resumed = 0
      var offset: Int64 = 0
      // From the response that began the file: whether it can be resumed, and as what.
      var resumable = false
      var validator: String?
      FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: nil)
      while true {
        try Task.checkCancellation()
        let outcome = try await Transfer.run(
          parsed, into: file, from: offset, validator: offset > 0 ? validator : nil,
          pinned: pinned, access: access, userAgent: userAgent, headers: headers,
          onProgress: onProgress)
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
        case .interrupted(let received, let began, let reason):
          if let began {
            resumable = began.resumable
            validator = began.validator
          }
          guard resumed < resumes else { throw FetchFailure(reason: reason) }
          resumed += 1
          // docs/building/caching.md § "The download cache" - resumed where the server allows it
          // (and, unpinned, names the file); otherwise, or when nothing had arrived, it
          // starts again.
          offset = resumable && (pinned || validator != nil) ? received : 0
        case .restart(let reason):
          guard resumed < resumes else { throw FetchFailure(reason: reason) }
          resumed += 1
          offset = 0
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
    /// Its reason as a handler is told it, where that's less: a checksum's mismatch
    /// without the hash found.
    package var answered: String?

    package init(url: String, reason: String, answered: String? = nil) {
      (self.url, self.reason, self.answered) = (url, reason, answered)
    }
  }

  package var failures: [Failure]

  package var description: String {
    "the download failed: "
      + failures.map { "\($0.url): \($0.reason)" }.joined(separator: "; ")
  }
}

extension DownloadFailed: AnsweredToHandler {
  package var forHandler: String {
    "the download failed: "
      + failures.map { "\($0.url): \($0.answered ?? $0.reason)" }.joined(separator: "; ")
  }
}

/// How a download ended, for its `download-finished` (docs/swift-api.md § "The builder's
/// events").
package struct DownloadReport: Sendable {
  package enum Outcome: String, Sendable {
    case succeeded, failed, cancelled
  }

  /// The URL that served it, or, when it failed, the last tried.
  package var url: String
  package var outcome: Outcome
  /// Its size in bytes, when it succeeded and is a file.
  package var size: Int64?
  package var duration: Double
  /// Whether it came from the download cache, or a provider.
  package var fromCache: Bool
  package var error: (any Error)?

  package init(
    url: String, outcome: Outcome, size: Int64? = nil, duration: Double, fromCache: Bool,
    error: (any Error)? = nil
  ) {
    self.url = url
    self.outcome = outcome
    self.size = size
    self.duration = duration
    self.fromCache = fromCache
    self.error = error
  }
}

/// The URL a download is trying now.
final class TriedURL: @unchecked Sendable {
  private let lock = NSLock()
  private var current: String

  init(_ url: String) { current = url }

  var url: String {
    get { lock.withLock { current } }
    set { lock.withLock { current = newValue } }
  }
}
