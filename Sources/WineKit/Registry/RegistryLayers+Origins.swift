import Foundation

extension RegistryLayers {
  /// Where each value composed came from, by its identity, in the order written: one
  /// written again moves to the end, as it's forgotten first.
  struct Origins {
    private var order: [String] = []
    private var byID: [String: RegistryComposition.Origin] = [:]

    mutating func add(_ id: String, _ origin: RegistryComposition.Origin) {
      order.append(id)
      byID[id] = origin
    }

    mutating func forget(_ id: String) {
      byID[id] = nil
    }

    mutating func removeAll(where gone: (RegistryComposition.Origin) -> Bool) {
      for (id, origin) in byID where gone(origin) { byID[id] = nil }
    }

    /// Each origin left, by when it was last written.
    var inOrder: [RegistryComposition.Origin] {
      var seen: Set<String> = []
      var result: [RegistryComposition.Origin] = []
      for id in order.reversed() where seen.insert(id).inserted {
        if let origin = byID[id] { result.append(origin) }
      }
      return result.reversed()
    }
  }
}
