import Testing

@testable import WrappaPlanner

/// @see docs/modules/overview.md § "Its name"
@Suite struct FileModuleNameTests {
  @Test(
    arguments: [
      ("wine.wap", "wine"), ("Wine.WAP", "wine"), ("wine", "wine"), ("helpers.txt", "helpers.txt"),
      ("2d.wap", nil),
      ("app.wap", nil), ("app", nil),
    ] as [(String, String?)])
  func aModuleIsNamedForItsFile(file: String, name: String?) {
    #expect(Program.fileModuleName(file) == name)
  }
}
