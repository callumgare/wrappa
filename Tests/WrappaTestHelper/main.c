// wrappa-test-helper: the long-running processes the fixtures start, in C so it can fork
// and links only libSystem. Never shipped. Tests/Fixtures/README.md describes it.
//
//   wrappa-test-helper [--tag=<tag>] [--on-term=<file>] [--on-quit=<file>] [--ready=<file>]
//                      [--lifetime=<seconds>] <command> [arguments]
//
//   sleep <duration>                  sleeps (`30s`, `0.5s`, `200ms`)
//   lines <count> <interval> <file>   appends `line 1`, `line 2`, … to a file, one each
//                                     interval, then exits 0; a count of 0 never ends
//   exit <status>                     exits with that status
//   daemonize <command> …             leaves its session and its files (a double fork
//                                     with setsid, every file closed), then runs the
//                                     command; the first process exits 0 at once
//   child <command> …                 runs the command in a child, in its session, and
//                                     waits for it, exiting with its status
//   session-child <command> …         as child, but the child leaves the session
//                                     (setsid) first: found only by its parent
//   clear-env <command> …             runs the command (the helper again, its --tag and
//                                     --ready kept) with an empty environment, in place
//                                     of this process (execve)
//   hold-lock <file> --kind=<kind> --app=<app> [--for=<duration>] [--until=<file>]
//                                     opens the file (following links, made if missing,
//                                     0644), takes flock(LOCK_EX), writes the holder
//                                     {"pid", "kind", "app", "since"} over its contents,
//                                     prints `held`, then holds it until --for passes,
//                                     the --until file exists (then exits 0) or it's
//                                     killed
//
// Whatever it's doing, each process exits 142 fifteen minutes after it started its
// command (--lifetime=<seconds> sets another time), so one a test process that died left
// behind doesn't run on for days (docs/implementation-notes.md § "What a test run leaves
// running"). No test runs that long.
//
// --tag names the process in its arguments, so a test can find it (`pgrep -f`).
// --on-term makes SIGTERM append the tag and a line break to a file, then exit 143.
// --on-quit makes SIGTERM, SIGINT and SIGHUP each append `<tag> TERM` (or INT, HUP) and a
// line break to a file, then exit 128 + the signal's number.
// --ready creates a file once that's in place (or at once, without --on-term), so a test
// can wait for it rather than for a while; it holds the process's id and a line break.
// With daemonize, the daemon creates it, once it has left its session, so it holds the
// daemon's id.
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static const char *tag = "";
static const char *onTerm = NULL;
static const char *onQuit = NULL;
static const char *ready = NULL;
// The helper's own path, as it was run, for clear-env.
static const char *self = NULL;

static void terminated(int signal) {
  (void)signal;
  if (onTerm != NULL) {
    int file = open(onTerm, O_WRONLY | O_APPEND | O_CREAT, 0644);
    if (file >= 0) {
      write(file, tag, strlen(tag));
      write(file, "\n", 1);
      close(file);
    }
  }
  _exit(143);
}

static void quitting(int signal) {
  const char *name = signal == SIGTERM ? " TERM\n" : signal == SIGINT ? " INT\n" : " HUP\n";
  int file = open(onQuit, O_WRONLY | O_APPEND | O_CREAT, 0644);
  if (file >= 0) {
    write(file, tag, strlen(tag));
    write(file, name, strlen(name));
    close(file);
  }
  _exit(128 + signal);
}

