import Foundation

extension RegistryLayer {
  /// Whether composing the layer overrides a change made to the registry beneath it: a
  /// value it takes (`.value`), or a key (`.key`, the whole key removed) at, above or
  /// beneath one it owns, as composing clears what it owns and writes its own
  /// (docs/modules/wine/registry.md § "Registry layers" - composing).
  public func overrides(_ change: RegistryOwner) -> Bool {
    switch change {
    case .value(let key, let name):
      return RegistryOwnership([self]).key(key).takes(
        0, RegistryValue(name: name, data: .string("")))
    case .key(let key):
      let changed = normalFullPath(key)
      return reach.contains { owner in
        let owned = RegistryPath.normal(owner.key)
        return RegistryPath.isAtOrUnderNormal(owned, changed)
          || (owner.isKey && RegistryPath.isAtOrUnderNormal(changed, owned))
      }
    }
  }
}

extension RegistryOwner {
  /// Whether it owns a whole key, rather than one value.
  var isKey: Bool {
    if case .key = self { true } else { false }
  }
}
