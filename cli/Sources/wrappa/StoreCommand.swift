import ArgumentParser
import Foundation
import Wrappa

/// `wrappa store list` and `remove` (docs/cli/store.md § "wrappa store").
struct Store: CommandGroup {
  static let configuration = CommandConfiguration(
    abstract: "Lists and removes stores.", subcommands: [List.self, Remove.self])

  struct List: WrappaRunnable {
    static let configuration = CommandConfiguration(abstract: "Lists the stores on the Mac.")
    @Option(help: "A line for each store, or one JSON document.") var format: PlanFormat = .plain

    func execute() async throws {
      let wrappa = try makeWrappa()
      let stores = try await reportingFailure { try await wrappa.stores.list() }
      switch format {
      case .plain:
        for store in stores { print(Self.line(store)) }
      case .json:
        print(Stores.json(stores).jsonText)
      }
    }

    /// A store as `--format plain` prints it: its key, retention, whose it is, size and
    /// lock, such as `com.example.drift.saves  keep  app com.example.drift  12 KB  free`.
    static func line(_ store: StoreInfo) -> String {
      let owner = store.app.map { "app \($0)" } ?? "shared by key"
      let size = ByteCountFormatter.string(fromByteCount: store.size, countStyle: .file)
      let lock: String
      switch store.lock {
      case nil: lock = "no lock"
      case let state? where !state.held: lock = "free"
      case let state?: lock = "held by \(state.holder?.summary ?? "another")"
      }
      return [store.key, store.retention.rawValue, owner, size, lock].joined(separator: "  ")
    }
  }

  struct Remove: WrappaRunnable {
    static let configuration = CommandConfiguration(abstract: "Removes a store.")
    @Argument(help: "The store's key.") var key: String
    @Option(help: "One app's store shared by its app.") var app: String?
    @Flag(name: .customLong("all-apps"), help: "That key's store for every app in the index.")
    var allApps = false
    @Flag(help: "The store shared by key.") var shared = false
    @Option(help: "keep or cache, when a kept and a cache store both have the key.")
    var retention: RemovableRetention?

    enum RemovableRetention: String, ExpressibleByArgument, CaseIterable {
      case keep, cache
    }

    /// Exactly one of `--app`, `--all-apps` and `--shared` says whose.
    func validate() throws {
      let given = [app != nil, allApps, shared].filter { $0 }.count
      guard given == 1 else {
        throw ValidationError(
          given == 0
            ? "say whose store: --app <id>, --all-apps or --shared"
            : "--app, --all-apps and --shared are one each: give only one")
      }
    }

    func execute() async throws {
      let sharing: Stores.Sharing =
        if let app { .app(app) } else if allApps { .allApps } else { .shared }
      let wrappa = try makeWrappa()
      do {
        try await wrappa.stores.remove(
          key: key, sharing: sharing,
          retention: retention.map { $0 == .keep ? .keep : .cache })
      } catch let error as WrappaError where error.code == .invalidRequest {
        // The command line was wrong (2), not a store that couldn't be removed (1).
        throw ValidationError(error.summary)
      } catch {
        try await reportingFailure { throw error }
      }
    }
  }
}
