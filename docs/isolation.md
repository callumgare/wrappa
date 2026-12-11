# Isolation

What a build, and the [app](glossary.md#app) it makes, can reach outside the app: the Mac's
files, the network, other apps' [stores](glossary.md#store). The [Wrappfile](glossary.md#wrappfile) [instructions](glossary.md#instruction) involved
are specified in [wrappfile/overview.md](wrappfile/overview.md), and what the app does when
opened in [app-runtime.md](app-runtime.md).

> **Status: draft spec, nothing implemented yet.**

Isolation guards against accidents, not attacks
([goals-and-principles.md § 2](goals-and-principles.md#2-isolate-where-it-can-to-prevent-accidents)).
Code that runs in a build or an app is trusted not to be malicious. wrappa
keeps it to the app where it can, so a mistake (a [step](glossary.md#step) that writes in the
wrong folder, a program that searches every disk) stays inside it. It also
means whatever reaches outside is written down, where someone reading the
Wrappfile, or running the build, can see it. It is best effort and not a
security boundary.

## File system access

### Inside and outside the app

A path with no scheme is the Mac's ordinary file system
([wrappfile/overview.md § "Syntax"](wrappfile/overview.md#syntax)):

- **A relative path is in the app**, from its `Contents/`: `Resources/drift.icns`,
  `MacOS/tool`. A `RUN`'s command starts there too. `..` is the app's top
  level, so `../extra` is in the app as well.
- **An absolute path is the Mac's**: `/Volumes/Drift/setup.exe`.
- **Where a step reads a file of the Mac building it**, a relative path is in
  the Wrappfile's folder instead, as a Dockerfile's sources are in its build
  context: `ADD`'s local [source](glossary.md#source), a `bind` [mount](glossary.md#mount)'s
  `source=`.

**Inside the app** means the [stage](glossary.md#stage)'s [tree](glossary.md#tree): its `Contents/` and the app's top
level. A build step may read and write anything there. **Outside the app** is
everything else, including a path that starts in the app and leaves it
(`../../foo`).

### Paths outside the app

A build may **read** a path outside the app only when one of these allows it.
Reading includes running: a program a step may read, it may run, and there's
no separate permission for it.


1. **Whoever runs the build allowed it** with an allowed path
   ([Allowed paths](#allowed-paths)).
2. **Its contents are pinned by a checksum** (`ADD --checksum=sha256:<hash>` with a
   local file or folder, `APP --icon-checksum` with an icon). The
   Wrappfile already says what it expects it to hold, and the build fails if it holds anything else, so it needs no
   allowing.
3. **It is inside a path an [input](glossary.md#input) gives**: the path itself, or one beneath
   it once fully resolved. If an input is `/a/b/c`, then `/a/b/c/d` and
   `/a/b/c/d/../d1` are allowed, but `/a/b/c/../../c1` is not.
4. **It is one of the Mac's own system files, read by a `RUN`'s command**,
   or the shell and its tools couldn't run ([RUN's sandbox](#runs-sandbox)):
   [The Mac's own system files](#the-macs-own-system-files).
5. **It's part of a program a step uses**, named in the Wrappfile or by an
   [executable handler](glossary.md#executable-handler) ([Programs a step uses](#programs-a-step-uses)): the
   program, its interpreter, their installations and the libraries they
   load.

This includes a [module](glossary.md#module)'s file (`USE`, [modules/overview.md](modules/overview.md#importing)).

### The Mac's own system files

What macOS installs and keeps itself, and nothing a person or another
installer adds:

- `/System`, `/bin`, `/sbin`, and `/usr` except `/usr/local`;
- `/Library/Apple`, and `/private/etc`, `/private/var/db/timezone` and
  `/private/var/db/dyld`, which programs read as they start;
- the devices every program uses: `/dev/null`, `/dev/zero`, `/dev/random`,
  `/dev/urandom`, `/dev/tty` and `/dev/fd`.

Not `/usr/local` (Intel Homebrew's), `/opt` (Apple silicon Homebrew's and
MacPorts'), the rest of `/Library`, or `/Applications`: a program there is
allowed only as a program a step uses
([Programs a step uses](#programs-a-step-uses)) or by an allowed path. What
else a program turns out to need as it starts is added to this list when
it's found, tried on macOS 15 and 26.

The Wrappfile's own folder isn't allowed for being the Wrappfile's. A file
beside it is read only when one of these allows it, usually an allowed
path (`--allow-path assets/`, run from the Wrappfile's folder).

A build never **writes** outside the app, except to the stores its steps
mount and the step's own temporary folder.

### How a path is resolved

A path is checked once it's **fully resolved**: made absolute, `.` and `..`
taken out, and every symbolic link followed. It's compared component by
component, so `/a/b/c1` isn't beneath `/a/b/c`. A link inside an allowed folder
that leads out of it reaches a path outside, which is allowed only if
something else allows it.

### When it's checked

- **Planning checks every path a step names**, and `APP --icon`'s, and so
  does `wrappa lint` for what it can plan. A path that isn't allowed fails the [plan](glossary.md#plan), naming it, and
  says how it could be: allow it, pin it with `--checksum`, or give it as an
  input.
- **A step checks again as it reads**, as a link can change between planning
  and the step.
- **A `RUN`'s command is held to it by a sandbox**, as what a program opens
  isn't known until it runs ([RUN's sandbox](#runs-sandbox)).

### Allowed paths

- **Whoever runs the build gives them**: `--allow-path` ([cli.md](cli.md)), or
  the [Swift API](swift-api.md). None is allowed unless given.
- **Each is a folder or a file**, anywhere on the Mac. Given on the command
  line, a relative one is from the current directory
  ([cli.md](cli.md)), not the Wrappfile's folder. A folder allows
  everything beneath it.
- **`--allow-path=*`** allows any path, with a warning that paths outside the
  app aren't being checked, for someone trying a Wrappfile out.

## Programs a step uses

A step that starts a program from outside macOS (Homebrew's `node`, a
script whose shebang names `python3`) needs to read and run that program's
files. wrappa allows them when the Wrappfile, or an executable handler, names
the program, so what's run is still written down.

### Which programs

- **A `RUN`'s first [word](glossary.md#word)**, the program its command starts, when it's a
  path or a bare name, in the command a
  [command runner](extensions/extension-points.md#register-command-runner)
  rewrote it to, if one did. Only the first word: wrappa doesn't parse the shell,
  so `cd x && node …`, `env A=1 node …` or a pipeline's later commands
  aren't seen. A first word that names no program is skipped: an
  assignment (`A=1`), one of the shell's reserved words, unquoted (`if`,
  `for`, `time`, `{`, `!`, …, or a `(`), or one of its built-ins, quoted
  or not, as quoting stops only a reserved word from being one (`'exec'`
  and `"export"` run the built-in, so a value read into the first word,
  quoted as a value is, can name one): a special built-in (`export`, `set`,
  `exec`, …), one the shell runs itself though macOS has a program of its
  name (`cd`, `read`, `wait`, `command`, …), whose program on macOS is only
  a script that runs the built-in, and the rest of `/bin/sh`'s (bash's:
  `declare`, `local`, `pushd`, `shopt`, …), which macOS has no program of.
  One the shell also has built in, but that macOS has as a program of its
  own (`echo`, `test`, `printf`, `true`, `false`, `kill`, `pwd`), is a
  program, found as one (`/bin/echo`), though
  the shell runs its own: so a launch's `RUN echo …` records `echo`, which
  every Mac has. A word the shell works out (`$CC`, a
  glob) names none wrappa can know either. So
  `RUN export GAME_DIR=… && ./install.sh` uses no program wrappa sees,
  and `--uses` names one it should.
- **Each a `RUN` names with `--uses`**, for those
  ([wrappfile/instructions.md § "RUN"](wrappfile/instructions.md#run)).
- **An executable handler's own file**, and each program it says it needs
  (`fs-access` with a `program`, [extensions/extension-protocol.md § "What it needs"](extensions/extension-protocol.md#what-it-needs)).

### How one is resolved

When the build is planned:

1. **A path is used as given**: relative, in the app; absolute, the Mac's. A
   **bare name** (`node`) is looked up on [the search path](#the-search-path)
   wrappa was given, the whole of it, not only the step's.
2. **Links are followed** to the real file: `/opt/homebrew/bin/node` is
   `/opt/homebrew/Cellar/node/23.1.0/bin/node`. Its installation, below,
   is judged by the real file.
3. **A script's shebang names its interpreter** (`#!/bin/sh`,
   `#!/usr/bin/env python3`), which is resolved the same way, `env`'s name
   looked up on the search path. For a script in the tree, which an earlier
   step may make, the shebang is found from the key before the step, and
   only otherwise when the build reaches it
   ([building/layers.md § "A script's interpreter"](building/layers.md#a-scripts-interpreter)).
4. **One of Apple's `xcrun` stubs** (`/usr/bin/swift`, `/usr/bin/python3`,
   `/usr/bin/git`) hands off to the active developer folder
   (`xcode-select -p`), so that folder's program is the one resolved. A
   stub is an executable in `/usr/bin` that links `libxcselect.dylib`, and
   the program it hands off to is the one of its name in `<developer
   folder>/usr/bin/`, or else in
   `<developer folder>/Toolchains/XcodeDefault.xctoolchain/usr/bin/`. With
   no developer folder, the plan fails, naming the program and that it
   needs Xcode's Command Line Tools (`needs-command-line-tools`).
   - **The stub itself can't run in a step's sandbox**: it reads
     `/var/db/xcode_select_link` and Xcode's own files, runs `xcodebuild`,
     and writes a cache outside the step. So the program it hands off to
     is what runs, found first on the step's `PATH`
     ([The search path](#the-search-path)).
   - **So a stub is named bare** (`git`, `#!/usr/bin/env python3`). Named
     by its path, as a `RUN`'s first word, a `--uses` or a shebang
     (`/usr/bin/git`, `#!/usr/bin/python3`), it would be the stub that
     runs, so the plan fails (`developer-tool-by-path`), saying to name it
     bare.
5. **One that isn't found fails the plan**, naming it and the step.

A program in macOS's own folders needs nothing more, unless it was found
through a link elsewhere (`/opt/homebrew/bin/x` leading to `/bin/zsh`):
then that link is allowed, and the folder it's in put on the step's `PATH`.
For each other one, and its interpreter, the step may read and run:

- **the program itself**, and **each link met on the way to it**
  (`/opt/homebrew/bin/node`), which the sandbox checks as well as where it
  leads;
- **its installation, where it has one wrappa recognises**: a Homebrew keg
  (`/opt/homebrew/Cellar/<name>/<version>/`, or under `/usr/local/Cellar/`),
  a MacPorts or Nix store path (`/opt/local/`, `/nix/store/<hash>-<name>/`),
  the folder above a `bin/` that an allowed path covers, or, for one of
  Apple's developer tools, the developer folder. A program
  elsewhere (`~/bin/tool`, `~/Downloads/x`) is allowed alone: its folder
  isn't, so it never opens the folder it happens to be in, and what else it
  needs there takes an allowed path;
- **the libraries it loads**, read from its load commands, and theirs, each
  with its installation as above (Homebrew's `openssl` for its `node`), and
  the links met on the way to each from the path that names it: Homebrew
  names a library by its `opt/` link (`/opt/homebrew/opt/pcre2/lib/…`,
  `opt/pcre2` leading into the Cellar), which is the path the loader
  opens. `@rpath` is looked up as the loader does: in the library's own
  rpaths, then in those of what loaded it, up to the program's.

Not what it finds at run time: a Python package in the person's home
needs an allowed path, as anything there does, and so does a program's
own settings outside its installation (Homebrew's `git` reads
`/opt/homebrew/etc/gitconfig` as it starts, and stops when it's refused).
A program that compiles as it runs (Swift's interpreter) may need its
sandbox to allow it; what exactly is still to be tried.

`wrappa plan` shows each program a step uses, as resolved, under the step
(`# uses node /opt/homebrew/Cellar/node/23.1.0/bin/node, installation
/opt/homebrew/Cellar/node/23.1.0`, then its interpreter in brackets), and
the JSON form has them as the step's `programs`
([building/planning.md § "Its schema"](building/planning.md#its-schema)). A [layer](glossary.md#layer)'s key
holds a hash of each, and of each interpreter, so a step run with another
version is run again ([building/layers.md](building/layers.md)).

### The search path

A step's `PATH` is worked out when the build is planned, from the search
path wrappa is given: the CLI gives its own `PATH`, and the Swift API takes
one, its own process's by default. A GUI app started by `launchd` has only
macOS's folders on its own, so a caller wanting the person's shell's `PATH`
gives it.

- **It keeps the search path's order**, so the shell finds the same
  program planning resolved: with `/opt/homebrew/bin` before `/usr/bin`,
  `RUN git` runs Homebrew's `git` in the step as it's planned, not macOS's.
  Of the search path's folders, it keeps:
  - **each covered by an allowed path**: with `--allow-path
    /opt/homebrew`, `/opt/homebrew/bin` is on it;
  - **macOS's own** (`/usr/bin`, `/bin`, `/usr/sbin`, `/sbin`), always;
    those the search path lacks go at its end;
  - **the folder of each program the step uses**, and of its interpreter,
    where the search path has it, so the shell finds the program: the
    folder it was found in (`/opt/homebrew/bin`), not its real one. Only
    that program is allowed: another in its folder is still refused, as
    "Operation not permitted".
- **An `xcrun` stub's program goes just before the stub**: the developer
  folder's `usr/bin/` (or its toolchain's) is put just before the folder
  the stub was found in, so the shell runs the developer folder's program,
  not the stub ([How one is resolved](#how-one-is-resolved)). Another
  developer tool there that the step doesn't use is refused, as any
  program it doesn't use is.
- **The plan records it, and a layer's key holds it**, so a build with
  another `PATH` is another build.

An executable handler's processes get the same `PATH` as a `RUN` would.

## RUN's sandbox

A `RUN`'s shell, and everything it starts, runs under `sandbox-exec` with a
profile that denies by default. So does a `START`ed [process](glossary.md#process), its profile
fixed as it starts
([wrappfile/processes-and-mounts.md](wrappfile/processes-and-mounts.md)). It may:

- **read and write** the step's tree (the whole app), the stores its mounts
  link to, those of the `MOUNT`s in place as it starts, and its own
  temporary folder;
- **read and run** what [Paths outside the app](#paths-outside-the-app) allows the
  build to read (its allowed paths and the paths its inputs give), the files
  its `bind` and `fetch` mounts bring, the Mac's own system files, and the
  [programs it uses](#programs-a-step-uses);
- **reach the network** only with `--network=default`, and then all of it,
  as the sandbox can't allow one host and refuse another
  ([Network access](#network-access));
- **reach a started process** alive beside it only as the process's command
  runner allows (Wine's server socket);
- and do **nothing else**: not read the person's files, nor write outside the
  app.

Its `HOME` and `TMPDIR` are its temporary folder, removed after the step
([wrappfile/instructions.md § "RUN"](wrappfile/instructions.md#run)).

- **The profile names real paths.** The kernel checks `/private/var/…`, not
  the `/var/…` link, so each path is resolved before it's written into the
  profile.
- **`/` itself must be readable**, the folder alone, not what's in it, or the
  shell stops before it starts. Its listing must be readable too, not only
  its details.
- **The folders above what it may reach have their details readable**, not
  their listings or what else is in them, so a program can work out its
  own real path (Xcode's `python3` does, as it starts).
- **`sandbox-exec` is deprecated**, but works on macOS 15, 26 and 27. What
  would replace it if macOS dropped it is open: App Sandbox can't, as its
  entitlements are fixed when a program is signed, not given a profile for
  each step
  ([implementation-notes.md § "Risks the spec review found"](implementation-notes.md#risks-the-spec-review-found)).
- **A denial looks like the program failing**: "Operation not permitted".

## Executable handlers' sandbox

An [executable handler](extensions/executable-handlers.md)'s own work, an
execute step or a download, runs under `sandbox-exec`, with a profile built
from what it said it needs when the build was planned
([extensions/extension-protocol.md § "What it needs"](extensions/extension-protocol.md#what-it-needs)):
its `fs-access`. It may:

- **read and write** the step's tree, its own temporary folder, and the
  stores its mounts link to;
- **read** its own implementation, the Mac's own system files, and each path
  it said it needs, once [the rules above](#paths-outside-the-app) allow it
  (a checksum it gives is checked before the step). Its own implementation
  is its file (a bundle, all of it), the libraries it loads, and its
  shebang's interpreter with that interpreter's installation, but not the
  folder it's in: a file beside it, even one the build may read, is out of
  its reach unless it says it needs it. A `bind` mount's source is copied
  into its tree by wrappa before it starts, so it reads the copy; the
  source itself is out of its reach unless it says it needs it too;
- **read and run** the programs its `fs-access` names, each with its
  installation and libraries, as a `RUN`'s `--uses` are, and **write** the
  stores its `stores` need lets it write, read the others;
- **reach the network** only when it declares `network-access`, and then
  all of it, as a `RUN` with `--network=default` does
  ([Programs' own requests](#programs-own-requests));
- and do **nothing else**.

The URLs it declares (`network-access`) are checked against
[the rules for a request wrappa makes](#requests-wrappa-makes) when the build
is planned, and again as its step is given them, so its network is turned on
only for needs that were checked (an unpacker's steps a `describe` answers as
the build runs are checked then; clarified 2026-12-10). Each must be
allowed, or beneath an input's URL: a checksum on one doesn't allow it, as
wrappa never sees what the handler fetches itself, so can't check it
(clarified 2026-12-11). So are the paths it declares it may have wrappa download
(`downloads`), which wrappa downloads for it on request. One that declares
`unlisted-downloads` may also have wrappa download paths it couldn't list,
each checked against the same rules when it's asked for, so its own process
still needs no network. A request it makes itself that it didn't declare
isn't stopped, as for a `RUN`.

The programs it starts run in its sandbox with it. Each instruction it calls
is run by wrappa under that instruction's own rules. What it needs is shown
by `wrappa plan`, so everything a step reaches outside the tree is written
down before the build runs. While it's linted or planned, and while it
answers whether an archive or a path is its own, it may read only its own
implementation, the system's files and what the build may read, with no
network ([extensions/extension-protocol.md § "The planning sandbox"](extensions/extension-protocol.md#the-planning-sandbox)).

A [command runner](extensions/extension-points.md#register-command-runner)'s
work for a `RUN` or `START` runs in the same sandbox, from its own needs
alone: the `RUN`'s `--uses`, `--network` and `--mount` aren't added to it,
though its mounts are in place while it runs. Whatever it starts is
contained as a `RUN`'s programs are
([wrappfile/processes-and-mounts.md § "A `RUN`'s processes"](wrappfile/processes-and-mounts.md#a-runs-processes)),
but for programs it hands to a started process (`belongs-to`). The `stop`
that ends a process it `START`ed runs in that `execute`'s sandbox too, with
one more allowance: it may signal processes outside it, as the process it
stops is in another sandbox, its `execute`'s, by then
([extensions/extension-protocol.md § "Stopping a started process"](extensions/extension-protocol.md#stopping-a-started-process);
clarified 2026-12-11). What the `stop` starts is still contained, as a
step's programs are, and ended once it has answered (clarified
2026-12-11). A pid a runner's work names in `started` or `belongs-to` must
be a process in its own sandbox, as wrappa signals it later from outside
any
([extensions/extension-protocol.md § "`started`: the process's program"](extensions/extension-protocol.md#started-the-processs-program)).

A [core module](glossary.md#core-module)'s executable handlers, and wrappa's own, run inside wrappa,
not a sandbox. They declare what they need the same way, and wrappa's code
holds them to it (clarified 2026-12-11):

- **What they reach outside the tree, they reach through what wrappa
  gives them.** A path of the Mac's, a URL or a program their work asks
  for that its step didn't declare is refused, as a sandbox would refuse
  it; a download is wrappa's, as anyone's is. A store its `stores` need
  doesn't let it write is given to it to read only: asking to write it is
  refused, as a sandbox would refuse the write (clarified 2026-12-11).
  What their watching reaches is held to their watchable's `needs` the
  same way (clarified 2026-12-11).
- **The programs they start run under `sandbox-exec`**, with the profile
  their step's needs make, as a third party's whole process does, their
  output the step's. At launch, as any launch step's, they run
  unsandboxed ([At launch](#at-launch)).
- **What only a core module may do is named, one capability at a time**,
  given by a context only wrappa's own code gets, never by a need, so a
  third party's handler can't ask for it in v1: the rules Wine's server
  and the window server need beside a step's own, for the Wine programs
  the wine module starts; running `hdiutil`, which can't run in a step's
  sandbox, and signalling its own Wine processes to shut Wine down, from
  wrappa itself; and telling a launch's loading window what it waits for.
  What a capability allows is listed with the module that uses it
  ([modules/wine.md](modules/wine.md)), and none is recorded in the plan.
  Wine's server's rules are a folder, a socket and Mach names of its own;
  the window server's, which every Wine program at build gets as it may
  show a window, are every `mach-lookup`, and `iokit-open` and
  `ipc-posix-shm` of the names a window needs (clarified 2026-12-11,
  [modules/wine.md § "Wine and the window server"](modules/wine.md#wine-and-the-window-server)).
- **They can't be ended as a process can**: their work stops when it's
  cancelled, as wrappa's own code does.

## Network access

A request is held to rules like a path outside the app's, where wrappa can
hold it to them: where wrappa makes the request itself. A program's own
requests, from a `RUN`'s command or the program a [launch](glossary.md#launch) starts, can't be
checked one by one, as `sandbox-exec` can refuse the network but can't tell
one host from another. That's in keeping with what isolation is for: it
guards against accidents, not a program that sets out to reach the network.

### Requests wrappa makes

wrappa makes a request for an `ADD` of a URL and for a `RUN`'s `fetch`
mount ([caching.md § "The download cache"](building/caching.md#the-download-cache)),
and for an executable handler's declared download. A [path scheme](glossary.md#path-scheme)'s [handler](glossary.md#handler)
that downloads a path, `ftp://…` say, makes the request for wrappa: what it
said it will reach when it resolved the path is held to these rules as if
wrappa made it
([extensions/extension-points.md § "Downloading"](extensions/extension-points.md#downloading)).
A request is made only when one of these allows it:

1. **Whoever runs the build allowed it** with an allowed request
   ([Allowed requests](#allowed-requests)).
2. **What it fetches is pinned by a checksum** (`ADD --checksum`, a
   `fetch` mount's `sha256=`). The Wrappfile already says what it expects to
   get, and the build fails if it gets anything else, so it needs no allowing.
3. **Its URL is at or beneath a URL an input gives**, once resolved. If an
   input is `https://example.com/a/b`, then `https://example.com/a/b/c` and
   `https://example.com/a/b/c/../d` are allowed, but
   `https://example.com/a/b/../c` is not.

A `fetch` mount always has a hash, so it's always pinned. An `ADD` of a URL
without `--checksum` must be allowed by the first or third rule. A
[mirror](glossary.md#mirror) (`ADD --mirror`, a `fetch` mount's `mirror=`)
is pinned by the same checksum, which it can't be given without, so it
needs no allowing either
([wrappfile/instructions.md § "ADD"](wrappfile/instructions.md#add)).

### How a URL is resolved

A URL is checked once it's **resolved**: its scheme and host in lower case,
a default port (`:443`, `:80`) dropped, `.` and `..` segments taken out, and
percent-encoding made consistent. Its scheme, host and port must be the same
as the allowing URL's, and its path is compared segment by segment, so
`/a/b1` isn't beneath `/a/b`. A query and fragment are ignored when comparing.
A URL with a segment holding an encoded `/` (`%2F`), or that's `.` or `..`
only once decoded (`%2e%2e`), is never beneath an allowed URL, as what a
server makes of it can't be known; a host allowed alone still allows it.

A URL of another scheme, such as a registered
[path scheme](glossary.md#path-scheme)'s handler's `network-access` need
(`ftp://files.example.com/drift/`), is resolved and compared the same way,
its scheme kept as written; only an allowing URL of its own scheme allows
it, as a host allowed alone allows only `https` and `http` (clarified
2026-12-10).

### When it's checked

- **Planning checks every URL a step names**, and so does `wrappa lint` for
  what it can plan. A request that isn't allowed fails the plan, naming it,
  and says how it could be: allow it, pin it with a checksum, or give it as an
  input.
- **A redirect is checked as a request of its own**: each URL it leads to must
  be allowed too, unless the request is pinned, when the checksum alone
  decides.

### Allowed requests

- **Whoever runs the build gives them**: `--allow-net-req` ([cli.md](cli.md)),
  or the Swift API. None is allowed unless given.
- **Each is a URL**, allowing it and everything beneath it
  (`https://example.com/downloads/`), or a host alone, allowing every `https`
  and `http` URL on it (`example.com`), on any port.
- **`--allow-net-req=*`** allows any request, with a warning that requests
  aren't being checked (`any-request-allowed`), for someone trying a
  Wrappfile out.

### Programs' own requests

- **A `RUN` reaches the network only with `--network=default`**, written in
  the Wrappfile ([wrappfile/instructions.md § "RUN"](wrappfile/instructions.md#run)).
  Its sandbox can refuse the network, but not allow one host and refuse
  another, so a `RUN` has none of it or all of it. Like Docker's, a `RUN`
  that downloads is cached on its text, not on what it downloaded
  ([building/layers.md](building/layers.md)); pinning a download with a
  `fetch` mount or `ADD` instead keeps the build repeatable, and needs no
  network for the `RUN`.
- **An executable handler's step reaches the network only when it declares
  `network-access`**, and then all of it, for the same reason. Each URL it
  declares is checked, so a build that doesn't allow one is refused when
  it's planned; one it didn't declare, once it has the network, isn't
  stopped ([Executable handlers' sandbox](#executable-handlers-sandbox)).
- **The program a launch starts reaches whatever it likes**, as it runs
  unsandboxed ([At launch](#at-launch)).

## Stores

- **A store is the app's own** unless it is declared
  `--shared-by=key`, with a key the Wrappfile chose, which makes it an
  explicit connection shared by every app that declares the same key (one
  sign-in serving several games). An app's id is never invented for it,
  since the id decides which stores it reaches
  ([wrappfile/stores.md](wrappfile/stores.md)).
- **A build never reaches a kept store**: no step mounts, seeds or reads
  one, so nothing of the person's gets into an app built on their Mac, and
  no build changes what they made. A build's own data is in cache and
  session stores ([wrappfile/stores.md](wrappfile/stores.md)).
- **A build reads a store by its path only as a mount could**:
  `ADD store://defaults/drift.ini …` reads a cache or session store, with
  its lock, and its fingerprint in the step's key
  ([wrappfile/paths.md § "`store://`"](wrappfile/paths.md#store)).

## Engines

Second Chance's engines (Wine's drives, and what a sandbox adds to them) are
set aside with its other module features
([second-chance-modules.md § "Isolation in an engine"](second-chance-modules.md#isolation-in-an-engine)).

## At launch

**A launch is unsandboxed in wrappa's first version**: a decision, not an
oversight (Callum, 2026-11-21). A program the core starts runs as the
person, starting in the app's `Contents/`
([app-runtime.md § "Launching"](app-runtime.md#launching)), and each step of
a `LAUNCH` [block](glossary.md#block), an executable handler's included,
runs as the person too. It can reach whatever the person can.

- **Why**: a game run through Wine reaches the window server, audio,
  controllers and often the network, and what a sandbox would have to allow
  for that hasn't been worked out
  ([second-chance-modules.md § "Isolation in an engine"](second-chance-modules.md#isolation-in-an-engine)
  has what was found). A sandbox that refused something a program needs
  would fail in front of the person, not at build time.
- **A later version may sandbox a launch's `RUN`s**, with rules like a
  build's (the app and its stores readable, its stores writable, the
  network allowed), as a change recorded here.

## Tools

**A module's [tool](glossary.md#tool) runs unsandboxed**, as a launch
does (Callum, 2026-12-04): a person runs it on purpose, outside any
build, and it may read an app and its stores and change them (removing a
person's old shadows). It takes a store's lock before it changes the
store, as everything that uses one must
([wrappfile/stores.md § "How a lock is held"](wrappfile/stores.md#how-a-lock-is-held)).
It reaches whatever the person can, so a tool is trusted as a module's
code at launch is
([extensions/extension-points.md § "REGISTER TOOL"](extensions/extension-points.md#register-tool)).

## Deviations from Second Chance

| Deviation | Decided |
| --- | --- |
| A step's `PATH` holds the search path's folders covered by an allowed path, besides macOS's own, and a program a step names (a `RUN`'s first word or `--uses`, an executable handler's) is allowed with its interpreter, installation and libraries ([Programs a step uses](#programs-a-step-uses)). In Second Chance, a `RUN`'s `PATH` is macOS's folders alone. | Callum, 2026-11-14. |
| A path with no scheme is the Mac's file system: a relative one is in the app from its `Contents/` (in the Wrappfile's folder where a step reads a file of the Mac's), and an absolute one is the Mac's. In Second Chance, `/` is the app's `Contents/` everywhere but a shell `RUN`'s command. | Callum, 2026-11-13. |
| A request wrappa makes (an `ADD` of a URL, a `fetch` mount) is held to rules like a path outside the app's: allowed (`--allow-net-req`), pinned by a checksum, or at or beneath an input's URL. In Second Chance, every download is pinned by its hash, and nothing else is checked. | Callum, 2026-11-13. |
| A `RUN` may reach the network when it says so, `--network=default`, as Docker's `RUN --network` does, and then all of it, as `sandbox-exec` can't restrict one by host. In Second Chance, a shell `RUN`'s sandbox always refuses the network. | Callum, 2026-11-13; `--network`, defaulting to `none`, 2026-11-15. |
| A path outside the app is read when allowed, pinned by a checksum (so `ADD --checksum` takes a local path), or inside an input's path. Allowed paths may be anywhere on the Mac. In Second Chance, allowed paths are folders of the bundle's, and a path leaving the bundle's folder is refused. | Callum, 2026-11-13. |
