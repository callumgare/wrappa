import Foundation
import Network

/// A local HTTP/1.1 server for fixture cases that download, so no test reaches the
/// internet: Network.framework's `NWListener` on 127.0.0.1, on a port of its own.
///
/// It serves a folder's `server/<percent-decoded path>`, with `Range` (`bytes=<n>-`) and
/// `If-Range` against the ETag it sends (`"<length>"`), and
/// scripted routes: each request to a route's path takes the next response in its list,
/// the last repeating. Every request is logged, in order.
public final class FixtureHTTPServer: @unchecked Sendable {
  /// A scripted response.
  public struct Response: Sendable {
    public var status: Int = 200
    public var retryAfter: String?
    /// A file to send, its path from the served folder.
    public var file: String?
    public var body: String?
    public var location: String?
    /// Sends only this many bytes of the body, though its length says more, then closes
    /// the connection: a download cut short.
    public var truncateAfter: Int?
    /// Whether a file is sent with an ETag, which a resume's `If-Range` names.
    public var sendsETag = true
    /// Answers a `Range` with a 206 of the whole file, from byte 0: a server sending some
    /// other part of the file than was asked for.
    public var wrongRange = false

    public init(
      status: Int = 200, retryAfter: String? = nil, file: String? = nil, body: String? = nil,
      location: String? = nil, truncateAfter: Int? = nil, sendsETag: Bool = true,
      wrongRange: Bool = false
    ) {
      self.sendsETag = sendsETag
      self.wrongRange = wrongRange
      self.status = status
      self.retryAfter = retryAfter
      self.file = file
      self.body = body
      self.location = location
      self.truncateAfter = truncateAfter
    }

    /// A response as a case's `case.json` writes one.
    public init(json: JSONValue) {
      guard case .object(let fields) = json else { return }
      if case .number(let status)? = fields["status"] { self.status = Int(status) }
      switch fields["retry-after"] {
      case .number(let seconds)?: retryAfter = String(Int(seconds))
      case .string(let text)?: retryAfter = text
      default: break
      }
      if case .string(let file)? = fields["file"] { self.file = file }
      if case .string(let body)? = fields["body"] { self.body = body }
      if case .string(let location)? = fields["location"] { self.location = location }
      if case .number(let count)? = fields["truncate-after"] { truncateAfter = Int(count) }
    }
  }

  /// One request, as `requests.json` lists it.
  public struct Request: Sendable, Equatable {
    public var method: String
    public var path: String
    /// By their names, lower-cased.
    public var headers: [String: String]

    /// As `requests.json` lists it: `{"method", "path", "headers"}`, the headers' names
    /// lower-cased.
    public var json: JSONValue {
      .object([
        "method": .string(method), "path": .string(path),
        "headers": .object(headers.mapValues(JSONValue.string)),
      ])
    }
  }

  private let listener: NWListener
  private let queue = DispatchQueue(label: "wrappa.fixture-http")
  private let lock = NSLock()
  private let folder: URL
  private var routes: [String: [Response]] = [:]
  private var served: [String: Int] = [:]
  private var log: [Request] = []
  /// `http://127.0.0.1:<port>`.
  public private(set) var origin = ""
  /// The same server as another origin, `http://localhost:<port>`, for a redirect that
  /// leaves the first.
  public private(set) var localhostOrigin = ""

