# A build's processes stop when wrappa does

*Plan, 2026-12-20, implemented the same day. Asked for by Callum: "the build should stop
itself".*

## The problem

wrappa starts a step's processes in sessions of their own (`POSIX_SPAWN_SETSID`) and
finds them by their sandbox (`Container`: a marker file the step's profile denies, a
control file it allows). A cancelled build stops them; but when the process running
wrappa ends without cancelling (`SIGKILL`, a crash, the CLI's second Ctrl-C, a tool's
timeout killing a `swift test`), nothing does, and they run on under launchd for ever.
On 2026-12-20 two week-old fixture loops left that way held every `ps` on the Mac up to
33 s (`docs/implementation-notes.md § "What a test run leaves running"`; the tests'
own fix, b51818df, covers only test processes).

`docs/cli.md § "Stopping a build"` says so today: a second signal "ends the CLI at
once, saying that processes the build started may still be running".

## The design

Two layers: one that acts at once, one that catches what the first missed.

1. **A watcher, started with the build.** As a build starts (not at its first contained
   step: it covers a build that only attaches an image too, and costs one idle process),
   wrappa starts the launcher binary it ships (`LauncherResource`) as
   `wrappa-launcher --watch-build <work folder>`, in a session of its own, holding the
   read end of a pipe whose write end only wrappa holds (close-on-exec, so no step
   inherits it). EOF on the pipe is wrappa ending, however it ended. Then the watcher
   finds the build's live containers (`<work>/containment/*/` with both files) and stops
   what's in each as `STOP` does (`SIGTERM`, then `SIGKILL` after the grace), then
   exits. When the build ends normally wrappa has already stopped everything; it closes
   the pipe after writing `done`, and the watcher exits without looking.
   - The launcher already links `WrappaExecutor` (the containment code) and never the
     parser or planner, so the boundary holds; `Container` gains an initialiser that
     opens an existing folder rather than making one.
   - Why not `kqueue` `NOTE_EXIT` on wrappa's pid: a pipe can't be fooled by pid reuse,
     and needs nothing from wrappa but to exist.
2. **The next `Wrappa.init` sweeps.** `StagingPlaces.removeAbandoned` already removes the
   folders of a build whose lock is free. Before it moves `builds/<id>/` aside, it
   stops what's in that build's containers, the same way. It must come first: once the
   folder is renamed the marker isn't at the path the sandbox names, and a missing
   marker matches nothing. This catches a watcher that was killed too.

## What changes

- **Spec** (contracts, in the same commit as the code):
  - `docs/wrapp/processes-and-mounts.md § "A `RUN`'s processes"`: in a build, what a
    step started is stopped when the process running wrappa ends, however it ends, and
    the disk images the build attached are detached.
  - `docs/cli.md § "Stopping a build"`: the second signal ends the CLI at once, and the
    build's processes are still stopped and its disk images detached; only its
    `MOUNT`s in the tree, locks and session folders may be left behind (until the next
    build, for folders).
  - `docs/swift-api.md § "Staging"` (and § "Building"): a process that ends mid-build
    has its build's processes stopped; the next `Wrappa.init` stops any left.
- **Code**: the launcher's `--watch-build` mode; the builder starting it, with the pipe;
  `Container(existing:)`; `removeAbandoned` stopping before it moves a build aside.
  Anything under the launcher's sources changes its revision: `Scripts/regenerate`.
- **Tests**, with the code:
  - A build run in a child process that is `SIGKILL`ed mid-`RUN` (a fixture `START` that
    never ends): its processes are gone within the grace plus a margin.
  - The same with the watcher killed too: the next `Wrappa.init` over those caches stops
    them.
  - A build that ends normally: the watcher exits by itself, and nothing else is
    stopped.
  - The watcher never touches a container of another live build in the same caches.
  - A dead build's attached image (its file in the work folder, or mounted in it) is
    detached by the watcher, and by the next `Wrappa.init` when the watcher was killed
    too; another build's image is left.
- `docs/implementation-notes.md`: how the watcher works and why a pipe, cited from the
  code. Glossary: no new term the docs' readers need.

## Decisions (Callum, 2026-12-20)

1. **Builds only.** Launches get a follow-up plan: a launch's processes are found best
   effort (no sandbox), and the launcher is itself the process that would die.
2. **The disk images the build attached are detached too**, after its processes are
   stopped (so none still has a file open on one).
3. **One watcher per build**: its scope is the build's work folder.

## Detaching what the build attached

A build attaches disk images in wrappa's own process (core modules are served
in-process): the core unpacker's `.dmg` sources, mounted at a random folder in the step's
temporary folder, and the wine module's prefix image, which is in the stage's tree. Both
the step's temporary folders and the stages are in the build's work folder
(`builds/<id>/`). So no attach site needs to record anything: the watcher, and the next
`Wrappa.init`, read `hdiutil info -plist` and detach each image whose file or mount point
is in the work folder, as `DiskImages.detach` does (`hdiutil detach`, then `-force`, then
`diskutil`). The launcher already links `DiskImages`.

- `hdiutil` can hang on a busy Mac (`~/.claude/notes/disc-mount-slowdown/report.md`):
  the watcher has nothing else to do, but `Wrappa.init`'s sweep detaches in the
  background, as it removes folders today, never on the caller's thread.
- A test can't attach real disk images everywhere (CI): the detaching is tested through
  `DiskImages.Tools` stand-ins, as `DiskImagesTests` does, plus one real attach where
  `hdiutil` works.

## Done when

The spec and code agree, every test above passes, `Scripts/check` passes, and this plan
is copied to `docs/historical-plans/`.
