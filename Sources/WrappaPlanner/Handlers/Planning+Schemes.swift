import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// How a path is used, as a path scheme's `resolve` is told
/// (docs/extensions/extension-protocol.md § "Resolving").
enum PathUse: String {
  /// A path in the app: written to, read in place or started.
  case app
  /// Where something is read from, outside the step's tree.
  case source
}

/// A path written with a registered scheme, resolved: what it means where it was written,
/// and, for one its scheme downloads, which registration does.
struct ResolvedPath {
  var path: String
  var download: PlannedHandling?
}

/// One step of resolving: a path to resolve in turn, one that's done, or a download.
private enum Resolution {
  case next(String)
  case done(String)
  case download(PlannedHandling)
  case passOn
}

// A registered path scheme's paths, resolved while planning, so the plan shows what they
// mean (docs/extensions/extension-points.md § "Resolving").
// - docs/wrappfile/paths.md § "Where a path can have a scheme"
// - docs/extensions/extension-protocol.md § "Resolving"
extension Planning {
  /// How many paths a path may resolve through before it's taken for a chain that never
  /// ends, as 64 is how deep wrappa reads nesting (docs/cli.md § "Check ids" - `too-deep`).
  static let resolvingLimit = 64

  /// A path's scheme as written, `name` in `name://…`; nil for one without.
  static func schemeName(of text: String) -> String? {
    guard let range = text.range(of: "://") else { return nil }
    let name = text[..<range.lowerBound]
    guard !name.isEmpty,
      name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-+.".contains($0)) })
    else { return nil }
    return String(name)
  }

  /// Whether a path is one a registered scheme may resolve where it's used: written with a
  /// scheme other than wrappa's `stage` and `store`, or, for a path in the app, one a
  /// visible scheme's short form claims.
  func mayResolve(_ text: String, use: PathUse) -> Bool {
    if let name = Self.schemeName(of: text)?.lowercased() {
      if Registration.reserved.contains(name) { return false }
      if Registration.stacking.contains(name) {
        return visibleRegistrations(.pathScheme).contains { $0.scheme == name }
      }
      return true
    }
    guard use == .app else { return false }
    return visibleRegistrations(.pathScheme).contains { Self.claims($0, text) }
  }

  /// A path resolved through the schemes that claim it, to a path as if written in its
  /// place; nil when that fails, which is reported. A path no scheme claims is returned
  /// as it is (docs/extensions/extension-points.md § "Resolving").
  /// `anywhere`, for a slot that takes a path in the app or of the Mac's (an `any-path`, a
  /// watcher's), keeps one resolved to an absolute path as the Mac's.
  mutating func resolvedPath(
    _ text: String, use: PathUse, anywhere: Bool = false, at location: SourceLocation
  ) async -> ResolvedPath? {
    var chain = [text]
    var current = text
    var declarative = false
    while true {
      let step: Resolution?
      if let name = Self.schemeName(of: current) {
        step = await resolveFull(current, scheme: name.lowercased(), use: use, at: location)
      } else if use == .app && chain.count == 1 {
        step = await resolveShort(current, at: location)
      } else {
        step = .done(current)
      }
      guard let step else { return nil }
      switch step {
      case .passOn, .done:
        var path = current
        if case .done(let done) = step { path = done }
        return finished(
          path, use: use, from: text, declarative: declarative && path != text,
          anywhere: anywhere, at: location)
      case .download(let handling):
        // docs/extensions/extension-points.md § "Downloading" - only read, never written.
        guard use == .source else {
          problems.append(
            Problem(
              check: "wrong-kind",
              message: "\(text) is \(handling.by)'s to download, so it's only read: it's "
                + "taken where something is read from, not as a path in the app",
              location: location))
          return nil
        }
        return ResolvedPath(path: current, download: handling)
      case .next(let next):
        declarative = true
        guard !chain.contains(next) else {
          problems.append(
            Problem(
              check: "handler-cycle",
              message: "\(text) resolves back to a path it has already seen: "
                + (chain + [next]).joined(separator: " › "), location: location))
          return nil
        }
        // docs/extensions/extension-points.md § "Resolving" - a chain that never comes
        // back, but never ends (a program answering a new path each time), is one too.
        guard chain.count < Self.resolvingLimit else {
          problems.append(
            Problem(
              check: "handler-cycle",
              message: "\(text) resolves through more than \(Self.resolvingLimit) paths "
                + "without ending: " + (chain.prefix(3) + ["…", next]).joined(separator: " › "),
              location: location))
          return nil
        }
        chain.append(next)
        current = next
        if Self.schemeName(of: next) == nil {
          return finished(
            next, use: use, from: text, declarative: true, anywhere: anywhere, at: location)
        }
      }
    }
  }

  /// Whether a scheme's short form claims a path written without one.
  private static func claims(_ registration: Registration, _ text: String) -> Bool {
    guard let short = registration.short else { return false }
    let range = NSRange(text.startIndex..., in: text)
    return short.firstMatch(in: text, options: [.anchored], range: range) != nil
  }

