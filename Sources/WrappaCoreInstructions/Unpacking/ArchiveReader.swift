import CWrappaSystem
import Foundation
import WrappaExtensionKit

/// A libarchive reader, open on one file, with the formats and filters wrappa's own
/// unpackers take (no external programs: no zstd, lz4 or lrzip).
final class ArchiveReader {
  let archive: OpaquePointer
  private var headers = 0

  struct Failure: Error, CustomStringConvertible {
    var message: String
    var atFirstHeader: Bool
    var description: String { message }
  }

  init(_ file: URL, raw: Bool) throws {
    guard let archive = archive_read_new() else { throw Refusal("libarchive couldn't start") }
    self.archive = archive
    for support in [
      archive_read_support_filter_gzip, archive_read_support_filter_bzip2,
      archive_read_support_filter_xz, archive_read_support_filter_lzma,
      archive_read_support_filter_compress,
    ] {
      _ = support(archive)
    }
    if raw {
      _ = archive_read_support_format_raw(archive)
    } else {
      for support in [
        archive_read_support_format_zip, archive_read_support_format_7zip,
        archive_read_support_format_rar, archive_read_support_format_rar5,
        archive_read_support_format_cab, archive_read_support_format_tar,
        archive_read_support_format_cpio, archive_read_support_format_xar,
        archive_read_support_format_iso9660,
      ] {
        _ = support(archive)
      }
    }
    let opened = file.path(percentEncoded: false).withCString {
      archive_read_open_filename(archive, $0, 1 << 16)
    }
    guard opened == WRAPPA_ARCHIVE_OK else {
      // deinit frees it.
      let message = errorText
      throw Failure(
        message: "\(file.lastPathComponent) can't be read: \(message)", atFirstHeader: true)
    }
  }

  deinit {
    archive_read_free(archive)
  }

  var errorText: String {
    archive_error_string(archive).map { String(cString: $0) } ?? "unknown error"
  }

  /// Whether a filter (a compressor) was found, for the raw format: an uncompressed file
  /// read raw is just a file, not an archive.
  var isCompressed: Bool {
    archive_filter_count(archive) > 1
      || archive_filter_code(archive, 0) != WRAPPA_ARCHIVE_FILTER_NONE
  }

  /// The next entry, or nil at the end.
  func next() throws -> Unpacker.Entry? {
    var entry: OpaquePointer?
    let status = archive_read_next_header(archive, &entry)
    headers += 1
    if status == WRAPPA_ARCHIVE_EOF { return nil }
    guard status == WRAPPA_ARCHIVE_OK || status == WRAPPA_ARCHIVE_WARN, let entry else {
      throw Failure(message: errorText, atFirstHeader: headers == 1)
    }
    let path = archive_entry_pathname_utf8(entry) ?? archive_entry_pathname(entry)
    return Unpacker.Entry(
      path: path.map { String(cString: $0) } ?? "",
      type: archive_entry_filetype(entry) & WRAPPA_AE_IFMT,
      perm: archive_entry_perm(entry) & 0o777,
      symlink: (archive_entry_symlink_utf8(entry) ?? archive_entry_symlink(entry)).map {
        String(cString: $0)
      },
      hardlink: (archive_entry_hardlink_utf8(entry) ?? archive_entry_hardlink(entry)).map {
        String(cString: $0)
      },
      size: archive_entry_size(entry))
  }

  /// Writes the current entry's data to an open file.
  func data(into descriptor: Int32) throws {
    let status = archive_read_data_into_fd(archive, descriptor)
    guard status == WRAPPA_ARCHIVE_OK || status == WRAPPA_ARCHIVE_WARN else {
      throw Refusal(errorText)
    }
  }
}
