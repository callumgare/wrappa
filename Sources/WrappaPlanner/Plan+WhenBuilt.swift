import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

extension PlannedStatement {
  /// An execute step's needs as its key holds them: each download's `headers` left out,
  /// as they say how it's fetched, not what, as an `ADD`'s mirrors do
  /// (docs/extensions/protocol/needs.md § "A download's headers").
  static func keyNeeds(_ needs: JSONValue) -> JSONValue {
    guard case .object(var fields) = needs, case .array(let downloads)? = fields["downloads"]
    else { return needs }
    fields["downloads"] = .array(
      downloads.map { item in
        guard case .object(var object) = item else { return item }
        object["headers"] = nil
        return .object(object)
      })
    return .object(fields)
  }
}

// A handling in a step's key, and what a handler answers when the build is run, held to the
// rules the plan's answers are (docs/extensions/protocol/actions.md § "The actions").
extension PlannedHandling {
  /// Its part in its step's layer key: what it runs and does, but not where it was
  /// registered (docs/building/what-builds-keep.md § "Layers").
  package var keyJSON: JSONValue {
    var json = self.json.objectValue ?? [:]
    json["by"] = nil
    // A path scheme's download's own downloads' headers, as an execute step's.
    if let needs = json["needs"] { json["needs"] = PlannedStatement.keyNeeds(needs) }
    if point == .mountType {
      json["place"] = .array(place.map(\.keyNode))
      json["remove"] = .array(remove.map(\.keyNode))
      json["as"] = nil
    } else {
      json["steps"] = .array(steps.map(\.keyNode))
    }
    if !declared.isEmpty { json["calls"] = .array(calls.map(\.keyNode)) }
    return .object(json)
  }

  /// An unpacker's execute steps, as its program's `describe` answered them while the
  /// step was built: only execute steps, each run as a code instruction's is, part of the
  /// step (docs/extensions/protocol/actions.md § "The actions").
  package static func answeredWhenBuilt(
    _ answered: [JSONValue], handler: PlannedHandler, access: Access, folder: URL,
    at location: SourceLocation
  ) throws(HandlerAnswerProblem) -> [PlannedStatement] {
    try answered.map { (answer) throws(HandlerAnswerProblem) -> PlannedStatement in
      guard let input = answer["execute"] else {
        throw HandlerAnswerProblem(
          "its describe, asked as the step was built, answered a step that isn't an execute "
            + "step: \(answer.jsonText)")
      }
      // Nothing planned what it would call.
      if let calls = answer["calls"], calls != .null, calls != [] {
        throw HandlerAnswerProblem(
          "its describe, asked as the step was built, answered a step that declares calls, "
            + "which only one planned with the build may")
      }
      let given = answer["needs"].flatMap { $0 == .null ? nil : $0 } ?? [:]
      guard given.objectValue != nil else {
        throw HandlerAnswerProblem("its describe answered needs that aren't an object")
      }
      for key in given.objectValue?.keys.sorted() ?? []
      where !["fs-access", "network-access"].contains(key) {
        throw HandlerAnswerProblem(
          "its describe, asked as the step was built, answered a step needing \(key), which "
            + "only fs-access and network-access may be then")
      }
      let needs = try checkedWhenBuilt(given, access: access, folder: folder)
      var step = PlannedStatement(keyword: "", options: [], arguments: [], at: location, via: [])
      step.execute = PlannedExecute(
        input: input, label: answer["label"]?.stringValue, needs: needs, calls: [],
        process: false, ready: false, stop: nil, unknowns: [])
      step.execute?.provider = .unpacker
      step.handler = handler
      return step
    }
  }

  /// Needs answered as a step's built, checked as planning checks them
  /// (docs/extensions/protocol/needs.md § "What it needs"): each object with only its
  /// fields; an `fs-access` path of the Mac's written in full from the use's folder and
  /// allowed or pinned; a `network-access` URL allowed as a request wrappa makes, a
  /// checksum on it allowing nothing. Nothing unchecked reaches the step's sandbox, its network least of all.
  static func checkedWhenBuilt(_ needs: JSONValue, access: Access, folder: URL)
    throws(HandlerAnswerProblem) -> JSONValue
  {
    var checked: [String: JSONValue] = [:]
    for (kind, value) in needs.objectValue ?? [:] {
      guard let items = value.arrayValue, items.allSatisfy({ $0.objectValue != nil }) else {
        throw HandlerAnswerProblem("its \(kind) need is a list of objects")
      }
      var made: [JSONValue] = []
      for item in items {
        let fields = Planning.needFields[kind] ?? []
        if let unknown = item.objectValue?.keys.sorted().first(where: { !fields.contains($0) }) {
          throw HandlerAnswerProblem("a \(kind) need has no field \(unknown)")
        }
        if let given = item["checksum"], given.stringValue.flatMap({ Checksum($0) }) == nil {
          throw HandlerAnswerProblem("a \(kind) checksum is sha256:<64 hex digits>")
        }
        let pinned = item["checksum"] != nil
        if kind == "network-access" {
          guard let url = item["url"]?.stringValue, !url.isEmpty else {
            throw HandlerAnswerProblem("a network-access need is {\"url\", \"checksum\"?}")
          }
          // A checksum allows nothing here: wrappa never sees what the work fetches.
          guard access.allowsRequest(url) else {
            throw HandlerAnswerProblem(
              "its work needs to reach \(url) itself, which nothing allows: allow it "
                + "(--allow-net-req)")
          }
          made.append(item)
          continue
        }
        var item = item
        let program = item["program"]?.stringValue
        let path = item["path"]?.stringValue
        guard program != nil || path != nil, program?.isEmpty != true, path?.isEmpty != true
        else {
          throw HandlerAnswerProblem(
            "an fs-access need is {\"path\", \"checksum\"?} or {\"program\"}, as text")
        }
        if let path {
          guard !path.contains("://") else {
            throw HandlerAnswerProblem("fs-access is a file of the Mac's, not \(path)")
          }
          let full = HostPath.full(path, folder: folder)
          guard pinned || access.allows(URL(fileURLWithPath: full)) else {
            throw HandlerAnswerProblem(
              "its work needs to read \(full), which is outside the app, and nothing allows "
                + "reading it: allow it or its folder (--allow-path), or pin it with its checksum")
          }
          item = item.setting("path", .string(full))
        }
        made.append(item)
      }
      checked[kind] = .array(made)
    }
    return .object(checked)
  }
}

/// A handler's answer that can't be used.
package struct HandlerAnswerProblem: Error, Sendable, CustomStringConvertible {
  package var description: String

  package init(_ description: String) {
    self.description = description
  }
}

extension UnpackCandidate {
  /// Its part in its step's layer key: how it matches, and what it does at each level.
  package var keyJSON: JSONValue {
    [
      "extensions": .array(extensions.map(JSONValue.string)),
      "magic": .array(magic.map { .string($0.map { String(format: "%02x", $0) }.joined()) }),
      "handler": handler?.json ?? .null,
      "steps": .object(
        Dictionary(
          uniqueKeysWithValues: steps.map { ("\($0.key)", .array($0.value.map(\.keyNode))) })),
    ]
  }
}
