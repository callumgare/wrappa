import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit

/// A path only a launch knows, read from a value worked out when reached, resolved through
/// the path schemes visible where it's written, as the plan resolves one it knows: by
/// `--match` and `--to`, or by the app's copy of a scheme's program, sent `resolve` in the
/// `launch` phase. A scheme nothing registers fails the step, as it fails a plan; so does
/// a path that's a scheme's own, to download, as a launch downloads only what its work
/// declared when the app was built.
/// - docs/wrapp/paths.md § "Where a path can have a scheme"
/// - docs/extensions/protocol/messages.md § "At launch"
/// - docs/extensions/extension-points.md § "Resolving"
extension LaunchSession {
  /// How many paths a path may resolve through, as when planned
  /// (docs/extensions/protocol/actions.md § "Resolving").
  static let resolvingLimit = 64

  private enum Resolution {
    case passOn
    case done(String)
    case next(String)
  }

  /// A path in the app (`use` `app`) or read from (`source`), resolved through `node`'s
  /// `path-schemes`; as it is when it has no scheme and none claims it.
  func resolvedPath(_ text: String, use: String, at node: LaunchNode) async throws(LaunchFailure)
    -> String
  {
    let schemes = node.json["path-schemes"]?.arrayValue ?? []
    var chain = [text]
    var current = text
    while true {
      let step: Resolution
      if let name = Self.schemeName(of: current)?.lowercased() {
        step = try await resolveFull(current, scheme: name, use: use, schemes, at: node)
      } else if use == "app" && chain.count == 1 {
        step = try await resolveShort(current, schemes, at: node)
      } else {
        step = .done(current)
      }
      switch step {
      case .passOn: return current
      case .done(let path): return try finished(path, from: text, use: use, at: node)
      case .next(let next):
        guard !chain.contains(next), chain.count < Self.resolvingLimit else {
          throw failure(
            node,
            "\(text) resolves without ending, through "
              + (chain.prefix(3) + ["…", next]).joined(separator: " › "))
        }
        chain.append(next)
        current = next
        if Self.schemeName(of: next) == nil {
          return try finished(next, from: text, use: use, at: node)
        }
      }
    }
  }

  /// A path's scheme as written, `name` in `name://…`; nil for one without.
  static func schemeName(of text: String) -> String? {
    guard let range = text.range(of: "://") else { return nil }
    let name = text[..<range.lowerBound]
    guard !name.isEmpty,
      name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-+.".contains($0)) })
    else { return nil }
    return String(name)
  }

  /// A path resolved to one in the app, normalized; one with a scheme or of the Mac's as it
  /// is.
  private func finished(_ path: String, from text: String, use: String, at node: LaunchNode)
    throws(LaunchFailure) -> String
  {
    guard use == "app", Self.schemeName(of: path) == nil, !path.hasPrefix("/"), path != text
    else { return path }
    do {
      return try AppPath.normalize(path)
    } catch {
      throw failure(node, "\(text) resolves to \(path): \(error)")
    }
  }

  private func resolveFull(
    _ text: String, scheme: String, use: String, _ schemes: [JSONValue], at node: LaunchNode
  ) async throws(LaunchFailure) -> Resolution {
    if ["stage", "store"].contains(scheme) { return .done(text) }
    let registered = schemes.filter { $0["scheme"]?.stringValue == scheme }
    if ["http", "https"].contains(scheme) {
      for registration in registered {
        let step = try await resolve(text, with: registration, use: use, at: node)
        if case .passOn = step { continue }
        return step
      }
      return .done(text)
    }
    guard let registration = registered.first else {
      throw failure(
        node,
        "\(text): nothing registers the path scheme \(scheme):// where it's written, so it "
          + "can't be resolved")
    }
    let step = try await resolve(text, with: registration, use: use, at: node)
    if case .passOn = step {
      throw failure(
        node,
        "\(text) isn't the path scheme \(scheme)'s own, its handler "
          + "(\(registration["by"]?.stringValue ?? scheme)) says")
    }
    return step
  }

  private func resolveShort(_ text: String, _ schemes: [JSONValue], at node: LaunchNode)
    async throws(LaunchFailure) -> Resolution
  {
    for registration in schemes {
      guard let pattern = registration["short"]?.stringValue,
        let short = try? NSRegularExpression(pattern: pattern),
        short.firstMatch(
          in: text, options: [.anchored], range: NSRange(text.startIndex..., in: text)) != nil,
        let scheme = registration["scheme"]?.stringValue
      else { continue }
      let step = try await resolve(
        "\(scheme)://\(text)", with: registration, use: "app", at: node)
      if case .passOn = step { continue }
      return step
    }
    return .done(text)
  }

