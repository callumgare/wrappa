import Foundation
import Testing
import WrappaTestSupport

@Suite struct ProcessesTests {
  @Test func listsWhatABinaryLinks() throws {
    let libraries = try linkedLibraries(of: URL(fileURLWithPath: "/bin/ls"))
    #expect(libraries.contains("/usr/lib/libSystem.B.dylib"))
    #expect(libraries.allSatisfy { $0.hasPrefix("/") })
  }

  @Test func readsAProgramsOutputAndStatus() throws {
    let result = try runProgram("/bin/sh", ["-c", "echo out; echo err >&2; exit 3"])
    #expect(result.status == 3)
    #expect(result.output == "out\n")
    #expect(result.errorOutput == "err\n")
  }
}
