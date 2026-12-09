import WrappaExtensionKit

extension Planning {
  /// What allowing anything warns of: `*` allows any request, or any path, and then
  /// they aren't checked (docs/isolation.md § "Allowed requests", § "Allowed paths").
  static func accessWarnings(_ access: Access) -> [Problem] {
    var warnings: [Problem] = []
    if access.allowsAnyRequest {
      warnings.append(
        Problem(
          check: "any-request-allowed",
          message: "any request may be made: requests aren't being checked", location: nil))
    }
    if access.allowsAnyPath {
      warnings.append(
        Problem(
          check: "any-path-allowed",
          message: "any path outside the app may be read: paths aren't being checked",
          location: nil))
    }
    return warnings
  }
}
