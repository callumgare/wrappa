import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaRuntime

extension Builder {
  /// What the build's steps share of stores and mounts, its lock events reported as the
  /// builder's (docs/formats/events.md § "The builder's events").
  func makeMounts(roots: Roots, appID: String) -> BuildMounts {
    var lockStores: [StoreLockKey: [String]] = [:]
    for store in plan.stores {
      if let lock = store.lock { lockStores[lock, default: []] += store.names }
    }
    let events = self.events
    return BuildMounts(
      roots: roots, appID: appID, session: buildID, lockWait: request.lockWait,
      lockStores: lockStores.mapValues { $0.sorted() },
      onWaiting: { lock, stores, holder in
        var fields: [String: JSONValue] = [
          "run": RunningNow.json, "lock": Self.lockJSON(lock, stores: stores),
        ]
        if let holder { fields["holder"] = Self.holderJSON(holder) }
        events.send(.lockWaiting, fields)
      },
      onTaken: { lock, stores in
        events.send(
          .lockTaken, ["run": RunningNow.json, "lock": Self.lockJSON(lock, stores: stores)])
      },
      onGivenUp: { lock, stores, reason in
        events.send(
          .lockGivenUp,
          [
            "run": RunningNow.json, "lock": Self.lockJSON(lock, stores: stores),
            "reason": .string(reason),
          ])
      },
      appName: plan.app.name,
      onWarning: { message in
        events.send(
          .warning, BuildEvent.warningFields(message, at: nil, run: RunningNow.run))
      })
  }

  /// A lock in an event: its key and sharing, and the build's stores that use it.
  static func lockJSON(_ lock: StoreLockKey, stores: [String]) -> JSONValue {
    [
      "kind": "store", "key": .string(lock.key), "shared-by": .string(lock.sharedBy.rawValue),
      "stores": .array(stores.map(JSONValue.string)),
    ]
  }

  /// A download's lock in an event: its key, the file's checksum
  /// (docs/formats/events.md § "Locks").
  static func downloadLockJSON(_ checksum: Checksum) -> JSONValue {
    ["kind": "download", "key": .string(checksum.description)]
  }

  /// A lock's holder, as its file records it.
  static func holderJSON(_ holder: LockHolder) -> JSONValue {
    var json: [String: JSONValue] = [
      "pid": .number(Double(holder.pid)), "kind": .string(holder.kind.rawValue),
      "app": .string(holder.app), "since": .string(holder.since),
    ]
    if let name = holder.name { json["name"] = .string(name) }
    return .object(json)
  }
}
