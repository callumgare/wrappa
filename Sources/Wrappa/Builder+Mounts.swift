import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaRuntime

extension Builder {
  /// What the build's steps share of stores and mounts, its lock events reported as the
  /// builder's (docs/wrappfile/states-and-signals.md § "The builder's events").
  func makeMounts(roots: Roots, appID: String) -> BuildMounts {
    var lockStores: [StoreLockKey: [String]] = [:]
    for store in plan.stores {
      if let lock = store.lock { lockStores[lock, default: []] += store.names }
    }
    let onEvent = self.onEvent
    let buildID = self.buildID
    return BuildMounts(
      roots: roots, appID: appID, session: buildID, lockWait: request.lockWait,
      lockStores: lockStores.mapValues { $0.sorted() },
      onWaiting: { lock, stores, holder in
        onEvent(
          BuildEvent(
            kind: .lockWaiting, build: buildID, time: Date(),
            fields: [
              "lock": Self.lockJSON(lock, stores: stores),
              "holder": holder.map(Self.holderJSON) ?? .null,
            ]))
      },
      onTaken: { lock, stores in
        onEvent(
          BuildEvent(
            kind: .lockTaken, build: buildID, time: Date(),
            fields: ["lock": Self.lockJSON(lock, stores: stores)]))
      },
      onWarning: { message in
        onEvent(
          BuildEvent(
            kind: .warning, build: buildID, time: Date(),
            fields: ["message": .string(message), "at": .null]))
      })
  }

  /// A lock in an event: its key and sharing, and the build's stores that use it.
  static func lockJSON(_ lock: StoreLockKey, stores: [String]) -> JSONValue {
    [
      "key": .string(lock.key), "shared-by": .string(lock.sharedBy.rawValue),
      "stores": .array(stores.map(JSONValue.string)),
    ]
  }

  /// A lock's holder, as its file records it.
  static func holderJSON(_ holder: LockHolder) -> JSONValue {
    [
      "pid": .number(Double(holder.pid)), "kind": .string(holder.kind.rawValue),
      "app": .string(holder.app), "since": .string(holder.since),
    ]
  }
}