// The file holds the process's id and a line break, written to a file beside it and moved
// into place, so a test that finds it there reads the whole of it.
static int makeReady(void) {
  if (ready == NULL) return 0;
  char partial[1100];
  snprintf(partial, sizeof partial, "%s.partial", ready);
  int file = open(partial, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (file < 0) {
    perror(partial);
    return 1;
  }
  char text[32];
  int length = snprintf(text, sizeof text, "%d\n", (int)getpid());
  write(file, text, (size_t)length);
  close(file);
  if (rename(partial, ready) != 0) {
    perror(ready);
    return 1;
  }
  return 0;
}

static double seconds(const char *text) {
  char *end = NULL;
  double value = strtod(text, &end);
  if (end == NULL || strcmp(end, "s") == 0 || *end == '\0') return value;
  if (strcmp(end, "ms") == 0) return value / 1000;
  if (strcmp(end, "m") == 0) return value * 60;
  fprintf(stderr, "wrappa-test-helper: not a duration: %s\n", text);
  exit(2);
}

static void pause_for(double duration) {
  struct timespec wait = {(time_t)duration, (long)((duration - (time_t)duration) * 1e9)};
  while (nanosleep(&wait, &wait) == -1) {
  }
}

static int run(int count, char **words);

static int lines(long count, double interval, const char *path) {
  for (long line = 1; count == 0 || line <= count; line++) {
    int file = open(path, O_WRONLY | O_APPEND | O_CREAT, 0644);
    if (file < 0) {
      perror(path);
      return 1;
    }
    char text[64];
    int length = snprintf(text, sizeof text, "line %ld\n", line);
    write(file, text, (size_t)length);
    close(file);
    if (count == 0 || line < count) pause_for(interval);
  }
  return 0;
}

static int daemonize(int count, char **words) {
  pid_t first = fork();
  if (first < 0) return 1;
  if (first > 0) return 0;
  setsid();
  pid_t second = fork();
  if (second < 0) _exit(1);
  if (second > 0) _exit(0);
  for (int descriptor = (int)sysconf(_SC_OPEN_MAX); descriptor >= 0; descriptor--) {
    close(descriptor);
  }
  int null = open("/dev/null", O_RDWR);
  dup2(null, 0);
  dup2(null, 1);
  dup2(null, 2);
  // A clear-env command makes it once its environment is gone.
  if (!(count > 0 && strcmp(words[0], "clear-env") == 0) && makeReady() != 0) _exit(1);
  _exit(run(count, words));
}

static int child(int count, char **words, int newSession) {
  pid_t pid = fork();
  if (pid < 0) return 1;
  if (pid == 0) {
    if (newSession) setsid();
    _exit(run(count, words));
  }
  int status = 0;
  while (waitpid(pid, &status, 0) < 0) {
  }
  return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}

static int clearEnvironment(int count, char **words) {
  char tagArgument[1024];
  char readyArgument[1024];
  char *arguments[count + 4];
  int used = 0;
  arguments[used++] = (char *)self;
  if (tag[0] != 0) {
    snprintf(tagArgument, sizeof tagArgument, "--tag=%s", tag);
    arguments[used++] = tagArgument;
  }
  if (ready != NULL) {
    snprintf(readyArgument, sizeof readyArgument, "--ready=%s", ready);
    arguments[used++] = readyArgument;
  }
  for (int index = 0; index < count; index++) arguments[used++] = words[index];
  arguments[used] = NULL;
  char *empty[] = {NULL};
  execve(self, arguments, empty);
  perror(self);
  return 1;
}

// docs/wrapp/stores.md § "How a lock is held" - the holder, as wrappa writes it.
static int holdLock(int count, char **words) {
  const char *path = words[1];
  const char *kind = NULL;
  const char *app = NULL;
  double duration = -1;
  const char *until = NULL;
  for (int index = 2; index < count; index++) {
    if (strncmp(words[index], "--kind=", 7) == 0) {
      kind = words[index] + 7;
    } else if (strncmp(words[index], "--app=", 6) == 0) {
      app = words[index] + 6;
    } else if (strncmp(words[index], "--for=", 6) == 0) {
      duration = seconds(words[index] + 6);
    } else if (strncmp(words[index], "--until=", 8) == 0) {
      until = words[index] + 8;
    } else {
      fprintf(stderr, "wrappa-test-helper: hold-lock: unknown option: %s\n", words[index]);
      return 2;
    }
  }
  if (kind == NULL || app == NULL) {
    fprintf(stderr, "wrappa-test-helper: hold-lock needs --kind and --app\n");
    return 2;
  }
  int file = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0644);
  if (file < 0) {
    perror(path);
    return 1;
  }
  if (flock(file, LOCK_EX) != 0) {
    perror(path);
    return 1;
  }
  // ISO 8601, its offset written `+11:00`.
  time_t now = time(NULL);
  struct tm local;
  localtime_r(&now, &local);
  char since[40];
  strftime(since, sizeof since, "%Y-%m-%dT%H:%M:%S%z", &local);
  size_t length = strlen(since);
  if (length >= 5) {
    memmove(since + length - 1, since + length - 2, 3);
    since[length - 2] = ':';
  }
  char holder[1024];
  int written = snprintf(
      holder, sizeof holder, "{\"pid\": %d, \"kind\": \"%s\", \"app\": \"%s\", \"since\": \"%s\"}\n",
      (int)getpid(), kind, app, since);
  ftruncate(file, 0);
  pwrite(file, holder, (size_t)written, 0);
  printf("held\n");
  fflush(stdout);
  if (until != NULL) {
    while (access(until, F_OK) != 0) pause_for(0.02);
    close(file);
    return 0;
  }
  if (duration >= 0) {
    pause_for(duration);
    close(file);
    return 0;
  }
  for (;;) pause();
}