  /// One registration's part: by `--match` and `--to`, or its program asked; a block
  /// can't resolve, as each path is its own, to download.
  private func resolve(
    _ full: String, with registration: JSONValue, use: String, at node: LaunchNode
  ) async throws(LaunchFailure) -> Resolution {
    let scheme = registration["scheme"]?.stringValue ?? ""
    let by = registration["by"]?.stringValue ?? scheme
    if let pattern = registration["match"]?.stringValue, let to = registration["to"]?.stringValue {
      return try declarative(full, scheme: scheme, pattern: pattern, to: to, registration, node)
    }
    guard let handler = try launchHandler(registration["handler"], at: node) else {
      throw failure(
        node,
        "\(full) is the path scheme \(scheme)'s (\(by)) to download, but a launch downloads "
          + "only what its work declared when the app was built")
    }
    let answer = try await askResolve(
      full, scheme: scheme, program: handler, use: use,
      context: registration["context"] ?? [:], at: node)
    guard let answered = answer["path"], answered != .null else { return .passOn }
    guard let path = answered.stringValue, !path.isEmpty else {
      throw failure(
        node,
        "the path scheme \(scheme) (\(by)) answered \(full) with a path that isn't text: "
          + answered.jsonText)
    }
    guard path == full else { return Self.schemeName(of: path) == nil ? .done(path) : .next(path) }
    throw failure(
      node,
      "\(full) is the path scheme \(scheme)'s (\(by)) to download, but a launch downloads "
        + "only what its work declared when the app was built")
  }

  private func declarative(
    _ full: String, scheme: String, pattern: String, to: String, _ registration: JSONValue,
    _ node: LaunchNode
  ) throws(LaunchFailure) -> Resolution {
    let own = String(full.dropFirst(scheme.count + 3))
    guard let match = try? NSRegularExpression(pattern: pattern),
      let found = match.firstMatch(
        in: own, options: [.anchored], range: NSRange(own.startIndex..., in: own)),
      let matched = Range(found.range, in: own)
    else {
      if ["http", "https"].contains(scheme) { return .passOn }
      throw failure(node, "\(full) doesn't match the path scheme \(scheme)'s --match (\(pattern))")
    }
    var replaced = ""
    var previous: Character?
    for character in to {
      if previous == "$", let digit = character.wholeNumberValue {
        replaced.removeLast()
        if let group = Range(found.range(at: digit), in: own) { replaced += own[group] }
      } else {
        replaced.append(character)
      }
      previous = character
    }
    var rest = String(own[matched.upperBound...])
    if let separator = registration["separator"]?.stringValue, separator != "/" {
      rest = rest.replacingOccurrences(of: separator, with: "/")
    }
    return .next(replaced + rest)
  }

  /// The app's copy of a scheme's program, sent `resolve` in the `launch` phase, as a
  /// launch runs a handler: unsandboxed, its output to the launch's log.
  private func askResolve(
    _ full: String, scheme: String, program: HandlerImplementation, use: String,
    context: JSONValue,
    at node: LaunchNode
  ) async throws(LaunchFailure) -> JSONValue {
    let root = sessionFolder?.folder ?? settings.roots.temporary
    let named = "the path scheme \(scheme)"
    let log = self.log
    do {
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      let process = try await HandlerChannels.start(
        implementation: program, sandbox: nil,
        environment: settings.environment, log: { log?.line("\(named): \($0)") },
        temporaryRoot: root, helloTimeLimit: settings.helloLimit)
      let answer: HandlerAnswer
      do {
        answer = try await process.send(
          provider: .pathScheme, action: "resolve", phase: .launch, name: scheme,
          properties: ["path": .string(full), "use": .string(use), "context": context])
      } catch {
        await process.endChannel()
        throw error
      }
      await process.endChannel()
      if let error = answer.error {
        throw failure(node, "\(named) can't resolve \(full): \(error)")
      }
      return answer.response
    } catch let failed as LaunchFailure {
      throw failed
    } catch {
      throw failure(node, "\(named) can't resolve \(full): \(error)")
    }
  }
}

