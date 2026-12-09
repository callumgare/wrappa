import ArgumentParser
import Foundation

/// The `wrappa` command. Every command parses its arguments, calls the package and
/// prints what comes back. See docs/cli.md.
struct WrappaCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "wrappa",
    abstract: "Builds macOS apps from Wrappfiles.",
    subcommands: [
      Lint.self, Plan.self, Build.self, Fmt.self, Store.self, Clean.self, Hash.self, Module.self,
    ]
  )
}

/// What a command that isn't written yet does: says so, and fails.
protocol NotImplemented: ParsableCommand {}

extension NotImplemented {
  func run() throws {
    FileHandle.standardError.write(Data("error: not implemented\n".utf8))
    throw ExitCode(ExitCodes.failed)
  }
}

struct Lint: NotImplemented {
  static let configuration = CommandConfiguration(
    abstract: "Checks a Wrappfile, planning its target, without building it.")
  @Argument(parsing: .captureForPassthrough) var arguments: [String] = []
}

struct Plan: NotImplemented {
  static let configuration = CommandConfiguration(
    abstract: "Prints what building a stage would run.")
  @Argument(parsing: .captureForPassthrough) var arguments: [String] = []
}

struct Build: NotImplemented {
  static let configuration = CommandConfiguration(abstract: "Builds a stage into an app.")
  @Argument(parsing: .captureForPassthrough) var arguments: [String] = []
}

struct Fmt: NotImplemented {
  static let configuration = CommandConfiguration(abstract: "Writes Wrappfiles in the one style.")
  @Argument(parsing: .captureForPassthrough) var arguments: [String] = []
}

struct Store: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Lists and removes stores.", subcommands: [List.self, Remove.self])

  struct List: NotImplemented {
    static let configuration = CommandConfiguration(abstract: "Lists the stores on the Mac.")
  }

  struct Remove: NotImplemented {
    static let configuration = CommandConfiguration(abstract: "Removes a store.")
    @Argument(parsing: .captureForPassthrough) var arguments: [String] = []
  }
}

struct Clean: ParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Removes what builds keep.", subcommands: [Layers.self])

  struct Layers: NotImplemented {
    static let configuration = CommandConfiguration(
      abstract: "Removes every layer, or prunes them.")
    @Argument(parsing: .captureForPassthrough) var arguments: [String] = []
  }
}

struct Hash: NotImplemented {
  static let configuration = CommandConfiguration(
    abstract: "Prints a folder's or file's checksum, for ADD --checksum.")
  @Argument(parsing: .captureForPassthrough) var arguments: [String] = []
}

/// Its arguments pass through untouched: the module's params come before the tool's
/// name, and what follows is parsed by the tool's own signature (docs/cli.md § "wrappa module").
struct Module: NotImplemented {
  static let configuration = CommandConfiguration(abstract: "Runs a module's tool.")
  @Argument(parsing: .captureForPassthrough) var arguments: [String] = []
}