  /// Starts serving a folder.
  public init(serving folder: URL) async throws {
    self.folder = folder
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
    listener = try NWListener(using: parameters)
    listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
    let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
      let once = RunOnce()
      listener.stateUpdateHandler = { [listener] state in
        switch state {
        case .ready:
          once.run { continuation.resume(returning: listener.port?.rawValue ?? 0) }
        case .failed(let error):
          once.run { continuation.resume(throwing: error) }
        default: break
        }
      }
      listener.start(queue: queue)
    }
    origin = "http://127.0.0.1:\(port)"
    localhostOrigin = "http://localhost:\(port)"
  }

  deinit {
    listener.cancel()
  }

  public func stop() {
    listener.cancel()
  }

  /// Scripts the responses to paths.
  public func setRoutes(_ routes: [String: [Response]]) {
    lock.withLock { self.routes = routes }
  }

  /// Every request so far, in order.
  public var requests: [Request] { lock.withLock { log } }

  private func accept(_ connection: NWConnection) {
    connection.start(queue: queue)
    receive(connection, buffer: Data())
  }

  private func receive(_ connection: NWConnection, buffer: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) {
      [weak self] data, _, complete, error in
      guard let self else { return }
      var buffer = buffer
      if let data { buffer.append(data) }
      if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
        self.respond(to: buffer[..<end.lowerBound], on: connection)
      } else if complete || error != nil {
        connection.cancel()
      } else {
        self.receive(connection, buffer: buffer)
      }
    }
  }

  private func respond(to head: Data, on connection: NWConnection) {
    let lines = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n")
    let parts = (lines.first ?? "").split(separator: " ")
    guard parts.count >= 2 else {
      connection.cancel()
      return
    }
    var headers: [String: String] = [:]
    for line in lines.dropFirst() {
      guard let colon = line.firstIndex(of: ":") else { continue }
      headers[line[..<colon].lowercased()] = line[line.index(after: colon)...]
        .trimmingCharacters(in: .whitespaces)
    }
    let target = String(parts[1])
    let path = String(target.split(separator: "?", omittingEmptySubsequences: false)[0])
    let request = Request(method: String(parts[0]), path: path, headers: headers)
    let scripted: Response? = lock.withLock {
      log.append(request)
      guard let list = routes[path], !list.isEmpty else { return nil }
      let index = served[path, default: 0]
      served[path] = index + 1
      return list[min(index, list.count - 1)]
    }
    let response = scripted ?? fileResponse(path)
    var body = Data()
    if let file = response.file {
      body = (try? Data(contentsOf: folder.appending(path: file))) ?? Data()
    } else if let text = response.body {
      body = Data(text.utf8)
    }
    var status = response.status
    var extra: [String] = []
    if response.file != nil, status == 200 {
      let etag = "\"\(body.count)\""
      if response.sendsETag { extra.append("ETag: \(etag)") }
      if let range = headers["range"], range.hasPrefix("bytes="),
        var start = Int(range.dropFirst("bytes=".count).split(separator: "-").first ?? ""),
        start <= body.count, headers["if-range"].map({ $0 == etag }) ?? true
      {
        if response.wrongRange { start = 0 }
        extra.append("Content-Range: bytes \(start)-\(body.count - 1)/\(body.count)")
        body = body.subdata(in: start..<body.count)
        status = 206
      } else {
        // As some servers do, only a whole file says ranges may be asked for.
        extra.append("Accept-Ranges: bytes")
      }
    }
    if let retryAfter = response.retryAfter { extra.append("Retry-After: \(retryAfter)") }
    if let location = response.location { extra.append("Location: \(location)") }
    var text = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
    text += "Content-Length: \(body.count)\r\nConnection: close\r\n"
    for line in extra { text += line + "\r\n" }
    text += "\r\n"
    var message = Data(text.utf8)
    message.append(response.truncateAfter.map { body.prefix($0) } ?? body)
    // A cut-off response closes only after a pause: closing at once can reach the client
    // before it has read what was sent, and URLSession then gives up what it hadn't
    // passed on, so the client would get less than the response scripted.
    let pause: DispatchTimeInterval = response.truncateAfter == nil ? .never : .milliseconds(500)
    connection.send(
      content: message,
      completion: .contentProcessed { _ in
        if pause == .never {
          connection.cancel()
        } else {
          DispatchQueue.global().asyncAfter(deadline: .now() + pause) { connection.cancel() }
        }
      })
  }

  /// A file of the folder's `server/`, or a 404.
  private func fileResponse(_ path: String) -> Response {
    let decoded = path.removingPercentEncoding ?? path
    let relative = "server/" + decoded.drop { $0 == "/" }
    var isFolder: ObjCBool = false
    guard !decoded.split(separator: "/").contains(".."),
      FileManager.default.fileExists(
        atPath: folder.appending(path: relative).path(percentEncoded: false),
        isDirectory: &isFolder), !isFolder.boolValue
    else { return Response(status: 404, body: "not found") }
    return Response(file: relative)
  }

  private static func reason(_ status: Int) -> String {
    switch status {
    case 200: "OK"
    case 206: "Partial Content"
    case 301: "Moved Permanently"
    case 302: "Found"
    case 404: "Not Found"
    case 429: "Too Many Requests"
    case 500: "Internal Server Error"
    case 503: "Service Unavailable"
    default: "Status"
    }
  }
}

/// Runs a body once, however often it's asked.
private final class RunOnce: @unchecked Sendable {
  private let lock = NSLock()
  private var done = false

  func run(_ body: () -> Void) {
    let first = lock.withLock {
      defer { done = true }
      return !done
    }
    if first { body() }
  }
}
