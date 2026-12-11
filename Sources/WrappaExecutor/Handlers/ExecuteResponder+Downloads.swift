import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

// What an execute step's download is fetched by
// (docs/extensions/extension-protocol.md § "`download`: getting a file").
extension ExecuteResponder {
  /// Whether a path is a URL an unlisted download may be: any with a scheme but a stage's
  /// or a store's.
  static func isURL(_ path: String) -> Bool {
    let lower = path.lowercased()
    return path.contains("://") && !lower.hasPrefix("stage://") && !lower.hasPrefix("store://")
  }

  /// A path as a download is fetched by: one of the Mac's written in full from the use's
  /// folder, any other as it is.
  static func full(_ path: String, folder: URL?) -> String {
    guard let folder, !path.contains("://") else { return path }
    return HostPath.full(path, folder: folder)
  }

  /// The headers a download is sent: a declared one's, as planned; an unlisted one's,
  /// none (docs/extensions/extension-protocol.md § "A download's headers").
  static func headers(of declared: JSONValue?) -> [String: String] {
    (declared?["headers"]?.objectValue ?? [:]).compactMapValues(\.stringValue)
  }
}
