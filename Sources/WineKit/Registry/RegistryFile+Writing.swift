import Foundation

// Writing a `.reg` file, in its own dialect.
extension RegistryFile {
  /// The file's text, in its own dialect. A Version 5.00 file is written as UTF-8 text;
  /// `data` writes it as regedit writes one, UTF-16 with its byte-order mark.
  public var text: String {
    var out: String
    let wine: Bool
    let wide = dialect == .regedit5
    switch dialect {
    case .wine(let header):
      wine = true
      out = "WINE REGISTRY Version 2\n" + header
      if !header.isEmpty && !header.hasSuffix("\n\n") { out += "\n" }
    case .regedit4:
      wine = false
      out = "REGEDIT4\n\n"
    case .regedit5:
      wine = false
      out = "Windows Registry Editor Version 5.00\n\n"
    }
    for entry in entries {
      switch entry {
      case .deleteKey(let path):
        out += "[-\(path)]\n\n"
      case .key(let key):
        out += "[\(wine ? RegistryText.escape(key.path) : key.path)]"
        if let stamp = key.stamp { out += " \(stamp)" }
        out += "\n"
        for note in key.notes { out += note + "\n" }
        for value in key.values {
          out += RegistryText.valueText(value, wine: wine, wide: wide) + "\n"
        }
        out += "\n"
      }
    }
    return out
  }

  /// The file's bytes: UTF-16 with its byte-order mark for Version 5.00, UTF-8 otherwise.
  public var data: Data {
    if dialect == .regedit5 {
      var data = Data([0xFF, 0xFE])
      data.append(
        text.replacingOccurrences(of: "\n", with: "\r\n").data(using: .utf16LittleEndian)!)
      return data
    }
    return Data(text.utf8)
  }

  /// Writes the file whole: to a temporary file beside it, renamed over it.
  public func write(to url: URL) throws {
    let temporary = url.deletingLastPathComponent()
      .appending(path: ".\(url.lastPathComponent).\(UUID().uuidString).tmp")
    try data.write(to: temporary)
    do {
      _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
    } catch {
      if !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
        try FileManager.default.moveItem(at: temporary, to: url)
      } else {
        try? FileManager.default.removeItem(at: temporary)
        throw error
      }
    }
  }
}
