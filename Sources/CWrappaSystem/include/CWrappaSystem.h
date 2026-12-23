// The parts of macOS's own C libraries wrappa uses that the SDK has no headers or
// Swift overlay for. Every library here is in /usr/lib, so the launcher may link it
// (docs/architecture.md § "The targets").
#ifndef CWRAPPA_SYSTEM_H
#define CWRAPPA_SYSTEM_H

#include <stdint.h>
#include <sys/types.h>

// libarchive: macOS ships the library (/usr/lib/libarchive.2.dylib) but not its headers,
// so the functions wrappa's unpackers call are declared here by hand, as libarchive's
// archive.h and archive_entry.h declare them (libarchive 3.x; its ABI has been stable
// for years, and a test unpacks every format).
struct archive;
struct archive_entry;

#define WRAPPA_ARCHIVE_EOF 1
#define WRAPPA_ARCHIVE_OK 0
#define WRAPPA_ARCHIVE_RETRY (-10)
#define WRAPPA_ARCHIVE_WARN (-20)
#define WRAPPA_ARCHIVE_FAILED (-25)
#define WRAPPA_ARCHIVE_FATAL (-30)

#define WRAPPA_ARCHIVE_FILTER_NONE 0

#define WRAPPA_AE_IFMT ((mode_t)0170000)
#define WRAPPA_AE_IFREG ((mode_t)0100000)
#define WRAPPA_AE_IFLNK ((mode_t)0120000)
#define WRAPPA_AE_IFDIR ((mode_t)0040000)

struct archive *archive_read_new(void);
int archive_read_free(struct archive *);
int archive_read_support_filter_gzip(struct archive *);
int archive_read_support_filter_bzip2(struct archive *);
int archive_read_support_filter_xz(struct archive *);
int archive_read_support_filter_lzma(struct archive *);
int archive_read_support_filter_compress(struct archive *);
int archive_read_support_format_zip(struct archive *);
int archive_read_support_format_7zip(struct archive *);
int archive_read_support_format_rar(struct archive *);
int archive_read_support_format_rar5(struct archive *);
int archive_read_support_format_cab(struct archive *);
int archive_read_support_format_tar(struct archive *);
int archive_read_support_format_cpio(struct archive *);
int archive_read_support_format_xar(struct archive *);
int archive_read_support_format_iso9660(struct archive *);
int archive_read_support_format_raw(struct archive *);
int archive_read_open_filename(struct archive *, const char *filename, size_t block_size);
int archive_read_next_header(struct archive *, struct archive_entry **);
int archive_read_data_into_fd(struct archive *, int fd);
int archive_read_data_skip(struct archive *);
const char *archive_error_string(struct archive *);
int archive_filter_count(struct archive *);
int archive_filter_code(struct archive *, int);
const char *archive_format_name(struct archive *);

const char *archive_entry_pathname(struct archive_entry *);
const char *archive_entry_pathname_utf8(struct archive_entry *);
const char *archive_entry_symlink_utf8(struct archive_entry *);
const char *archive_entry_hardlink_utf8(struct archive_entry *);
mode_t archive_entry_filetype(struct archive_entry *);
mode_t archive_entry_perm(struct archive_entry *);
const char *archive_entry_symlink(struct archive_entry *);
const char *archive_entry_hardlink(struct archive_entry *);
int64_t archive_entry_size(struct archive_entry *);

// sandbox_check: whether a process's sandbox allows an operation on a path. Private
// (libsystem_sandbox, part of libSystem), and variadic, which Swift can't call portably,
// so it's wrapped here. A step's processes are found with it: each step's profile
// denies a marker file of its own and allows a control file beside it
// (docs/internals/sandbox-and-processes.md § "Containing a step's processes" - containing a step's
// processes). Returns 0 when allowed, 1 when denied, -1 when it can't tell (the process
// is gone, or isn't the person's).
int wrappa_sandbox_check_path(pid_t pid, const char *operation, const char *path);

// Whether this process is in a sandbox, the App Sandbox or sandbox-exec's: 1 or 0. Inside
// one, sandbox-exec can't start another.
int wrappa_is_sandboxed(void);

#endif
