import Foundation
import Testing
import WrappaTestSupport

@Suite struct ProcessesTests {
  @Test func listsWhatABinaryLinks() async throws {
    let libraries = try await linkedLibraries(of: URL(fileURLWithPath: "/bin/ls"))
    #expect(libraries.contains("/usr/lib/libSystem.B.dylib"))
    #expect(libraries.allSatisfy { $0.hasPrefix("/") })
  }

  @Test func readsAProgramsOutputAndStatus() async throws {
    let result = try await runProgram("/bin/sh", ["-c", "echo out; echo err >&2; exit 3"])
    #expect(result.status == 3)
    #expect(result.output == "out\n")
    #expect(result.errorOutput == "err\n")
  }
}
