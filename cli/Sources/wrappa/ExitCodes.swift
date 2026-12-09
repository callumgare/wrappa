/// The codes every command exits with (docs/cli.md § "The `wrappa` CLI").
enum ExitCodes {
  /// It succeeded. Warnings don't change it.
  static let succeeded: Int32 = 0
  /// It failed.
  static let failed: Int32 = 1
  /// The command line was wrong. Nothing was done.
  static let usage: Int32 = 2
}
