import Foundation
import Testing
import WrappaTestSupport

// The real-Wine tests of the registry editor and wine::link (M6f), run with the rest of
// RealWineTests, in a Screen Slots login only.
extension RealWineTests {
  /// What the editor wrote is what Wine's own `reg query` reads, written with no Wine
  /// alive and through `regedit` beside a started server, text that isn't ASCII too.
  /// @see docs/modules/wine/registry.md § "Editing the registry"
  @Test func theEditorsValuesAreReadBackByWine() async throws {
    let (app, work, lines) = try await build(
      """
      USE wine
      APP --default-id=com.example.real-wine-edit
      WINE::INSTALL --version=real-1.0
      WINE::PREFIX --create
      EDIT --registry="HKCU\\Software\\WrappaTest\\Alone=written-alone"
      RUN --detach wineserver --foreground --persistent AS wineserver
      EDIT --registry="HKCU\\Software\\WrappaTest\\Beside=written-beside"
      EDIT --registry="HKCU\\Software\\WrappaTest\\Wide=written-Café-東京"
      RUN wine reg query 'HKCU\\Software\\WrappaTest'
      STOP wineserver
      RUN grep -q '"Beside"="written-beside"' SharedSupport/wine-prefix/user.reg
      LAUNCH /usr/bin/true
      """, id: "com.example.real-wine-edit")
    defer { FixtureTree.remove(work) }
    #expect(lines.contains { $0.contains("written-alone") }, "\(lines.suffix(20))")
    #expect(lines.contains { $0.contains("written-beside") }, "\(lines.suffix(20))")
    // regedit's file is UTF-16, so text that isn't ASCII survives (M6f's review). `reg
    // query` prints it in the console's code page, which can't show it, so it's read from
    // the registry Wine saved, which writes a character past ASCII as `\x` and its code.
    let user = try String(
      contentsOf: app.appending(path: "Contents/SharedSupport/wine-prefix.dmg.folder/user.reg"),
      encoding: .utf8)
    let wide = user.split(separator: "\n").first { $0.hasPrefix(#""Wide"="#) }.map(String.init)
    #expect(wide?.contains("written-Caf") == true, "\(wide ?? "no Wide")")
    #expect(wide?.lowercased().contains("6771") == true, "\(wide ?? "no Wide")")
    #expect(wide?.lowercased().contains("4eac") == true, "\(wide ?? "no Wide")")
    #expect(wide?.lowercased().contains("e9") == true, "\(wide ?? "no Wide")")
    #expect(try await Self.wineProcesses(under: work).isEmpty)
  }

  /// What a Windows program writes in a linked folder is the store's, and the prefix
  /// keeps none of it once the link is removed.
  /// @see docs/modules/wine/drives-and-links.md § "Links"
  @Test func aProgramWritesThroughALinkIntoAStore() async throws {
    let (app, work, _) = try await build(
      """
      USE wine
      APP --default-id=com.example.real-wine-link
      STORE saves --retention=session
      WINE::INSTALL --version=real-1.0
      WINE::PREFIX --create
      RUN
        wine cmd /c 'echo wrappa-saved> C:\\users\\wrappa\\Saves\\save.txt'
      WITH
        MOUNT wine::link --source=store://saves --target="C:\\users\\wrappa\\Saves"
      END
      RUN
        cp Resources/saves/save.txt Resources/saved.txt
      WITH
        MOUNT store --source=saves --target=Resources/saves
      END
      LAUNCH /usr/bin/true
      """, id: "com.example.real-wine-link")
    defer { FixtureTree.remove(work) }
    let saved = try String(
      contentsOf: app.appending(path: "Contents/Resources/saved.txt"), encoding: .utf8)
    #expect(saved.contains("wrappa-saved"))
    let packed = app.appending(path: "Contents/SharedSupport/wine-prefix.dmg.folder")
    #expect(
      !FileManager.default.fileExists(
        atPath: packed.appending(path: "drive_c/users/wrappa/Saves/save.txt").path))
    #expect(try await Self.wineProcesses(under: work).isEmpty)
  }
}
