import Foundation
import Testing

@testable import WineKit

/// @see docs/modules/wine.md § "Registry layers"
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
}
