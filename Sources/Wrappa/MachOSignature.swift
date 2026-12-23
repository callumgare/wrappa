import Foundation
import Security

/// A Mach-O file's own code signature, read from its `LC_CODE_SIGNATURE` blob rather than
/// by running `codesign` for each file: whether it's signed ad hoc, and with which
/// entitlements (docs/internals/building.md § "Signing the app" - one already signed ad hoc with exactly the
/// entitlements it would be given is left as it is).
enum MachOSignature {
  /// Reads `count` bytes at an offset, or nil past the file's end.
  typealias Reader = (_ offset: Int, _ count: Int) -> [UInt8]?

  /// The entitlements a Mach-O file is signed ad hoc with, the keys set to `true`, when
  /// every architecture in it is signed ad hoc by `codesign` with the same ones; nil when
  /// it isn't Mach-O, isn't signed, is signed with an identity, or was signed by the
  /// linker alone (which can carry no entitlements, and seals nothing of a bundle's), or
  /// has an entitlement that isn't `true`.
  static func adHocEntitlements(of file: URL) -> Set<String>? {
    reading(file) { read in
      guard let slices = slices(read) else { return nil }
      var found: Set<String>?
      for slice in slices {
        guard let signed = sliceSignature(read, at: slice), signed.flags & adHoc != 0 else {
          return nil
        }
        if let found, found != signed.entitlements { return nil }
        found = signed.entitlements
      }
      return found
    }
  }

  /// Whether every architecture of a Mach-O file is signed by `codesign`, ad hoc or with an
  /// identity, not by the linker alone.
  static func isSignedByCodesign(_ file: URL) -> Bool {
    reading(file) { read in
      guard let slices = slices(read), !slices.isEmpty else { return false }
      return slices.allSatisfy { sliceSignature(read, at: $0) != nil }
    } ?? false
  }

  /// Reads a file's headers and signature through `body`, never the whole of it, as a
  /// library can be hundreds of megabytes.
  private static func reading<T>(_ file: URL, _ body: (Reader) -> T?) -> T? {
    guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
    defer { try? handle.close() }
    let read: Reader = { offset, count in
      guard offset >= 0, count >= 0, count < 64 << 20,
        (try? handle.seek(toOffset: UInt64(offset))) != nil,
        let data = try? handle.read(upToCount: count), data.count == count
      else { return nil }
      return [UInt8](data)
    }
    return body(read)
  }

  /// Whether a Mach-O file is a library or a plug-in, not a program: no architecture of it
  /// is `MH_EXECUTE`. codesign puts entitlements in a program only, so a library signed with
  /// some has none (docs/cli/build.md § "Signing" - a library is given none).
  static func isLibrary(_ file: URL) -> Bool {
    reading(file) { read in isLibrary(read) } ?? false
  }

  private static func isLibrary(_ read: Reader) -> Bool {
    guard let slices = slices(read), !slices.isEmpty else { return false }
    for slice in slices {
      // The header's magic says its byte order; its file type follows the CPU's type and
      // subtype.
      guard let header = read(slice, 16), let magic = bigEndian(header, 0) else { return false }
      let fileType: UInt32?
      switch magic {
      case 0xfeed_face, 0xfeed_facf: fileType = bigEndian(header, 12)
      case 0xcefa_edfe, 0xcffa_edfe: fileType = littleEndian(header, 12)
      default: return false
      }
      guard let fileType, fileType != executeFileType else { return false }
    }
    return true
  }

  private static let executeFileType: UInt32 = 0x2

