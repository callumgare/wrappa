import Foundation
import WrappaExtensionKit

/// One HTTP request, its body written to a file as it comes.
final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  /// What a response that began a file (a 200) said of it.
  struct Began {
    /// It sent `Accept-Ranges: bytes`.
    var resumable: Bool
    /// Its strong ETag, or its Last-Modified: what `If-Range` sends.
    var validator: String?
  }

  enum Outcome {
    case finished
    case status(Int, retryAfter: Double?)
    case redirectRefused(String)
    /// Cut short; `began` when this response began the file again.
    case interrupted(received: Int64, began: Began?, reason: String)
    /// A 206 for some other part of the file: it's fetched again from the start.
    case restart(reason: String)
  }

  private let lock = NSLock()
  private let url: URL
  private let file: URL
  private let offset: Int64
  private let validator: String?
  private let pinned: Bool
  private let access: Access
  /// A declared download's own, sent only to its URL's origin.
  private let headers: [String: String]
  private let onProgress: @Sendable (String, Int64, Int64?) -> Void
  private var handle: FileHandle?
  private var received: Int64 = 0
  private var total: Int64?
  private var began: Began?
  private var outcome: Outcome?
  private var refused: String?
  private var lastProgress = Date.distantPast
  private var continuation: CheckedContinuation<Outcome, Never>?

  private init(
    url: URL, file: URL, offset: Int64, validator: String?, pinned: Bool, access: Access,
    headers: [String: String], onProgress: @escaping @Sendable (String, Int64, Int64?) -> Void
  ) {
    self.url = url
    self.file = file
    self.offset = offset
    self.validator = validator
    self.pinned = pinned
    self.access = access
    self.headers = headers
    self.onProgress = onProgress
  }

  static func run(
    _ url: URL, into file: URL, from offset: Int64, validator: String?, pinned: Bool,
    access: Access, userAgent: String, headers: [String: String] = [:],
    onProgress: @escaping @Sendable (String, Int64, Int64?) -> Void
  ) async throws -> Outcome {
    // docs/extensions/extension-protocol.md § "A download's headers" - a header wrappa
    // sets itself stays wrappa's.
    let headers = headers.filter { !ownHeaders.contains($0.key.lowercased()) }
    let transfer = Transfer(
      url: url, file: file, offset: offset, validator: validator, pinned: pinned,
      access: access, headers: headers, onProgress: onProgress)
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    configuration.httpShouldSetCookies = false
    configuration.timeoutIntervalForRequest = 60
    let session = URLSession(configuration: configuration, delegate: transfer, delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    var request = URLRequest(url: url)
    for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
    request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
    // The bytes as the server stores them: URLSession would otherwise decode a gzip
    // response, and offsets and checksums would be of something else.
    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    if offset > 0 {
      request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range")
      if let validator { request.setValue(validator, forHTTPHeaderField: "If-Range") }
    }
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
      // docs/extensions/extension-protocol.md § "A download's headers" - they go only to
      // the URL's own origin: a redirect elsewhere is followed without them.
      var request = request
      let sameOrigin = request.url.map { Self.origin(of: $0) == Self.origin(of: url) } ?? false
      for (name, value) in headers {
        request.setValue(sameOrigin ? value : nil, forHTTPHeaderField: name)
      }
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
      // A 206 goes on from where it was, if it starts there; a 200 starts again.
      let start: Int64
      if status == 206 {
        let range = http?.value(forHTTPHeaderField: "Content-Range")
        guard offset > 0, range.flatMap(Self.rangeStart) == offset else {
          outcome = .restart(
            reason:
              "the server sent part of the file from elsewhere than byte \(offset) (Content-Range: \(range ?? "none"))"
          )
          return .cancel
        }
        start = offset
      } else {
        start = 0
        began = Began(
          resumable: http?.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() == "bytes",
          validator: http.flatMap(Self.validator))
      }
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
        outcome = .interrupted(
          received: 0, began: Began(resumable: false), reason: "\(error)")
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
        outcome = .interrupted(
          received: received, began: Began(resumable: false), reason: "\(error)")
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
          received: received, began: began, reason: error.localizedDescription)
      } else if let total, received < total {
        result = .interrupted(
          received: received, began: began,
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

  /// The headers wrappa sets itself, by their names lower-cased.
  static let ownHeaders: Set<String> = ["user-agent", "accept-encoding", "range", "if-range"]

  /// A URL's origin: its scheme and host, lower-cased, and its port, the scheme's own
  /// when it gives none.
  static func origin(of url: URL) -> String {
    let scheme = url.scheme?.lowercased() ?? ""
    let port = url.port ?? (scheme == "https" ? 443 : scheme == "http" ? 80 : -1)
    return "\(scheme)://\(url.host?.lowercased() ?? ""):\(port)"
  }

  /// Where a `Content-Range` (`bytes <first>-<last>/<length>`) starts.
  static func rangeStart(_ value: String) -> Int64? {
    let trimmed = value.trimmingCharacters(in: .whitespaces)
    guard trimmed.lowercased().hasPrefix("bytes ") else { return nil }
    let range = trimmed.dropFirst("bytes ".count)
    guard let dash = range.firstIndex(of: "-") else { return nil }
    return Int64(range[..<dash].trimmingCharacters(in: .whitespaces))
  }

  /// What names a response's file for `If-Range`: a strong ETag (a weak one can't be
  /// used), or else its Last-Modified.
  static func validator(_ response: HTTPURLResponse) -> String? {
    if let tag = response.value(forHTTPHeaderField: "ETag"), !tag.hasPrefix("W/"), !tag.isEmpty {
      return tag
    }
    return response.value(forHTTPHeaderField: "Last-Modified")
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
