import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// An execute step's needs as checked: what the plan records (a relative path of the
/// Mac's written in full), and the stores they reach, by the name each is written under.
struct CheckedNeeds {
  var json: JSONValue
  var stores: [String: PlannedStore] = [:]
}

// What an execute step's work needs, each need checked against the isolation rules when
// the use is planned (docs/extensions/extension-protocol.md § "What it needs").
extension Planning {
  /// An execute step's needs, each allowed as the build's rules allow it; nil when one
  /// isn't, or isn't written as the protocol says, which is reported.
  mutating func checkedNeeds(_ needs: JSONValue, useName: String, at location: SourceLocation)
    async -> CheckedNeeds?
  {
    guard let fields = needs.objectValue else {
      refuse(useName, "an execute step's needs are an object", at: location)
      return nil
    }
    var checked = CheckedNeeds(json: needs)
    var json = fields
    var failed = false
    for (kind, value) in fields.sorted(by: { $0.key < $1.key }) {
      switch kind {
      case "fs-access", "downloads", "network-access", "mounts", "stores":
        guard let items = value.arrayValue, items.allSatisfy({ $0.objectValue != nil }) else {
          malformedNeed(useName, "its \(kind) is a list of objects", at: location)
          failed = true
          continue
        }
        var made: [JSONValue] = []
        for item in items {
          if let one = await neededItem(
            item, kind: kind, useName: useName, at: location, stores: &checked.stores)
          {
            made.append(one)
          } else {
            failed = true
            made.append(item)
          }
        }
        json[kind] = .array(made)
      case "unlisted-downloads":
        guard let flag = value.boolValue else {
          malformedNeed(useName, "its unlisted-downloads is true or false", at: location)
          failed = true
          continue
        }
        // docs/extensions/extension-protocol.md § "What it needs" - a build only.
        if flow.inLaunch && flag {
          problems.append(
            Problem(
              check: "unlisted-downloads-at-launch",
              message: "\(useName)'s work needs unlisted-downloads, which only a build has: a "
                + "launch has no layer cache to keep what it fetched, and may be offline; list "
                + "each download", location: location))
          failed = true
        }
      default:
        refuse(
          useName, "its execute step needs \(kind), which isn't a need wrappa knows", at: location)
        failed = true
      }
    }
    checked.json = .object(json)
    return failed ? nil : checked
  }

  /// One need, checked by its kind; nil when it isn't allowed, or isn't written as the
  /// protocol says, which is reported.
  private mutating func neededItem(
    _ item: JSONValue, kind: String, useName: String, at location: SourceLocation,
    stores: inout [String: PlannedStore]
  ) async -> JSONValue? {
    guard checksumReadable(item, kind: kind, useName: useName, at: location) else { return nil }
    switch kind {
    case "fs-access": return fsAccess(item, useName: useName, at: location)
    case "downloads": return download(item, useName: useName, at: location)
    case "network-access": return networkAccess(item, useName: useName, at: location)
    case "mounts": return await mount(item, useName: useName, at: location, stores: &stores)
    default: return storeNeed(item, useName: useName, at: location, stores: &stores)
    }
  }

  /// A `checksum`, where one is given, is `sha256:<hex>`, as `ADD --checksum` is: a
  /// file's SHA-256, a folder's folder checksum
  /// (docs/wrappfile/instructions.md § "ADD").
  private mutating func checksumReadable(
    _ item: JSONValue, kind: String, useName: String, at location: SourceLocation
  ) -> Bool {
    guard let given = item["checksum"] else { return true }
    guard let text = given.stringValue, Checksum(text) != nil else {
      malformedNeed(
        useName, "a \(kind) checksum is sha256:<64 hex digits>, not \(given.jsonText)",
        at: location)
      return false
    }
    return true
  }

  /// `fs-access`: a `program`, found as a `RUN`'s `--uses` is, and a `path` of the Mac's
  /// allowed, inside an input's path or pinned; an item giving both has both checked.
  private mutating func fsAccess(_ item: JSONValue, useName: String, at location: SourceLocation)
    -> JSONValue?
  {
    let program = item["program"]
    let path = item["path"]
    guard program != nil || path != nil,
      program == nil || program?.stringValue?.isEmpty == false,
      path == nil || path?.stringValue?.isEmpty == false
    else {
      malformedNeed(
        useName, "an fs-access need is {\"path\", \"checksum\"?} or {\"program\"}, as text",
        at: location)
      return nil
    }
    var item = item
    var failed = false
    if let program = program?.stringValue {
      do {
        _ = try ProgramResolver(searchPath: request.searchPath, access: access).resolve(program)
      } catch {
        problems.append(
          Problem(
            check: error.check, message: "\(useName)'s work needs \(error.message)",
            location: location))
        failed = true
      }
    }
    if let path = path?.stringValue {
      guard !path.contains("://") else {
        malformedNeed(
          useName,
          "fs-access is a file of the Mac's, not \(path): a URL is a network-access or "
            + "downloads need", at: location)
        return nil
      }
      guard let full = hostPathAllowed(path, item: item, useName: useName, at: location) else {
        return nil
      }
      item = item.setting("path", .string(full))
    }
    return failed ? nil : item
  }

