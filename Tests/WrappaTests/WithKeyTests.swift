import Testing
import WrappaTestSupport

@testable import Wrappa

/// What a step's `WITH` adds to its layer key.
@Suite struct WithKeyTests {
  /// An `ON` of a `WITH` that only triggers signals changes nothing a step makes, so it's
  /// left out of the step's key; one that decides how the step ends is in it.
  /// @see docs/building/what-builds-keep.md § "What makes a step run again"
  @Test func aWithsReportsAreLeftOutOfTheKeyAndItsCommandsAreIn() async throws {
    let bench = try Bench("with-key")
    defer { bench.remove() }
    func outcome(_ number: Int, _ with: String) async throws -> String? {
      try bench.write(
        """
        APP --default-id=com.example.with-key
        SIGNAL said ON MANUAL TRIGGER
        RUN
          echo hello
        \(with)END
        LAUNCH /usr/bin/true
        """, to: "app.wap")
      return try await bench.build(bench.request(allowing: false), number).outcomes[3]
    }
    #expect(try await outcome(1, "") == "ran")
    let report = "WITH\n  ON OUTPUT CONTAINS \"hello\" THEN TRIGGER said\n"
    #expect(try await outcome(2, report) == "restored")
    let stop = report + "  ON EXIT --when=${event.code == 3} THEN STOP\n"
    #expect(try await outcome(3, stop) == "ran")
    #expect(try await outcome(4, stop) == "restored")
    #expect(try await outcome(5, stop.replacing("== 3", with: "== 4")) == "ran")
  }

  /// What a `STOP`'s signal hears is in the key too, and so is the `ON` that triggers it.
  /// @see docs/building/what-builds-keep.md § "What makes a step run again"
  @Test func whatLeadsToAWithsCommandIsInTheKey() async throws {
    let bench = try Bench("with-key-chain")
    defer { bench.remove() }
    func outcome(_ number: Int, process: String) async throws -> String? {
      try bench.write(
        """
        APP --default-id=com.example.with-key-chain
        SIGNAL done ON MANUAL TRIGGER
        SIGNAL found ON PROCESS --named=\(process) --start
        ON SIGNAL found THEN TRIGGER done
        RUN
          echo hello
        WITH
          ON SIGNAL done THEN STOP
        END
        LAUNCH /usr/bin/true
        """, to: "app.wap")
      return try await bench.build(bench.request(allowing: false), number).outcomes[5]
    }
    #expect(try await outcome(1, process: "one") == "ran")
    #expect(try await outcome(2, process: "one") == "restored")
    #expect(try await outcome(3, process: "two") == "ran")
  }
}