// How long a process may run, in seconds: see the top of this file.
static unsigned lifetime = 900;

static void expired(int signal) { _exit(128 + signal); }

// Arms the limit: every process the helper forks runs its command through `run`, and an
// alarm isn't passed on by fork. The handler is set, and the signal let through, as a
// parent's ignoring or blocking it would be.
static void limitLifetime(void) {
  signal(SIGALRM, expired);
  sigset_t alarmOnly;
  sigemptyset(&alarmOnly);
  sigaddset(&alarmOnly, SIGALRM);
  sigprocmask(SIG_UNBLOCK, &alarmOnly, NULL);
  alarm(lifetime);
}

static int run(int count, char **words) {
  limitLifetime();
  if (count < 1) {
    fprintf(stderr, "wrappa-test-helper: no command\n");
    return 2;
  }
  const char *command = words[0];
  if (strcmp(command, "sleep") == 0 && count == 2) {
    pause_for(seconds(words[1]));
    return 0;
  }
  if (strcmp(command, "lines") == 0 && count == 4) {
    return lines(atol(words[1]), seconds(words[2]), words[3]);
  }
  if (strcmp(command, "exit") == 0 && count == 2) {
    return atoi(words[1]);
  }
  if (strcmp(command, "hold-lock") == 0 && count >= 2) {
    return holdLock(count, words);
  }
  if (strcmp(command, "daemonize") == 0) {
    return daemonize(count - 1, words + 1);
  }
  if (strcmp(command, "child") == 0) {
    return child(count - 1, words + 1, 0);
  }
  if (strcmp(command, "session-child") == 0) {
    return child(count - 1, words + 1, 1);
  }
  if (strcmp(command, "clear-env") == 0) {
    return clearEnvironment(count - 1, words + 1);
  }
  fprintf(stderr, "wrappa-test-helper: unknown command: %s\n", command);
  return 2;
}

int main(int count, char **words) {
  self = words[0];
  int first = 1;
  for (; first < count && strncmp(words[first], "--", 2) == 0; first++) {
    if (strncmp(words[first], "--tag=", 6) == 0) tag = words[first] + 6;
    if (strncmp(words[first], "--on-term=", 10) == 0) onTerm = words[first] + 10;
    if (strncmp(words[first], "--on-quit=", 10) == 0) onQuit = words[first] + 10;
    if (strncmp(words[first], "--lifetime=", 11) == 0) {
      lifetime = (unsigned)strtoul(words[first] + 11, NULL, 10);
    }
  }
  for (int index = 1; index < first; index++) {
    if (strncmp(words[index], "--ready=", 8) == 0) ready = words[index] + 8;
  }
  if (onTerm != NULL) signal(SIGTERM, terminated);
  if (onQuit != NULL) {
    signal(SIGTERM, quitting);
    signal(SIGINT, quitting);
    signal(SIGHUP, quitting);
  }
  // A daemon makes its own, once it's on its own.
  if (!(first < count && (strcmp(words[first], "daemonize") == 0 ||
                          strcmp(words[first], "clear-env") == 0)) &&
      makeReady() != 0)
    return 1;
  return run(count - first, words + first);
}