  /// `downloads`: a path wrappa downloads, allowed as an `ADD` of it is.
  private mutating func download(_ item: JSONValue, useName: String, at location: SourceLocation)
    -> JSONValue?
  {
    guard let path = item["path"]?.stringValue, !path.isEmpty else {
      malformedNeed(useName, "a downloads need is {\"path\", \"checksum\"?}", at: location)
      return nil
    }
    if path.contains("://") {
      guard item["checksum"] != nil || access.allowsRequest(path) else {
        problems.append(requestNotAllowed(path, useName: useName, at: location))
        return nil
      }
      return item
    }
    guard let full = hostPathAllowed(path, item: item, useName: useName, at: location) else {
      return nil
    }
    return item.setting("path", .string(full))
  }

  /// `network-access`: a URL the work requests itself, allowed as a request wrappa makes.
  private mutating func networkAccess(
    _ item: JSONValue, useName: String, at location: SourceLocation
  ) -> JSONValue? {
    guard let url = item["url"]?.stringValue, !url.isEmpty else {
      malformedNeed(useName, "a network-access need is {\"url\", \"checksum\"?}", at: location)
      return nil
    }
    guard item["checksum"] != nil || access.allowsRequest(url) else {
      problems.append(requestNotAllowed(url, useName: useName, at: location))
      return nil
    }
    return item
  }

  /// A path of the Mac's, written in full from the use's folder, if it's allowed or
  /// pinned; nil, reported, when it isn't.
  private mutating func hostPathAllowed(
    _ path: String, item: JSONValue, useName: String, at location: SourceLocation
  ) -> String? {
    let full = HostPath.full(path, folder: folder)
    guard item["checksum"] != nil || access.allows(URL(fileURLWithPath: full)) else {
      problems.append(
        Problem(
          check: "path-not-allowed",
          message: "\(useName)'s work needs to read \(full), which is outside the app, "
            + "and nothing allows reading it: allow its folder (--allow-path), or pin "
            + "it with its checksum", location: location))
      return nil
    }
    return full
  }

  /// `mounts`: each as a `RUN`'s `--mount` is, written as an object: a store declared and
  /// one a build may reach, a `bind`'s source allowed, a `fetch` pinned (its `sha256`). In
  /// a launch, wrappa's own mounts place something in the signed app, so none is taken
  /// (docs/wrappfile/instructions.md § "The block form").
  private mutating func mount(
    _ item: JSONValue, useName: String, at location: SourceLocation,
    stores: inout [String: PlannedStore]
  ) async -> JSONValue? {
    if flow.inLaunch {
      let type = Self.mountType(item) ?? "?"
      problems.append(
        Problem(
          check: "mount-type-not-at-launch",
          message: "\(useName)'s work needs a type=\(type) mount in a launch: wrappa's own "
            + "mounts place something in the app, which is signed and never written to once "
            + "built; a launch's work reaches a store through its folder, a stores need",
          location: location))
      return nil
    }
    let spec: MountSpec
    do {
      spec = try MountSpec.parse(item)
    } catch {
      problems.append(
        Problem(
          check: "wrong-kind", message: "\(useName)'s mounts need: \(error.message)",
          location: location))
      return nil
    }
    if !spec.rebuildOnContentsChange && spec.storeSource == nil {
      problems.append(
        Problem(
          check: "rebuild-without-store",
          message: "\(useName)'s work needs a \(spec.kind.rawValue) mount of "
            + "\(spec.source ?? spec.url ?? "nothing") with rebuild-on-contents-change=false, "
            + "which is for a store, whose changes can be said not to change what the step "
            + "writes", location: location))
      return nil
    }
    if let (name, _) = spec.storeSource {
      guard let store = buildStore(name, at: location) else { return nil }
      stores[name] = store
      return item
    }
    guard spec.kind == .bind, let source = spec.source else { return item }
    if StagePath.split(source) != nil {
      guard let written = await stageSource(source, at: location) else { return nil }
      return item.setting("source", .string(written))
    }
    guard let full = hostPathAllowed(source, item: [:], useName: useName, at: location) else {
      return nil
    }
    return item.setting("source", .string(full))
  }

  /// `stores`: a `store://` path of a store declared where the use is; in a build, a cache
  /// or session store, never a kept one; in a launch, any, which the launcher makes, checks
  /// and locks before the launch's first step.
  private mutating func storeNeed(
    _ item: JSONValue, useName: String, at location: SourceLocation,
    stores: inout [String: PlannedStore]
  ) -> JSONValue? {
    guard let path = item["path"]?.stringValue, let (name, inside) = StorePath.split(path),
      !name.isEmpty, StorePath.normalize(inside) != nil,
      [item["write"], item["rebuild-on-contents-change"]].allSatisfy({
        $0 == nil || $0?.boolValue != nil
      })
    else {
      malformedNeed(
        useName,
        "a stores need is {\"path\": \"store://<store>/…\", \"write\"?, "
          + "\"rebuild-on-contents-change\"?}, its path in its store and each flag true or false",
        at: location)
      return nil
    }
    if !flow.inLaunch {
      guard let store = buildStore(name, at: location) else { return nil }
      stores[name] = store
      return item
    }
    guard let (declared, _) = resolveStore(name, at: location),
      let store = recordUse(declared, as: name)
    else { return nil }
    if let folder = declared.folder { self.stores.readByLaunch.insert(folder) }
    stores[name] = store
    return item
  }

  private mutating func malformedNeed(
    _ useName: String, _ message: String, at location: SourceLocation
  ) {
    refuse(useName, "its execute step's needs: \(message)", at: location)
  }

  private func requestNotAllowed(_ url: String, useName: String, at location: SourceLocation)
    -> Problem
  {
    Problem(
      check: "request-not-allowed",
      message: "\(useName)'s work needs to reach \(url), which nothing allows: allow it "
        + "(--allow-net-req), or pin it with its checksum", location: location)
  }
}