  /// A path written without a scheme, where a path in the app is taken: the newest scheme
  /// whose short form claims it, or the next if that one's handler says it isn't its own
  /// (docs/extensions/extension-points.md § "Its name and forms").
  private mutating func resolveShort(_ text: String, at location: SourceLocation) async
    -> Resolution?
  {
    for registration in visibleRegistrations(.pathScheme) where Self.claims(registration, text) {
      let full = "\(registration.scheme!)://\(text)"
      guard let step = await resolve(full, with: registration, use: .app, at: location) else {
        return nil
      }
      if case .passOn = step { continue }
      return step
    }
    return .done(text)
  }

  /// A path written in full: its scheme's registration, newest first for `http` and
  /// `https`, which fall through to wrappa's own; another scheme nothing registers fails
  /// the plan, never read as a relative path (clarified 2026-12-10).
  private mutating func resolveFull(
    _ text: String, scheme: String, use: PathUse, at location: SourceLocation
  ) async -> Resolution? {
    if Registration.reserved.contains(scheme) { return .done(text) }
    let registered = visibleRegistrations(.pathScheme).filter { $0.scheme == scheme }
    if Registration.stacking.contains(scheme) {
      for registration in registered {
        guard let step = await resolve(text, with: registration, use: use, at: location) else {
          return nil
        }
        if case .passOn = step { continue }
        return step
      }
      return .done(text)
    }
    guard let registration = registered.first else {
      problems.append(
        Problem(
          check: "undeclared-name",
          message: "\(text): nothing registers the path scheme \(scheme):// here; a path with "
            + "a scheme is that scheme's, registered above it with REGISTER PATH-SCHEME",
          location: location))
      return nil
    }
    guard let step = await resolve(text, with: registration, use: use, at: location) else {
      return nil
    }
    if case .passOn = step {
      problems.append(
        Problem(
          check: "scheme-no-match",
          message:
            "\(text) isn't the path scheme \(scheme)'s own, its handler (\(registration.by)) "
            + "says", location: location))
      return nil
    }
    return step
  }

