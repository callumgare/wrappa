import Foundation

/// What a Mach-O file's load commands say it loads: for each architecture's slice, the
/// libraries it names and the folders `@rpath` is looked up in
/// (docs/isolation.md § "How one is resolved" - the libraries it loads, read from its
/// load commands). Only the headers are read, never the whole file.
package enum MachO {
  package struct Slice: Sendable, Hashable {
    /// Each library as its load command names it (`@rpath/libssl.3.dylib`).
    package var libraries: [String]
    /// Each `LC_RPATH`, as written (`@loader_path/../lib`).
    package var rpaths: [String]
  }

  /// Every 64-bit slice of a Mach-O file, a universal binary's each; none for a file that
  /// isn't one.
  package static func slices(of url: URL) -> [Slice] {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
    defer { try? handle.close() }
    guard let magic = read(handle, at: 0, count: 8), magic.count == 8 else { return [] }
    switch magic.uint32(at: 0, bigEndian: true) {
    case 0xcafe_babe, 0xcafe_babf:
      // A universal binary: big-endian `fat_arch` (or `fat_arch_64`) entries.
      let wide = magic.uint32(at: 0, bigEndian: true) == 0xcafe_babf
      let count = Int(magic.uint32(at: 4, bigEndian: true))
      // Java's class files share the magic, with a version where the count is.
      guard count > 0, count < 32 else { return [] }
      let entrySize = wide ? 32 : 20
      // A file cut short has fewer entries than it says: it's no Mach-O.
      guard let table = read(handle, at: 8, count: count * entrySize),
        table.count == count * entrySize
      else { return [] }
      var slices: [Slice] = []
      for index in 0..<count {
        let base = index * entrySize
        let offset =
          wide
          ? table.uint64(at: base + 8, bigEndian: true)
          : UInt64(table.uint32(at: base + 8, bigEndian: true))
        if let slice = thin(handle, at: offset) { slices.append(slice) }
      }
      return slices
    default:
      return thin(handle, at: 0).map { [$0] } ?? []
    }
  }

  /// Whether a file is a Mach-O that links a library, in any slice.
  package static func links(_ url: URL, library: String) -> Bool {
    slices(of: url).contains { $0.libraries.contains(library) }
  }

  private static let loadDylib: UInt32 = 0xc
  private static let loadWeakDylib: UInt32 = 0x8000_0018
  private static let reexportDylib: UInt32 = 0x8000_001f
  private static let lazyLoadDylib: UInt32 = 0x20
  private static let loadUpwardDylib: UInt32 = 0x8000_0023
  private static let rpath: UInt32 = 0x8000_001c

  /// One 64-bit Mach-O at an offset: its header, then its load commands.
  private static func thin(_ handle: FileHandle, at offset: UInt64) -> Slice? {
    // An offset past any file there could be, which `offset + 32` would overflow.
    guard offset < UInt64(Int64.max) - 32, let header = read(handle, at: offset, count: 32),
      header.count == 32,
      header.uint32(at: 0, bigEndian: false) == 0xfeed_facf
    else { return nil }
    let size = Int(header.uint32(at: 20, bigEndian: false))
    guard size > 0, size < 16 << 20, let commands = read(handle, at: offset + 32, count: size),
      commands.count == size
    else { return nil }
    var slice = Slice(libraries: [], rpaths: [])
    var position = 0
    let count = Int(header.uint32(at: 16, bigEndian: false))
    for _ in 0..<count {
      guard position + 8 <= size else { break }
      let command = commands.uint32(at: position, bigEndian: false)
      let length = Int(commands.uint32(at: position + 4, bigEndian: false))
      guard length >= 8, position + length <= size else { break }
      switch command {
      case loadDylib, loadWeakDylib, reexportDylib, lazyLoadDylib, loadUpwardDylib, rpath:
        guard length >= 12 else { break }
        let nameOffset = Int(commands.uint32(at: position + 8, bigEndian: false))
        guard nameOffset < length else { break }
        let bytes = commands[
          (commands.startIndex + position + nameOffset)..<(commands.startIndex + position + length)]
        let name = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        if command == rpath { slice.rpaths.append(name) } else { slice.libraries.append(name) }
      default:
        break
      }
      position += length
    }
    return slice
  }

  private static func read(_ handle: FileHandle, at offset: UInt64, count: Int) -> Data? {
    do {
      try handle.seek(toOffset: offset)
      return try handle.read(upToCount: count)
    } catch {
      return nil
    }
  }
}

extension Data {
  fileprivate func uint32(at offset: Int, bigEndian: Bool) -> UInt32 {
    var value: UInt32 = 0
    for index in 0..<4 {
      let byte = UInt32(self[startIndex + offset + index])
      value |= bigEndian ? byte << (8 * (3 - index)) : byte << (8 * index)
    }
    return value
  }

  fileprivate func uint64(at offset: Int, bigEndian: Bool) -> UInt64 {
    let high = UInt64(uint32(at: offset, bigEndian: bigEndian))
    let low = UInt64(uint32(at: offset + 4, bigEndian: bigEndian))
    return bigEndian ? high << 32 | low : low << 32 | high
  }
}
