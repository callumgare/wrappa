# Sandboxes and processes

For people working on wrappa: how a step's sandbox is made and how the processes of a step
and a launch are found and stopped. What an author can rely on is in
[isolation.md](../isolation.md); this page explains the mechanics.

## Why sandbox-exec

A build's `RUN` runs under `sandbox-exec`, with a profile wrappa writes for the step. Two
other ways of sandboxing don't fit:

- **App Sandbox can't replace `sandbox-exec`**: its entitlements are fixed
  when the program is signed, so it can't give each step a profile of its
  own, made from what the step may reach
  ([isolation.md § "RUN's sandbox"](../isolation.md#runs-sandbox)). An XPC
  service per kind of step would only approximate it.
- **`sandbox-exec` can't run inside a sandbox**, so a sandboxed app using
  the library can't build: `build` throws `caller-is-sandboxed`
  ([swift-api.md § "Requirements"](../swift-api.md#requirements)). Building
  from one would need a helper outside its sandbox, which wrappa doesn't
  have. `sandbox_apply` fails with "Operation not permitted" inside a
  deny-default profile and inside an app signed with the App Sandbox
  entitlement.

`sandbox-exec` is deprecated, but works on macOS 15, 26 and 27. It prints no warning;
only its manual says so. What would replace it if macOS dropped it is open.

## A step's profile

A step's profile denies everything by default, then allows what
[isolation.md § "RUN's sandbox"](../isolation.md#runs-sandbox) says the step may reach.
`SandboxProfile`, in `WrappaExecutor`, writes it. Beyond those paths, a working profile
needs these:

- **Fixed rules**: `process-fork`, `sysctl-read`; `file-read*` on
  `/System`, `/usr`, `/bin`, `/sbin`, `/private/var/db/dyld`,
  `/private/etc` and `/private/var/select` (`/bin/sh` reads
  `/private/var/select/sh`); `/dev/null` and the tty; `process-exec` on
  the system folders. `/` needs `file-read-data` on the literal path, not
  only metadata, or every program aborts silently (exit 134).
- **Real paths**: the kernel checks `/private/var/…`, not the `/var/…` link, so
  each path is resolved before it's written into the profile.
- **The details of the folders above what the step may reach**, not their
  listings or what else is in them, so a program can work out its own real
  path (Xcode's `python3` does, as it starts).
- **The network** (`--network=default`) needs `network-outbound`,
  `system-socket` and Mach services that include `dnssd`, `configd`,
  `trustd` and `com.apple.TrustEvaluationAgent`. Without the last, HTTPS
  fails certificate checks.
- **Mach lookups are denied by default**, and the profile names the services it allows.
  A system tool that needs others, such as `security`, or `ditto` copying extended
  attributes, would need them added; none has been tried.
- **Give a step pipes, not files, for its output**: a program checks the
  file it writes to (`cat: stdout: Operation not permitted`) when it's
  outside what the step may reach.
- **Rosetta needs nothing extra**: an x86_64 program runs under the same
  profile.
- **A `RUN`'s profile is passed in a file, with `-f`.** A profile naming about 6,000
  paths compiles, and a step has tens.
- **Rule order matters**: a later `allow file-read*` doesn't undo an earlier
  `deny file-read-data`, as the allow must name the same operation.

## Containing a step's processes

A `RUN` stops what its command started when it exits
([wrapp/processes-and-mounts.md § "A `RUN`'s processes"](../wrapp/processes-and-mounts.md#a-runs-processes)).
macOS has nothing like Linux's cgroups to find them: a daemon such as `wineserver` leaves
its process group, and a process can leave its session. `Container`, in
`WrappaExecutor/Containment/`, finds them instead.

- **Sandboxed, the sandbox finds them.** Each step's profile denies
  reading a marker file of its own and allows a control file beside it.
  When the command exits, wrappa checks every process of the person's
  with `sandbox_check`, and a process denied the marker but allowed the
  control is the step's. This found every escape tried (a background
  child, a double fork with `setsid`, a daemon that closes its files,
  changes folder and re-runs itself with an empty environment), with no
  false positives.
- **Both files must exist**: a missing marker reads as denied for every
  process, and without the control every App Sandboxed app on the Mac
  matches. The marker and control are kept in a folder the step can't
  write, and the profile's last rules deny the one and allow the other.
- **A check that finds wrappa's own process is taken as broken** and finds
  nothing, as wrappa is never sandboxed. So a missing marker can never make
  every process the step's.
- **`sandbox_check` is asked with `SANDBOX_CHECK_NO_REPORT`**, so a denial
  isn't logged. It takes variable arguments, which Swift can't call
  portably, so it's called from a small C target (`CWrappaSystem`).
- **A session and process group per step** (`POSIX_SPAWN_SETSID`) still
  come first, as they catch ordinary children cheaply.
- **Unsandboxed** (a launch), the fallbacks are the session, an
  environment variable naming the step (read with `KERN_PROCARGS2`) and
  the parent chain. A daemon that leaves its session and clears its
  environment escapes them.
- **What doesn't work**: walking the tree by parent (a reparented
  process's parent is `launchd`), the responsible pid for a step (see
  [launcher.md § "The responsible pid"](launcher.md#the-responsible-pid) for when
  it serves a whole launch), audit sessions (they need root) and `kqueue`'s
  `NOTE_TRACK` (removed: `ENOTSUP`).

## Core modules

A [core module](../glossary.md#core-module)'s executable handlers, and wrappa's own, run
inside wrappa, not in a sandbox. They declare what they need as a third party's do
([extensions/executable-handlers.md § "What it may reach"](../extensions/executable-handlers.md#what-it-may-reach)),
and wrappa's code holds them to it:

- **What they reach outside the tree, they reach through what wrappa gives them.** A path
  of the Mac's, a URL or a program their work asks for that its step didn't declare is
  refused, as a sandbox would refuse it. A download is wrappa's, as anyone's is. A store
  its `stores` need doesn't let it write is given to it to read only: asking to write it is
  refused, as a sandbox would refuse the write. What their watching reaches is held to
  their watchable's `needs` the same way.
- **The programs they start run under `sandbox-exec`**, with the profile their step's needs
  make, as a third party's whole process does, their output the step's. At launch, as any
  launch step's, they run unsandboxed ([isolation.md § "At launch"](../isolation.md#at-launch)).
- **What only a core module may do is named, one capability at a time**, given by a step context
  only wrappa's own code gets, never by a need. None is recorded in the plan. They are:
  - for the Wine programs the wine module starts, the rules Wine's server and the window
    server need beside a step's own
    ([wine.md § "The sandbox's rules"](wine.md#the-sandboxs-rules));
  - from wrappa itself, what's [outside the sandbox](#outside-the-sandbox), below;
  - writing in a launch's log what it waits for.
- **They can't be ended as a process can**: their work stops when it's cancelled, as
  wrappa's own code does.

The step context is in [handlers.md § "What a core module is given"](handlers.md#what-a-core-module-is-given).

## Outside the sandbox

A core module's code may run, from wrappa itself and outside any sandbox, what can't run
in a step's sandbox. Each is done through a capability of its own, never a need: `hdiutil`
(the attach lock's, through `DiskImages`), and Wine's shutdown (`wineserver -k` and signals
to its own Wine processes).

## Finding a launch's processes

The [launcher](../glossary.md#launcher) finds what a launch started, to wait for it and to
quit it ([app-runtime.md § "The launch's processes"](../app-runtime.md#the-launchs-processes)).
`LaunchProcesses`, in `WrappaExecutor/Containment/`, reads the process table only when
it's needed: at the program's end, while it waits for what the program left, and at a
quit. It keeps this account's processes started no earlier than the launcher. A process
is the launch's when, best first:

- **the responsible pid** is the launcher's, where that can be trusted. This serves the
  whole launch only, never a step. When it's trusted, and the XPC services and system
  helpers it never counts alone, are in
  [launcher.md § "The responsible pid"](launcher.md#the-responsible-pid).
- **its `WRAPPA_LAUNCH`** (`<launch id>:<step>`, the one program being
  step 1), read from the environment it was started with
  (`KERN_PROCARGS2`), names the launch, or the step;
- **its session** is one a program of the launch was started in: each is
  started with `POSIX_SPAWN_SETSID`;
- **a parent**, as far up as the table knows, is such a program, still
  running. Once one has exited and been reaped its pid may be another
  process's, so only its session is matched, and that only while no live
  process has the pid. macOS won't reuse a pid still in use as a session's
  id, so a live one means the session has gone and the id is another's.
  The launcher's other children aren't the launch's: run in a test, the
  launcher is the test runner, whose children are other tests'.
- **a core module's programs are roots.** Its work is served in the
  launcher, so it has no handler's process for its programs to descend
  from.

### A core module's programs

A core module's programs need roots of their own because their environment can't be
read. macOS shows no other process the environment of one of its own programs (`/bin/sh`
running a script, as the fake Wine's `wineserver` is): `KERN_PROCARGS2` returns only
their arguments. So `CoreHandlerSession` tells the launch each program it starts, and its
end (`CoreProgramRoots`, in `CoreLaunchHooks`). `LaunchHanded` counts them as its step's
roots beside a handler's process, and matches an ended one by its session alone. The
launch keeps every step's roots as roots of its own processes too, for its windows, the
Dock and a quit.

Real Wine overwrites its programs' environment, so `notepad.exe`'s `WRAPPA_LAUNCH` can't
be read either. Its parent is `launchd` once `start.exe` has gone, but its session is
still the root's.

### Waiting for what a program left

A launch's wait for what its program left ends when two looks in a row
find nothing, as a process that's forking may be between its parent and
its child. One look may list the processes before the child is made and
read the parent after it has exited. The child is made before the parent
exits, though, so a second look starting after the first has ended finds
it. The two looks are 10 ms apart: two looks 100 ms apart, then another
100 ms, cost every step a quarter of a second. While something is left,
it's looked for again after 20 ms, doubling to 250 ms.

The program's output and error output are the log's descriptor itself, opened to append,
not a pipe the launcher relays. So they're in the log as written whatever becomes of the
launcher.

## Programs a handler names

A command runner's work names processes in `started` and `belongs-to`
([extensions/protocol/needs.md § "`started`: the process's program"](../extensions/protocol/needs.md#started-the-processs-program)).
wrappa, unsandboxed, signals them later, so it checks each one and keeps track of it.

- **A named pid must be the step's.** In a build, that's a process in the work's
  sandbox (its `Container`'s members, by the marker and control files). At
  launch, it's one of the step's (its `WRAPPA_LAUNCH`, or its handler's session
  or children, as `LaunchProcesses` finds them). Anything else is refused,
  and the work is ended at once rather than left to answer: a refusal it
  ignored would leave the step waiting.
- **A pid is remembered with its start time** (`ProcessIdentity`,
  `proc_pidinfo`'s `pbi_start_tvsec`/`usec`), and signalled only while a
  process with that pid started then: never another process that has the
  pid since. The identity is read before the pid is checked to be the
  step's and confirmed after, so what's kept is the process that was
  checked.
- **Programs handed over are tracked by a lineage for each started
  process** (`Lineages`), so `STOP` of one never ends what was handed to
  another. A lineage holds the programs named, what has them as a parent,
  and anything in a process group or session of their own. A group or
  session is their own when no other of the step's processes was in it
  when they were handed over, those handed to another process included. A
  process two lineages could claim goes by its parent first, then to the
  first handed programs.
- **What's found is remembered each time it's looked for**, every 250 ms
  while the `RUN` runs and at each of its clean-up's looks, so a child
  stays found once its parent ends. Once the `RUN`'s own processes have
  ended, the lineages are sealed, and everything left of its step is the
  started processes'. In a build, the rest of its sandbox was ended by
  then, and nothing else can join it. At launch, the rest was waited for,
  and a step that fails first isn't sealed.
- **What no lineage finds once it's sealed is each of them's**, as it can
  only have come from what was handed over. While more than one lineage
  shares the step, it's still looked at every 250 ms. The started
  process's stop, the launch's quit and the build's end then end all of
  it, and only then are the `RUN`'s marker and control files removed. A
  descendant that leaves its session through a parent that ends before
  it's ever looked at is counted as the `RUN`'s own while the `RUN` runs.
  That's best effort, as containment is ([isolation.md](../isolation.md)).
- **A process is handed programs only while it can't be stopping**: the
  hand-over happens under the started process's own lock, after checking
  it isn't being stopped. So a refused `belongs-to` leaves its pids the
  `RUN`'s, ended by its clean-up, never held by no one.
- **Looking every 250 ms costs little**: a launch remembers each process's
  `WRAPPA_LAUNCH` by its pid and start, so a scan reads the environment
  (`KERN_PROCARGS2`) only of processes it hasn't seen, into one buffer
  kept between scans. What's handed over, which ending a handler's session
  spares, is looked for once for each signal, and only when the session
  has someone left. A process that replaces itself with an empty
  environment after it was first seen keeps the marker it was seen with.
- **A handled `RUN`'s `--timeout` never signals what it handed over**: at
  launch, what each step handed is taken before its work is cancelled.
  Its own processes get `SIGTERM` and the full grace (the timer isn't
  cut short) before `SIGKILL`.
- **The handler's own session is spared what it handed over**: ending a
  handler's process signals its group and session
  ([extensions/protocol/messages.md § "Processes"](../extensions/protocol/messages.md#processes)),
  and a program its work started without leaving them would end with it.
  Once anything is handed over, its session's members are signalled one by
  one, those handed over left.
- **A runner's process's exit status is its work's**: its program isn't
  wrappa's child, so its own status can't be read. A watcher's `PROCESS
  … --end` gets 0 once the program has ended and its work answered, and 1
  when the work failed.

## When wrappa ends mid-build

The process running wrappa can end without cancelling its build: it may crash or be
killed. A watcher then stops the build's processes and detaches its disk images
([wrapp/processes-and-mounts.md § "A `RUN`'s processes"](../wrapp/processes-and-mounts.md#a-runs-processes)).
The code is `BuildWatch`, in `Sources/WrappaExecutor/Containment/`.

- **A watcher per build.** As a build starts, wrappa starts the launcher it
  ships as `wrappa-launcher --watch-build <work folder> <session folder>`,
  in a session of its own. The watcher's input is a pipe whose other end
  only wrappa holds, close-on-exec, so no program the build starts holds it
  open. As the build ends, having stopped everything itself, wrappa writes
  `done` and closes the pipe, and the watcher exits. If the pipe ends
  without `done`, wrappa has gone, however it went. The watcher then stops
  what's in each of the build's containers as `STOP` does, and detaches
  each disk image whose file, or a volume's mount point, is in the build's
  folders. Then it exits.
- **Why a pipe**: its end is the kernel's word that every copy of the write
  end is closed. That happens however wrappa ends, and a reused pid can't
  fool it, as it could fool a watch on wrappa's pid.
- **Why the launcher**: it's the one program wrappa ships that a library
  user has too (a resource of the `Wrappa` library). It already links
  the containment code (`WrappaExecutor`) and `DiskImages`, and never the
  parser or planner.
- **Finding what the build left** needs nothing from wrappa. Its steps'
  containers are `<work>/containment/*`, and its started processes' are
  `<session>/processes/<n>/containment`, each found by its marker and
  control files (`Container(existing:)`). The images it attaches are in
  those folders, or mounted in them: the unpacker mounts a `.dmg` in a
  step's temporary folder, and the wine module's prefix image is in the
  stage's tree.
- **The next `Wrappa.init` does the same** for a build whose lock is free,
  in case the watcher was killed too. It does so before it moves the
  build's work folder aside: once moved, the containers' markers aren't at
  the paths the processes' sandboxes name, and nothing could be told to be
  in them.
- **What it doesn't do**: a `MOUNT` placed in the tree, a session folder and
  a lock aren't its business. The tree goes with the work folder, the next
  `Wrappa.init` removes the folders, and the kernel lets go of the locks.
  A launch has no watcher: its processes are found best effort, and the
  launcher is itself the process that would end.
