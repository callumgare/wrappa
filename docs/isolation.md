# Isolation

What a build, and the [app](glossary.md#app) it makes, can reach outside the app: the Mac's
files and the network.
What it may reach of a [store](glossary.md#store) is in
[wrapp/stores.md § "What a build may reach"](wrapp/stores.md#what-a-build-may-reach). The [`.wap` file](glossary.md#wap-file) [instructions](glossary.md#instruction) involved
are specified in [wrapp/overview.md](wrapp/overview.md), and what the app does when
opened in [app-runtime.md](app-runtime.md).

Isolation guards against accidents, not attacks
([goals-and-principles.md § 2](goals-and-principles.md#2-isolate-where-it-can-to-prevent-accidents)).
Code that runs in a build or an app is trusted not to be malicious. wrappa
keeps it to the app where it can, so a mistake (a [step](glossary.md#step) that writes in the
wrong folder, a program that searches every disk) stays inside it. It also
means whatever reaches outside is written down, where someone reading the
`.wap` file, or running the build, can see it. It is best effort and not a
security boundary.

## File system access

### Inside and outside the app

A path with no scheme is the Mac's ordinary file system
([wrapp/overview.md § "Syntax"](wrapp/overview.md#syntax)):

- **A relative path is in the app**, from its `Contents/`:
  `Resources/scummvm.icns`, `MacOS/tool`. A `RUN`'s command starts there
  too. `..` is the app's top level, so `../extra` is in the app as well.
- **An absolute path is the Mac's**: `/Volumes/Installer/setup.exe`.
- **Where a step reads a file of the Mac building it**, a relative path is in
  the `.wap` file's folder instead, as a Dockerfile's sources are in its build
  context: `ADD`'s local [source](glossary.md#source), a `bind` [mount](glossary.md#mount)'s
  `--source`.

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
   `.wap` file already says what it expects it to hold, and the build fails if it holds anything else, so it needs no
   allowing.
3. **It is inside a path an [input](glossary.md#input) gives**: the path itself, or one beneath
   it once fully resolved. If an input is `/a/b/c`, then `/a/b/c/d` and
   `/a/b/c/d/../d1` are allowed, but `/a/b/c/../../c1` is not.
4. **It is one of the Mac's own system files, read by a `RUN`'s command**,
   or the shell and its tools couldn't run ([RUN's sandbox](#runs-sandbox)):
   [The Mac's own system files](#the-macs-own-system-files).
5. **It's part of a program a step uses**, named in the `.wap` file or by an
   [executable handler](glossary.md#executable-handler) ([Programs a step uses](#programs-a-step-uses)): the
   program, its interpreter, their installations and the libraries they
   load.

This includes a [module](glossary.md#module)'s file (`USE`, [modules/overview.md](modules/overview.md#importing)).

### The Mac's own system files

What macOS installs and keeps itself, and nothing a person or another
installer adds:

- `/System`, `/bin`, `/sbin`, and `/usr` except `/usr/local`;
- `/Library/Apple`, and `/private/etc`, `/private/var/select` (which shell
  `/bin/sh` is), `/private/var/db/timezone` and `/private/var/db/dyld`, which
  programs read as they start, but nothing in them is run;
- the devices every program uses: `/dev/null`, `/dev/zero`, `/dev/random`,
  `/dev/urandom`, `/dev/tty`, `/dev/fd` and `/dev/dtracehelper`;
- the names of what's in `/`, and the details, never the contents, of the
  folders above a path it may read.

Not `/usr/local` (Intel Homebrew's), `/opt` (Apple silicon Homebrew's and
MacPorts'), the rest of `/Library`, or `/Applications`: a program there is
allowed only as a program a step uses
([Programs a step uses](#programs-a-step-uses)) or by an allowed path.

The `.wap` file's own folder isn't allowed for being the `.wap` file's. A file
beside it is read only when one of these allows it, usually an allowed
path (`--allow-path assets/`, run from the `.wap` file's folder).

A build never **writes** outside the app, except to the stores its steps
mount and the step's own temporary folder.

### How a path is resolved

A path is checked once it's **fully resolved**: made absolute, `.` and `..`
taken out, and every symbolic link followed. It's compared component by
component, so `/a/b/c1` isn't beneath `/a/b/c`. A link inside an allowed folder
that leads out of it reaches a path outside, which is allowed only if
something else allows it.

### When it's checked

- **Planning checks every path a step names**, and `APP --icon`'s. `wrappa lint`
  does too, in every stage and branch
  ([cli/lint.md § "What it checks"](cli/lint.md#what-it-checks)). A path that
  isn't allowed fails the [plan](glossary.md#plan), naming it, and says how it
  could be: allow it, pin it with `--checksum`, or give it as an input.
- **A step checks again as it reads**, as a link can change between planning
  and the step.
- **A `RUN`'s command is held to it by a sandbox**, as what a program opens
  isn't known until it runs ([RUN's sandbox](#runs-sandbox)).

### Allowed paths

- **Whoever runs the build gives them**: `--allow-path` ([cli/plan.md § "wrappa plan"](cli/plan.md)), or
  the [Swift API](swift-api.md). None is allowed unless given.
- **Each is a folder or a file**, anywhere on the Mac. Given on the command
  line, a relative one is from the current directory
  ([cli.md](cli.md)), not the `.wap` file's folder. A folder allows
  everything beneath it.
- **`--allow-path=*`** allows any path, with a warning that paths outside the
  app aren't being checked, for someone trying a `.wap` file out.

## Programs a step uses

A step that starts a program from outside macOS (Homebrew's `node`, a
script whose shebang names `python3`) needs to read and run that program's
files. wrappa allows them when the `.wap` file, or an executable handler, names
the program, so what's run is still written down.

### Which programs

- **A `RUN`'s first [word](glossary.md#word)**, the program its command starts, when it's a
  path or a bare name, in the command a
  [command runner](extensions/extension-points.md#register-command-runner)
  rewrote it to, if one did. Only the first word: wrappa doesn't parse the shell,
  so `cd x && node …`, `env A=1 node …` or a pipeline's later commands
  aren't seen. One that names no program (`export`, `if`, `A=1`) is skipped.
  So `RUN export GAME_DIR=… && ./install.sh` uses no program wrappa sees,
  and `--uses` names one it should.
- **Each a `RUN` names with `--uses`**, for those
  ([RUN](wrapp/instructions/run.md)).
- **An executable handler's own file**, and each program it says it needs
  (`fs-access` with a `program`, [extensions/protocol/needs.md § "What it needs"](extensions/protocol/needs.md#what-it-needs)).

<details>
<summary>Full rules: the shell's reserved words and built-ins</summary>

A first word that names no program is skipped:

- **An assignment** (`A=1`).
- **One of the shell's reserved words, unquoted** (`if`, `for`, `time`, `{`,
  `!`, …, or a `(`).
- **One of its built-ins, quoted or not.** Quoting stops only a reserved word
  from being one: `'exec'` and `"export"` run the built-in, so a value read
  into the first word, quoted as a value is, can name one. The built-ins
  skipped are:
  - the special ones (`export`, `set`, `exec`, …);
  - those the shell runs itself though macOS has a program of their name
    (`cd`, `read`, `wait`, `command`, …), as that program is only a script
    that runs the built-in;
  - the rest of `/bin/sh`'s (bash's: `declare`, `local`, `pushd`, `shopt`, …),
    which macOS has no program of.
- **A word the shell works out** (`$CC`, a glob), as wrappa can't know what it
  names.

A built-in that macOS also has as a program of its own (`echo`, `test`,
`printf`, `true`, `false`, `kill`, `pwd`) is a program, found as one
(`/bin/echo`), though the shell runs its own. So a launch's `RUN echo …`
records `echo`, which every Mac has.

</details>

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
   ([building/what-builds-keep.md § "A script's interpreter"](building/what-builds-keep.md#a-scripts-interpreter)).
4. **One of Apple's `xcrun` stubs** (`/usr/bin/swift`, `/usr/bin/python3`,
   `/usr/bin/git`) hands off to the active developer folder
   (`xcode-select -p`), so that folder's program is the one resolved. With
   no developer folder, the plan fails, naming the program and that it
   needs Xcode's Command Line Tools (`needs-command-line-tools`). A stub is
   named bare (`git`, `#!/usr/bin/env python3`): named by its path, it fails
   the plan (`developer-tool-by-path`).
5. **One that isn't found fails the plan**, naming it and the step.

<details>
<summary>Full rules: Apple's <code>xcrun</code> stubs</summary>

- **A stub is an executable in `/usr/bin` that links `libxcselect.dylib`.** The
  program it hands off to is the one of its name in `<developer
  folder>/usr/bin/`, or else in
  `<developer folder>/Toolchains/XcodeDefault.xctoolchain/usr/bin/`.
- **The stub itself can't run in a step's sandbox**: it reads
  `/var/db/xcode_select_link` and Xcode's own files, runs `xcodebuild`,
  and writes a cache outside the step. So the program it hands off to
  is what runs, found first on the step's `PATH`
  ([The search path](#the-search-path)).
- **Named by its path**, as a `RUN`'s first word, a `--uses` or a shebang
  (`/usr/bin/git`, `#!/usr/bin/python3`), it would be the stub that
  runs, so the plan fails, saying to name it bare.

</details>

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
  the links met on the way to each from the path that names it. Homebrew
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
([formats/plan.md § "A step's run"](formats/plan.md#a-steps-run)). A [layer](glossary.md#layer)'s key
holds a hash of each, and of each interpreter, so a step run with another
version is run again ([building/what-builds-keep.md](building/what-builds-keep.md#layers)).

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
    that program is allowed: another in its folder is still refused, hidden
    from the step, so the shell reports it not found.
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
profile that denies by default. So does a [process](glossary.md#process) `RUN --detach` starts, its profile
fixed as it starts
([wrapp/processes-and-mounts.md](wrapp/processes-and-mounts.md)). It may:

- **read and write** the step's tree (the whole app), the stores its mounts
  link to, those of the `MOUNT`s in place as it starts, and its own
  temporary folder;
- **read and run** what [Paths outside the app](#paths-outside-the-app) allows the
  build to read (its allowed paths and the paths its inputs give), the files
  its `bind` and `fetch` mounts bring, the Mac's own system files, and the
  [programs it uses](#programs-a-step-uses);
- **reach the network** only with `--network=default`, and then all of it,
  as the sandbox can't allow one host and refuse another
  ([Network access](#network-access)). With it, the step also reads what
  finding a host and checking a server's certificate need:
  `/Library/Keychains` (the Mac's keychains, not the person's),
  `/private/var/db/mds` and `/private/var/run`;
- **reach a started process** alive beside it only as the process's command
  runner allows (Wine's server socket);
- **reach Wine's server and the window server**, for a program the
  [wine module](modules/wine/running-programs.md#running-programs) runs, which
  may show a window. To do so it may talk to any macOS service, and read
  and write Wine's server's folder, `/private/tmp/.wine-<uid>`;
- and do **nothing else**: not read the person's files, nor write outside the
  app.

Its `HOME` and `TMPDIR` are its temporary folder, removed after the step
([RUN](wrapp/instructions/run.md)).

- **A denial looks like the program failing**: "Operation not permitted", or,
  for a program the step doesn't use, the shell not finding it.
- **User names can't be looked up**: `id -un` prints the user's number.

> **Not yet supported:** a system tool that needs macOS services beyond the
> profile's fixed list, such as `security`, or `ditto` copying extended
> attributes.

An [executable handler](extensions/executable-handlers.md)'s work runs in a
sandbox too, made from what it said it needs
([extensions/executable-handlers.md § "What it may reach"](extensions/executable-handlers.md#what-it-may-reach)).
How a step's sandbox is made is in
[internals/sandbox-and-processes.md § "A step's profile"](internals/sandbox-and-processes.md#a-steps-profile).

## Network access

A request is held to rules like a path outside the app's, where wrappa can
hold it to them: where wrappa makes the request itself. A program's own
requests, from a `RUN`'s command or the program a [launch](glossary.md#launch) starts, can't be
checked one by one, as `sandbox-exec` can refuse the network but can't tell
one host from another. That's in keeping with what isolation is for: it
guards against accidents, not a program that sets out to reach the network.

### Requests wrappa makes

wrappa makes a request for an `ADD` of a URL and for a `RUN`'s `fetch`
mount ([building/what-builds-keep.md § "The download cache"](building/what-builds-keep.md#the-download-cache)),
and for an executable handler's declared download. A [path scheme](glossary.md#path-scheme)'s [handler](glossary.md#handler)
that downloads a path, `ftp://…` say, makes the request for wrappa: what it
said it will reach when it resolved the path is held to these rules as if
wrappa made it
([extensions/extension-points.md § "Downloading"](extensions/extension-points.md#downloading)).
A request is made only when one of these allows it:

1. **Whoever runs the build allowed it** with an allowed request
   ([Allowed requests](#allowed-requests)).
2. **What it fetches is pinned by a checksum** (`ADD --checksum`, a
   `fetch` mount's `--sha256`). The `.wap` file already says what it expects to
   get, and the build fails if it gets anything else, so it needs no allowing.
3. **Its URL is at or beneath a URL an input gives**, once resolved. If an
   input is `https://example.com/a/b`, then `https://example.com/a/b/c` and
   `https://example.com/a/b/c/../d` are allowed, but
   `https://example.com/a/b/../c` is not.

A `fetch` mount always has a hash, so it's always pinned. An `ADD` of a URL
without `--checksum` must be allowed by the first or third rule. A
[mirror](glossary.md#mirror) (`ADD --mirror`, a `fetch` mount's `--mirror`)
is pinned by the same checksum, which it can't be given without, so it
needs no allowing either
([ADD](wrapp/instructions/add.md)).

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
(`ftp://files.example.com/openttd/`), is resolved and compared the same
way, its scheme kept as written; only an allowing URL of its own scheme allows
it, as a host allowed alone allows only `https` and `http`.

### When it's checked

- **Planning checks every URL a step names**, and so does `wrappa lint`, in
  every stage and branch
  ([cli/lint.md § "What it checks"](cli/lint.md#what-it-checks)). A request that
  isn't allowed fails the plan, naming it, and says how it could be: allow it,
  pin it with a checksum, or give it as an input.
- **A redirect is checked as a request of its own**: each URL it leads to must
  be allowed too, unless the request is pinned, when the checksum alone
  decides.

### Allowed requests

- **Whoever runs the build gives them**: `--allow-net-req` ([cli/plan.md § "wrappa plan"](cli/plan.md)),
  or the Swift API. None is allowed unless given.
- **Each is a URL**, allowing it and everything beneath it
  (`https://example.com/downloads/`), or a host alone, allowing every `https`
  and `http` URL on it (`example.com`), on any port.
- **`--allow-net-req=*`** allows any request, with a warning that requests
  aren't being checked (`any-request-allowed`), for someone trying a
  `.wap` file out.

### Programs' own requests

- **A `RUN` reaches the network only with `--network=default`**, written in
  the `.wap` file ([RUN](wrapp/instructions/run.md)).
  Its sandbox can refuse the network, but not allow one host and refuse
  another, so a `RUN` has none of it or all of it. Like Docker's, a `RUN`
  that downloads is cached on its text, not on what it downloaded
  ([building/what-builds-keep.md](building/what-builds-keep.md#layers)); pinning a download with a
  `fetch` mount or `ADD` instead keeps the build repeatable, and needs no
  network for the `RUN`.
- **An executable handler's step reaches the network only when it declares
  `network-access`**, and then all of it, for the same reason. Each URL it
  declares is checked, so a build that doesn't allow one is refused when
  it's planned; one it didn't declare, once it has the network, isn't
  stopped ([extensions/executable-handlers.md § "What it may reach"](extensions/executable-handlers.md#what-it-may-reach)).
- **The program a launch starts reaches whatever it likes**, as it runs
  unsandboxed ([At launch](#at-launch)).

## At launch

**A launch is unsandboxed.** A program the launcher starts runs as the
person, starting in the app's `Contents/`
([app-runtime.md § "Launching"](app-runtime.md#launching)). Each step of
a `LAUNCH` [block](glossary.md#block), an executable handler's included,
runs as the person too. It can reach whatever the person can.

A game run through Wine reaches the window server, audio, controllers and
often the network, and what a sandbox would have to allow for that hasn't been
worked out ([internals/wine.md § "What the spike found"](internals/wine.md#what-the-spike-found)
has what was found). A sandbox that refused something a program needs
would fail in front of the person, not at build time.

> **Not yet supported:** a sandbox for a launch's `RUN`s, with rules like a
> build's.

## Tools

**A module's [tool](glossary.md#tool) runs unsandboxed**, as a launch
does: a person runs it on purpose, outside any
build, and it may read an app and its stores and change them (removing a
person's old shadows). It takes a store's lock before it changes the
store, as everything that uses one must
([wrapp/stores.md § "How a lock is held"](wrapp/stores.md#how-a-lock-is-held)).
It reaches whatever the person can, so a tool is trusted as a module's
code at launch is
([extensions/extension-points.md § "REGISTER TOOL"](extensions/extension-points.md#register-tool)).
