// See include/CWrappaSystem.h: mostly declarations, and the wrappers Swift can't do itself.
#include "CWrappaSystem.h"

#include <unistd.h>

// libsystem_sandbox's, declared in no public header.
int sandbox_check(pid_t pid, const char *operation, int type, ...);

// SANDBOX_FILTER_PATH, and SANDBOX_CHECK_NO_REPORT so a denial isn't logged as a violation.
#define WRAPPA_SANDBOX_FILTER_PATH 1
#define WRAPPA_SANDBOX_CHECK_NO_REPORT 0x40000000

int wrappa_is_sandboxed(void) { return sandbox_check(getpid(), NULL, 0) != 0; }

int wrappa_sandbox_check_path(pid_t pid, const char *operation, const char *path) {
  return sandbox_check(
      pid, operation, WRAPPA_SANDBOX_FILTER_PATH | WRAPPA_SANDBOX_CHECK_NO_REPORT, path);
}
