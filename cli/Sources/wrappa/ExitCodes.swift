/// The codes every command exits with (docs/cli.md § "The `wrappa` CLI").
enum ExitCodes {
  /// It succeeded. Warnings don't change it.
  static let succeeded: Int32 = 0
  /// It failed.
  static let failed: Int32 = 1
  /// The command line was wrong. Nothing was done.
  static let usage: Int32 = 2
  /// It was stopped by a signal, and cancelled: 128 plus the signal's number, as a shell
  /// reports one (130 for Ctrl-C) (docs/cli/build.md § "Stopping a build").
  static func interrupted(by signal: Int32) -> Int32 { 128 + signal }
}
