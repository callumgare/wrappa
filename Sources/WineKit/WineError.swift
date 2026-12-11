import Foundation

/// Why `WineKit` couldn't do something, worded to be shown as it is.
public struct WineError: Error, CustomStringConvertible, Equatable, Sendable {
  public var message: String

  public init(_ message: String) {
    self.message = message
  }

  public var description: String { message }
}