  /// Whether a file's signature still matches its contents, every architecture of it,
  /// checked in-process with the Security framework: one changed since it was signed (by
  /// a `RUN` or an `EDIT`) isn't (docs/internals/building.md § "Signing the app" - only one whose signature is
  /// still valid is left as it is).
  static func isValid(_ file: URL) -> Bool {
    var code: SecStaticCode?
    guard SecStaticCodeCreateWithPath(file as CFURL, [], &code) == errSecSuccess, let code
    else { return false }
    let flags = SecCSFlags(
      rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
    return SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
  }

  /// Where each architecture's Mach-O starts: one at 0 in a thin file, each in a
  /// universal file's table (with 32- or 64-bit offsets).
  private static func slices(_ read: Reader) -> [Int]? {
    guard let bytes = read(0, 8), let magic = bigEndian(bytes, 0) else { return nil }
    let entry: Int
    switch magic {
    case 0xcafe_babe: entry = 20
    case 0xcafe_babf: entry = 32
    default: return [0]
    }
    let count = Int(bigEndian(bytes, 4) ?? 0)
    guard count > 0, count < 20, let table = read(0, 8 + count * entry) else { return nil }
    var slices: [Int] = []
    for index in 0..<count {
      let at = 8 + index * entry + 8
      if entry == 20 {
        guard let offset = bigEndian(table, at) else { return nil }
        slices.append(Int(offset))
      } else {
        guard let high = bigEndian(table, at), let low = bigEndian(table, at + 4) else {
          return nil
        }
        slices.append(Int(UInt64(high) << 32 | UInt64(low)))
      }
    }
    return slices
  }

  private static let codeSignature: UInt32 = 0x1d
  private static let superBlob: UInt32 = 0xfade_0cc0
  private static let codeDirectory: UInt32 = 0xfade_0c02
  private static let entitlementsBlob: UInt32 = 0xfade_7171
  private static let adHoc: UInt32 = 0x2
  private static let linkerSigned: UInt32 = 0x2_0000

  /// One architecture's `codesign` signature, from its superblob: the code directory's
  /// flags, and the entitlements slot; nil when it isn't signed, or the linker alone
  /// signed it.
  private static func sliceSignature(_ read: Reader, at slice: Int) -> (
    flags: UInt32, entitlements: Set<String>
  )? {
    guard let signature = signature(read, at: slice),
      bigEndian(signature, 0) == superBlob, let count = bigEndian(signature, 8)
    else { return nil }
    var flags: UInt32?
    var entitlements: Set<String> = []
    for index in 0..<min(Int(count), 64) {
      let entry = 12 + index * 8
      guard let type = bigEndian(signature, entry), let offset = bigEndian(signature, entry + 4)
      else { return nil }
      let blob = Int(offset)
      if type == 0 {
        guard bigEndian(signature, blob) == codeDirectory else { return nil }
        flags = bigEndian(signature, blob + 12)
      } else if type == 5 {
        guard let found = blobEntitlements(signature, at: blob) else { return nil }
        entitlements = found
      }
    }
    guard let flags, flags & linkerSigned == 0 else { return nil }
    return (flags, entitlements)
  }

  /// The bytes of an architecture's `LC_CODE_SIGNATURE`, found among its load commands.
  private static func signature(_ read: Reader, at slice: Int) -> [UInt8]? {
    guard let start = read(slice, 32) else { return nil }
    let header: Int
    switch littleEndian(start, 0) {
    case 0xfeed_facf: header = 32
    case 0xfeed_face: header = 28
    default: return nil
    }
    guard let commands = littleEndian(start, 16), let size = littleEndian(start, 20),
      let bytes = read(slice + header, Int(size))
    else { return nil }
    var at = 0
    for _ in 0..<min(Int(commands), 10_000) {
      guard let command = littleEndian(bytes, at), let length = littleEndian(bytes, at + 4),
        length >= 8
      else { return nil }
      if command == codeSignature {
        guard let offset = littleEndian(bytes, at + 8), let count = littleEndian(bytes, at + 12)
        else { return nil }
        return read(slice + Int(offset), Int(count))
      }
      at += Int(length)
    }
    return nil
  }

  /// The keys of an embedded entitlements blob's property list, each `true`; nil when one
  /// isn't, or the blob can't be read.
  private static func blobEntitlements(_ bytes: [UInt8], at blob: Int) -> Set<String>? {
    guard bigEndian(bytes, blob) == entitlementsBlob, let length = bigEndian(bytes, blob + 4),
      length >= 8, blob + Int(length) <= bytes.count,
      let plist = try? PropertyListSerialization.propertyList(
        from: Data(bytes[(blob + 8)..<(blob + Int(length))]), format: nil) as? [String: Any]
    else { return nil }
    var keys: Set<String> = []
    for (key, value) in plist {
      guard (value as? Bool) == true else { return nil }
      keys.insert(key)
    }
    return keys
  }

  private static func bigEndian(_ bytes: [UInt8], _ at: Int) -> UInt32? {
    guard at >= 0, at + 4 <= bytes.count else { return nil }
    return UInt32(bytes[at]) << 24 | UInt32(bytes[at + 1]) << 16 | UInt32(bytes[at + 2]) << 8
      | UInt32(bytes[at + 3])
  }

  private static func littleEndian(_ bytes: [UInt8], _ at: Int) -> UInt32? {
    bigEndian(bytes, at)?.byteSwapped
  }
}
