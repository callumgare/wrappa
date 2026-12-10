import Foundation
import Security

/// What a built app is, read from it, changing nothing: its bundle id, name, entitlements
/// and executable, and, for one with wrappa's launcher, the launcher's revision and its
/// launch's plan format (docs/swift-api.md § "Reading an app").
public struct AppInfo: Sendable, Hashable {
  /// Its bundle id, `CFBundleIdentifier`.
  public var id: String?
  /// Its name, `CFBundleName`.
  public var name: String?
  /// The entitlements it's signed with, the keys set to `true`, sorted; none for an app
  /// that isn't signed.
  public var entitlements: [String]
  public var executable: Executable
  /// The plan format of its launch (`wrappa-plan/1`), for one with wrappa's launcher.
  public var planFormat: String?

  /// An app's executable.
  public enum Executable: Sendable, Hashable {
    /// wrappa's launcher, of a revision.
    case launcher(revision: String)
    /// Another program, as `APP --executable` names it, its path from `Contents/`.
    case program(String)
  }

  /// Reads the app at a URL. Something that isn't an app (no `Contents/Info.plist`, or
  /// one that isn't a dictionary) throws `invalid-request`.
  public init(at app: URL) throws {
    let file = app.appending(path: "Contents/Info.plist")
    guard let data = try? Data(contentsOf: file),
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any]
    else {
      throw WrappaError(
        code: .invalidRequest,
        summary: "\(app.path(percentEncoded: false)) isn't an app: it has no Contents/Info.plist")
    }
    id = plist["CFBundleIdentifier"] as? String
    name = plist["CFBundleName"] as? String
    let program = plist["CFBundleExecutable"] as? String ?? ""
    if program == Builder.launcherName, let revision = plist["WrappaLauncherRevision"] as? String {
      executable = .launcher(revision: revision)
      planFormat = Self.planFormat(of: app) ?? plist["WrappaPlanFormat"] as? String
    } else {
      executable = .program("MacOS/\(program)")
      planFormat = nil
    }
    entitlements = Self.entitlements(of: app)
  }

  /// The format its `launch.json` gives.
  private static func planFormat(of app: URL) -> String? {
    let file = app.appending(path: "Contents/Resources/wrappa/launch.json")
    guard let data = try? Data(contentsOf: file),
      let launch = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    return launch["format"] as? String
  }

  /// The entitlements the app's signature carries, read with `SecStaticCode`.
  private static func entitlements(of app: URL) -> [String] {
    var code: SecStaticCode?
    guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code
    else { return [] }
    var information: CFDictionary?
    guard
      SecCodeCopySigningInformation(
        code, SecCSFlags(rawValue: kSecCSRequirementInformation), &information)
        == errSecSuccess,
      let information = information as? [String: Any],
      let entitlements = information[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
    else { return [] }
    return entitlements.filter { ($0.value as? Bool) == true }.map(\.key).sorted()
  }
}
