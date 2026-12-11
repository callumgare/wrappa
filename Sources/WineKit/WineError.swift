import Foundation

/// Why `WineKit` couldn't do something, worded to be shown as it is.
public struct WineError: Error, CustomStringConvertible, Equatable, Sendable {
  /// What went wrong, as a sentence to show.
  public var message: String

  /// An error saying `message`.
  public init(_ message: String) {
    self.message = message
  }

  /// The message.
  public var description: String { message }
}