// A code instruction's input at launch: its unknowns filled in, a path among them with a
// scheme refused.
extension LaunchSession {
  /// Its input, every `{"unknown": <text>}` in it, at any depth, replaced by the value of
  /// the expression the plan recorded for that text, worked out now
  /// (docs/extensions/protocol/messages.md § "At launch").
  func filledIn(_ node: LaunchNode) throws(LaunchFailure) -> JSONValue {
    var values: [String: JSONValue] = [:]
    for unknown in node.json["unknowns"]?.arrayValue ?? [] {
      guard let text = unknown["unknown"]?.stringValue, let expression = unknown["expression"]
      else { continue }
      let known = try value(expression, at: node)
      // docs/wrapp/paths.md § "Where a path can have a scheme" - a path known only when
      // reached isn't resolved through a scheme, nor read as a relative path.
      if unknown["path"] == true, let path = Self.firstSchemed(known),
        let scheme = Self.schemeName(of: path)
      {
        throw failure(
          node,
          "\(path) is a path with a scheme (\(scheme)://), which a code instruction's path "
            + "known only when a launch reaches it isn't resolved through: write it where "
            + "it's known when planned")
      }
      values[text] = known
    }
    func fill(_ value: JSONValue) -> JSONValue {
      switch value {
      case .object(let fields):
        if fields.count == 1, case .string(let text)? = fields["unknown"],
          let known = values[text]
        {
          return known
        }
        return .object(fields.mapValues(fill))
      case .array(let items): return .array(items.map(fill))
      default: return value
      }
    }
    return fill(node.json["execute"] ?? .null)
  }

  /// The first text in a value, at any depth, that has a scheme.
  static func firstSchemed(_ value: JSONValue) -> String? {
    switch value {
    case .string(let text): schemeName(of: text) == nil ? nil : text
    case .array(let items): items.lazy.compactMap(firstSchemed).first
    case .object(let fields):
      fields.keys.sorted().lazy.compactMap { fields[$0].flatMap(firstSchemed) }.first
    default: nil
    }
  }
}

extension LaunchSession {
  /// A registered scheme's download at launch: the app's copy of its program sent
  /// `download` in the launch phase, with a temporary folder of its own, its needs granted
  /// as planned, its declared calls run and its declared downloads fetched as a launch's
  /// are; the file or folder it
  /// answers, which must be its own in that folder, moved to where wrappa takes it from.
  /// docs/extensions/protocol/actions.md § "Example: a path scheme that downloads"
  func schemeDownload(
    _ url: String, program: HandlerImplementation, handling: JSONValue, into file: URL,
    temp: URL,
    environment: [String: String],
    fetch: @escaping @Sendable (String, String?, [String: String]) async throws -> URL
  ) async throws {
    let scheme = String(url[..<(url.range(of: "://")?.lowerBound ?? url.endIndex)])
    let folder = temp.appending(
      path: "\(scheme)-download-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let needs = handling["needs"] ?? [:]
    var request = ExecuteRequest(
      name: scheme, phase: .launch, input: .null, tree: temp, temp: folder, granted: needs)
    request.provider = .pathScheme
    request.action = "download"
    request.path = url
    let declared = handling["declared"]?.arrayValue ?? []
    let calls = handling["calls"]?.arrayValue ?? []
    let offsets = declared.reduce(into: [0]) {
      $0.append($0.last! + Int($1["nodes"]?.numberValue ?? 1))
    }
    let answer = try await ExecuteWork.run(
      program, request: request, sandbox: nil, environment: environment,
      responder: ExecuteResponder(
        rules: ExecuteRules(
          calls: declared.map { .object(($0.objectValue ?? [:]).filter { $0.key != "nodes" }) },
          downloads: needs["downloads"]?.arrayValue ?? [], unlistedDownloads: false,
          events: [:], process: false, ready: false),
        named: "the path scheme \(scheme)",
        runCall: { index in
          let nodes =
            offsets.count > index + 1 ? Array(calls[offsets[index]..<offsets[index + 1]]) : []
          return await self.runCall(nodes)
        },
        // docs/extensions/protocol/messages.md § "At launch" - its declared downloads
        // fetched as a launch's own, as the build fetches them.
        fetch: { path, checksum, headers, _ in try await fetch(path, checksum, headers) },
        trigger: { _, _ in }),
      output: { _, _ in }, helloTimeLimit: settings.helloLimit)
    guard let path = answer["path"]?.stringValue, path.hasPrefix("/") else {
      throw ExecuteFailed(
        "the path scheme \(scheme) answered download of \(url) with no file or folder")
    }
    // docs/extensions/protocol/actions.md § "Resolving" - taken out of the handler's
    // folder first, then checked as its own, so nothing it left running changes it in
    // between.
    let aside = (sessionFolder?.folder ?? settings.roots.temporary).appending(
      path: "taken", directoryHint: .isDirectory)
    let taken = try HandlerOutput.take(
      URL(fileURLWithPath: path), in: folder, aside: aside, by: scheme, url: url)
    defer { try? FileManager.default.removeItem(at: taken.deletingLastPathComponent()) }
    try FileManager.default.moveItem(at: taken, to: file)
  }
}
