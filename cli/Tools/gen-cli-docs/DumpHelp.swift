import Foundation

/// What `wrappa --experimental-dump-help` prints: swift-argument-parser's whole command
/// tree as JSON. The format is marked experimental, so the CLI pins ArgumentParser's
/// version and a test keeps a snapshot of its shape (docs/documentation-tooling.md
/// § "CLI documentation").
struct DumpHelp: Decodable {
  var serializationVersion: Int
  var command: Command

  struct Command: Decodable {
    var commandName: String
    var abstract: String?
    var discussion: String?
    var shouldDisplay: Bool?
    var superCommands: [String]?
    var subcommands: [Command]?
    var arguments: [Argument]?
    var defaultSubcommand: String?
    var aliases: [String]?

    /// Its words from the root, `wrappa store list`.
    var path: [String] { (superCommands ?? []) + [commandName] }
    var shown: Bool { shouldDisplay ?? true }
  }

  struct Argument: Decodable {
    var kind: Kind
    var names: [Name]?
    var preferredName: Name?
    var valueName: String?
    var abstract: String?
    var discussion: String?
    var defaultValue: String?
    var allValues: [String]?
    var isOptional: Bool
    var isRepeating: Bool
    var shouldDisplay: Bool?

    enum Kind: String, Decodable {
      case positional, option, flag
    }

    var shown: Bool { shouldDisplay ?? true }
    /// Whether it's ArgumentParser's own `--help`.
    var isHelp: Bool { names?.contains { $0.kind == .long && $0.name == "help" } ?? false }
    /// Whether it's ArgumentParser's own `--version`, which it gives every command, though
    /// it's the root's (docs/cli.md § "The version").
    var isVersion: Bool {
      names?.contains { $0.kind == .long && $0.name == "version" } ?? false
    }
  }

  struct Name: Decodable, Equatable {
    var kind: Kind
    var name: String

    enum Kind: String, Decodable {
      case long, short, longWithSingleDash
    }

    var written: String {
      switch kind {
      case .long: "--\(name)"
      case .short: "-\(name)"
      case .longWithSingleDash: "-\(name)"
      }
    }
  }

  /// Every command shown, the root first, then each one's subcommands depth first.
  /// ArgumentParser's own `help` is left out.
  var commands: [Command] {
    func walk(_ command: Command) -> [Command] {
      [command]
        + (command.subcommands ?? []).filter { $0.shown && $0.commandName != "help" }
        .flatMap(walk)
    }
    return walk(command)
  }
}
