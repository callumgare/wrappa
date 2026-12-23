import Foundation
import Testing

@testable import WineKit

/// @see docs/modules/wine/registry.md § "Registry layers"
@Suite struct RegistryLayerTests {
  /// A file Wine reads that's gone isn't Wine deleting everything in it.
  @Test func aSplitRefusesWhenAComposedFileIsMissing() throws {
    let root = try TemporaryFolder()
    let prefix = try root.folder("prefix")
    try write(
      """
      WINE REGISTRY Version 2
      ;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000

      [Software\\\\Drift] 1700000000
      "Volume"=dword:00000001

      """, to: prefix.appending(path: "user.reg"))
    let layerFile = root.url.appending(path: "layers/registry.reg")
    let layer = """
      REGEDIT4

      [HKEY_CURRENT_USER\\Software\\Drift]
      "Volume"=dword:00000002

      """
    try write(layer, to: layerFile)
    var registry = try PrefixRegistry(prefix: prefix)
    let composition = try RegistryLayers.compose(
      [RegistryLayer(file: layerFile, owns: [.key(#"HKCU\Software\Drift"#)])], into: &registry)
    try registry.write(to: prefix)

    try FileManager.default.removeItem(at: prefix.appending(path: "user.reg"))
    let error = #expect(throws: WineError.self) {
      try RegistryLayers.splitIntoFiles(PrefixRegistry(prefix: prefix), from: composition)
    }
    #expect(error?.description.contains("user.reg") == true)
    #expect(try String(contentsOf: layerFile, encoding: .utf8) == layer)
  }

  /// What composing a layer overrides of a change made beneath it: a value it takes, in its
  /// key's 32-bit view too unless that's left out, and a key removed at, above or beneath
  /// one it owns; nothing else.
  /// @see docs/modules/wine/registry.md § "Registry layers" - a build's edit under a key a launch's layer owns
  @Test func aLayerOverridesWhatItOwnsBeneathIt() {
    let file = URL(fileURLWithPath: "/layer.reg")
    let layer = RegistryLayer(
      file: file,
      owns: [.key(#"HKCU\Software\Game"#), .value(key: #"HKLM\Software\Tool"#, name: "Path")])
    #expect(layer.overrides(.value(key: #"hkey_current_user\software\game\sub"#, name: "x")))
    #expect(layer.overrides(.value(key: #"HKCU\Software\Wow6432Node\Game"#, name: nil)))
    #expect(layer.overrides(.value(key: #"HKLM\Software\Tool"#, name: "path")))
    #expect(!layer.overrides(.value(key: #"HKLM\Software\Tool"#, name: "Other")))
    #expect(!layer.overrides(.value(key: #"HKCU\Software\Gamer"#, name: "x")))
    #expect(layer.overrides(.key(#"HKCU\Software\Game\Old"#)))
    #expect(layer.overrides(.key(#"HKCU\Software"#)))
    #expect(layer.overrides(.key(#"HKLM\Software"#)))
    #expect(!layer.overrides(.key(#"HKCU\Software\Other"#)))
    let without = RegistryLayer(
      file: file, owns: [.key(#"HKCU\Software\Game"#)], includes32Bit: false)
    #expect(!without.overrides(.value(key: #"HKCU\Software\Wow6432Node\Game"#, name: "x")))
  }
}