  /// One registration's part: declaratively, with `--match` and `--to`; a block, which
  /// resolves each path to itself; or its program, asked.
  private mutating func resolve(
    _ full: String, with registration: Registration, use: PathUse, at location: SourceLocation
  ) async -> Resolution? {
    let scheme = registration.scheme!
    if let match = registration.match, let to = registration.to {
      let own = String(full.dropFirst(scheme.count + 3))
      let range = NSRange(own.startIndex..., in: own)
      guard let found = match.firstMatch(in: own, options: [.anchored], range: range),
        let matched = Range(found.range, in: own)
      else {
        if Registration.stacking.contains(scheme) { return .passOn }
        problems.append(
          Problem(
            check: "scheme-no-match",
            message: "\(full) doesn't match the path scheme \(scheme)'s --match "
              + "(\(match.pattern)), registered at \(registration.by)", location: location))
        return nil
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
      if let separator = registration.separator, separator != "/" {
        rest = rest.replacingOccurrences(of: separator, with: "/")
      }
      return .next(replaced + rest)
    }
    guard let implementation = registration.implementation else {
      // docs/extensions/extension-points.md § "Resolving" - a block can't resolve: each
      // path is its own, to download. Its steps are planned only where its download can
      // be taken: read from, in a build. Where it's refused (a path in the app, or
      // anything in a launch, which only a scheme's program downloads for), they aren't,
      // so nothing in them is reported but the refusal.
      guard use == .source && !scope.inLaunch else {
        var refused = PlannedHandling(
          point: .pathScheme, by: registration.by, handler: nil, steps: [])
        refused.url = full
        return .download(refused)
      }
      return .download(await blockDownload(full, registration: registration, at: location))
    }
    // docs/building/layers.md § "Build layers" - what a program resolved is keyed on the
    // program, so a step reading it is run again when it changes.
    let sha256 = Self.programHex(implementation)
    if !flow.resolvedBy.contains(sha256) { flow.resolvedBy.append(sha256) }
    guard
      let answer = await ask(
        implementation, provider: .pathScheme, action: "resolve",
        phase: scope.lint ? .lint : .plan, name: scheme,
        properties: [
          "path": .string(full), "use": .string(use.rawValue),
          "context": .object(resolveContext(registration)),
        ], useName: "the path scheme \(scheme) (\(registration.by))", at: location)
    else { return nil }
    guard let answered = answer["path"], answered != .null else { return .passOn }
    guard let path = answered.stringValue, !path.isEmpty else {
      problems.append(
        Problem(
          check: "refused",
          message: "the path scheme \(scheme) (\(registration.by)) answered \(full) with a path "
            + "that isn't text: \(answered.jsonText)", location: location))
      return nil
    }
    guard path == full else { return Self.schemeName(of: path) == nil ? .done(path) : .next(path) }
    return await ownDownload(
      full, answer: answer, registration: registration, implementation: implementation,
      at: location)
  }

  /// The instructions that always write a build step's tree, which a download's call
  /// can't be.
  static let writesTree: Set<String> = ["ADD", "EDIT", "APP", "MOUNT"]

  /// A path a program answered as its own: its download, with what it needs and the
  /// calls it makes.
  private mutating func ownDownload(
    _ full: String, answer: JSONValue, registration: Registration,
    implementation: HandlerImplementation, at location: SourceLocation
  ) async -> Resolution? {
    let scheme = registration.scheme!
    // docs/extensions/extension-protocol.md § "Resolving" - its own, to download, with what
    // the download needs, allowed as any request wrappa makes is, pinned or not
    // (clarified 2026-12-10).
    var handling = PlannedHandling(
      point: .pathScheme, by: registration.by,
      handler: Self.plannedHandler(implementation), steps: [])
    handling.url = full
    let useName = "the path scheme \(scheme) (\(registration.by))"
    if let needs = answer["needs"], needs != .null {
      // docs/extensions/extension-protocol.md § "Resolving" - a download is given no
      // tree, only its temporary folder, so it has nothing to mount into.
      if let mounts = needs["mounts"], mounts != [] {
        refuse(
          useName,
          "its download needs mounts, but a download is given no tree to mount into: only "
            + "its temporary folder, where it writes what it downloads", at: location)
        return nil
      }
      guard let checked = await checkedNeeds(needs, useName: useName, at: location) else {
        return nil
      }
      handling.needs = checked.json
      handling.stores = checked.stores
      handling.stageSources = checked.stageSources
    }
    // Its calls, planned as an execute step's are, as if written where the path is read.
    if let calls = answer["calls"]?.arrayValue, !calls.isEmpty {
      let outside = expansion
      expansion.uses.append(location)
      let made = await plannedCalls(
        calls, useName: useName,
        definition: Definition(
          name: "", node: registration.node, file: registration.file, names: scope.names,
          params: registration.params))
      expansion = outside
      guard let made else { return nil }
      // docs/extensions/extension-protocol.md § "Resolving" - a download is given no tree,
      // nor are its calls: one that always writes the tree fails the plan; another that
      // writes it fails the step.
      if !flow.inLaunch,
        let writes = made.calls.flatMap(\.executed).first(where: {
          Self.writesTree.contains($0.keyword)
        })
      {
        refuse(
          useName,
          "its download calls \(writes.keyword), which writes the tree, but a download is "
            + "given no tree, nor are its calls: what it writes goes in its temporary folder",
          at: location)
        return nil
      }
      guard !refusedTrigger(in: made.calls, useName: useName, at: location) else { return nil }
      (handling.calls, handling.declared) = made
    }
    return .download(handling)
  }

  /// A resolved path as if written where the original was: in the app, normalized, and
  /// checked not to leave it; of the Mac's, in full from the file's folder.
  private mutating func finished(
    _ path: String, use: PathUse, from text: String, declarative: Bool, anywhere: Bool,
    at location: SourceLocation
  ) -> ResolvedPath? {
    if Self.schemeName(of: path) != nil || path == text { return ResolvedPath(path: path) }
    if anywhere && path.hasPrefix("/") { return ResolvedPath(path: path) }
    switch use {
    case .app:
      do {
        return ResolvedPath(path: try AppPath.normalize(path))
      } catch {
        problems.append(
          Problem(
            check: "wrong-kind", message: "\(text) resolves to \(path): \(error)",
            location: location))
        return nil
      }
    case .source:
      // docs/extensions/extension-points.md § "Resolving" - `--to` giving a path with no
      // scheme gives a path in the app, so the scheme is taken only where one is.
      if declarative {
        problems.append(
          Problem(
            check: "wrong-kind",
            message: "\(text) resolves to \(path), a path in the app, which is taken only "
              + "where a path in the app is, not where something is read from",
            location: location))
        return nil
      }
      return ResolvedPath(path: HostPath.full(path, folder: folder))
    }
  }

  /// What `resolve` may depend on, in the plan's phase: where it's used, and the states and
  /// what's alive as they stand (docs/extensions/extension-protocol.md § "The actions").
  func resolveContext(_ registration: Registration) -> [String: JSONValue] {
    var context: [String: JSONValue] = [
      "used-in": flow.inLaunch ? "launch" : "build",
      "stage": flow.inLaunch ? .null : stage.map { .string(graph.stages[$0]!.display) } ?? .null,
      "folder": .string(Self.folderText(folder)),
    ]
    if !flow.inLaunch {
      context["platform"] = [
        "arch": .string(request.mac.arch), "macos": .string(request.mac.macos),
      ]
      context["states"] = .object(codeStates(file: registration.file))
      context["alive"] = .array(codeAlive(""))
    } else if program.files.indices.contains(registration.file),
      program.files[registration.file].isModule
    {
      // A module's own states, which only its handlers set, are known when planned, in a
      // launch too (docs/extensions/extension-protocol.md § "The actions" - context).
      context["states"] = .object(codeStates(file: registration.file))
    }
    return context
  }
}
