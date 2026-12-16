import Foundation
import Testing

@testable import WineKit

/// A prefix's registry has tens of thousands of values, every one of which composing,
/// splitting and packing look at, so each must cost next to nothing: a lookup by key, and
/// what the layers own worked out once a key. Bounds far above what that takes, and far
/// below what looking at every value against every rule took (a minute, in a debug build).
@Suite struct RegistryLayerScaleTests {
  /// A `system.reg` the size of a fresh prefix's: 17,500 keys and 35,000 values, some
  /// beneath per-session keys.
  static func largeRegistry() throws -> PrefixRegistry {
    var text = "WINE REGISTRY Version 2\n;; All keys relative to \\\\Machine\n\n#arch=win64\n\n"
    for index in 0..<17_000 {
      text += "[Software\\\\Classes\\\\Thing\(index / 100)\\\\Key\(index)] 1700000000\n"
      text += "\"Name\"=\"value \(index)\"\n\"Count\"=dword:0000000\(index % 10)\n\n"
    }
    for index in 0..<500 {
      text += "[System\\\\ControlSet001\\\\Enum\\\\PCI\\\\Device\(index)] 1700000000\n"
      text += "\"Driver\"=\"pci\"\n\"Slot\"=dword:00000001\n\n"
    }
    return PrefixRegistry(files: [.machine: try RegistryFile(text: text)])
  }

  @Test func composingSplittingAndPackingALargeRegistryIsQuick() throws {
    let root = try TemporaryFolder()
    let identity = root.url.appending(path: "identity.reg")
    try write(
      "REGEDIT4\n\n[HKEY_LOCAL_MACHINE\\Software\\Microsoft\\Cryptography]\n\"MachineGuid\"=\"a\"\n",
      to: identity)
    let app = root.url.appending(path: "app.reg")
    try write(
      "REGEDIT4\n\n[HKEY_LOCAL_MACHINE\\Software\\Classes\\Thing3]\n\"Mine\"=\"1\"\n", to: app)
    let layers = [
      RegistryLayer(
        file: identity,
        owns: [.value(key: #"HKLM\Software\Microsoft\Cryptography"#, name: "MachineGuid")]),
      RegistryLayer(file: app, owns: [.key(#"HKLM\Software\Classes\Thing3"#)]),
    ]
    let registry = try Self.largeRegistry()
    let clock = ContinuousClock()
    let elapsed = try clock.measure {
      var composed = registry
      let composition = try RegistryLayers.compose(layers, into: &composed)
      #expect(composition.owned.count == 2)
      let (splits, _) = RegistryLayers.split(composed, from: composition)
      #expect(splits.isEmpty)
      RegistryLayers.clear(layers, in: &composed)
      var packed = registry
      PerSessionKeys.removeForPacking(from: &packed, home: "/Users/someone")
      #expect(packed.allKeys.count == 17_000)
    }
    #expect(elapsed < .seconds(20))
  }
}
