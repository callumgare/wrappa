import ArgumentParser
import Foundation
import Wrappa

struct Clean: CommandGroup {
  static let configuration = CommandConfiguration(
    abstract: "Removes what builds keep.", subcommands: [Layers.self])

  /// docs/cli/clean.md § "wrappa clean layers"
  struct Layers: WrappaRunnable {
    static let configuration = CommandConfiguration(
      abstract: "Removes every layer, or prunes them.")
    @Flag(help: "Remove only the layers the pruning policy would.") var prune = false

    func execute() async throws {
      let wrappa = try makeWrappa()
      let prune = self.prune
      try await reportingFailure {
        if prune {
          _ = try await wrappa.layers.prune(.standard)
        } else {
          try await wrappa.layers.removeAll()
        }
      }
    }
  }
}
