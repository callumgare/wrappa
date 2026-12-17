import Foundation

/// A fake `hdiutil` and `diskutil`, `/bin/sh` scripts in a folder of their own, for
/// testing detaching without attaching anything.
///
/// What's attached is a list in `devices` beside them, a line each,
/// `<whole device>|<image path>|<mount point>` (the mount point may be empty, as for an
/// APFS image's synthesized container). `hdiutil info -plist` lists it as `hdiutil`
/// does, the volume as `<device>s1`; `hdiutil detach <device>` (with `-force` or not)
/// takes it off the list. `diskutil unmountDisk` succeeds and leaves the device
/// attached, as an unmount does; `diskutil eject` fails. Flags, files beside them:
/// `info-fails` makes `hdiutil info` fail; `detach-refused` makes `hdiutil detach` fail
/// as a busy volume does; `detach-lies` makes it succeed and leave the device attached;
/// `eject-works` makes `diskutil eject` take the device off the list. Each call is
/// logged to `calls.log` as `<tool> <arguments>`.
public final class FakeDiskTools {
  public let folder: URL

  public init(in folder: URL) throws {
    self.folder = folder
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let remove = """
      remove() {
        grep -v "^$1|" "$here/devices" > "$here/devices.new"
        mv "$here/devices.new" "$here/devices"
      }
      """
    let hdiutil = """
      #!/bin/sh
      here=$(dirname "$0")
      echo "hdiutil $*" >> "$here/calls.log"
      \(remove)
      case "$1" in
        info)
          if [ -f "$here/info-fails" ]; then echo "hdiutil: info failed" >&2; exit 1; fi
          printf '<?xml version="1.0" encoding="UTF-8"?>\\n<plist version="1.0"><dict><key>images</key><array>\\n'
          while IFS='|' read -r dev image mount; do
            [ -n "$dev" ] || continue
            printf '<dict><key>image-path</key><string>%s</string><key>system-entities</key><array>' "$image"
            printf '<dict><key>dev-entry</key><string>%s</string></dict>' "$dev"
            if [ -n "$mount" ]; then
              printf '<dict><key>dev-entry</key><string>%ss1</string><key>mount-point</key><string>%s</string></dict>' "$dev" "$mount"
            fi
            printf '</array></dict>\\n'
          done < "$here/devices"
          printf '</array></dict></plist>\\n'
          exit 0 ;;
        detach)
          if [ -f "$here/detach-refused" ]; then
            echo "hdiutil: couldn't unmount \\"$2\\" - Resource busy" >&2; exit 16
          fi
          [ -f "$here/detach-lies" ] || remove "$2"
          exit 0 ;;
      esac
      exit 1

      """
    let diskutil = """
      #!/bin/sh
      here=$(dirname "$0")
      echo "diskutil $*" >> "$here/calls.log"
      \(remove)
      case "$1" in
        unmountDisk) exit 0 ;;
        eject) [ -f "$here/eject-works" ] || exit 1
               remove "$2"; exit 0 ;;
      esac
      exit 1

      """
    for (name, text) in [("hdiutil", hdiutil), ("diskutil", diskutil)] {
      let url = folder.appending(path: name)
      try text.write(to: url, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
    try Data().write(to: devicesFile)
  }

  public var hdiutil: String { folder.appending(path: "hdiutil").path(percentEncoded: false) }
  public var diskutil: String { folder.appending(path: "diskutil").path(percentEncoded: false) }
  /// An attach lock of their own, so a test never waits on a real image's attach.
  public var attachLock: String {
    folder.appending(path: "attach.lock").path(percentEncoded: false)
  }

  var devicesFile: URL { folder.appending(path: "devices") }

  /// Lists a device as attached from an image, mounted at a folder or not.
  public func attach(device: String, image: URL, mountPoint: URL?) throws {
    let line =
      "\(device)|\(image.path(percentEncoded: false))|\(mountPoint?.path(percentEncoded: false) ?? "")\n"
    let handle = try FileHandle(forWritingTo: devicesFile)
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(line.utf8))
  }

  /// The devices listed as attached.
  public var devices: [String] {
    let text = (try? String(contentsOf: devicesFile, encoding: .utf8)) ?? ""
    return text.split(separator: "\n").compactMap {
      $0.split(separator: "|").first.map(String.init)
    }
  }

  /// Turns a flag on or off.
  public func set(_ flag: String, _ on: Bool = true) {
    let file = folder.appending(path: flag)
    if on {
      FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: Data())
    } else {
      try? FileManager.default.removeItem(at: file)
    }
  }

  /// The calls made, in order, as `<tool> <arguments>`.
  public var calls: [String] {
    let text =
      (try? String(contentsOf: folder.appending(path: "calls.log"), encoding: .utf8)) ?? ""
    return text.split(separator: "\n").map(String.init)
  }
}
