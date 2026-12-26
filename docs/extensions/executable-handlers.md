# Writing a handler program

[Tutorial: your first executable handler](first-handler.md) writes one
step by step.

A handler is what [`REGISTER`](extension-points.md#register) adds to an
extension point: a block of [statements](../glossary.md#statement), or a
program at a path. The program is an **executable handler**. It's for what
chaining statements can't do: reading an installer's files, converting an icon, editing a format
no instruction knows, resolving a path by rules a pattern can't express,
downloading by a protocol wrappa doesn't speak, running a command a shell
can't run as written.

```wrapp
REGISTER INSTRUCTION install-fonts tools/install-fonts.artifactbundle
REGISTER UNPACKER tools/unpack-installshield
REGISTER PATH-SCHEME ftp tools/ftp

STAGE game FROM install
  INSTALL-FONTS --fonts=["arial", "times"]
  ADD --checksum=sha256:… --unpack ftp://files.example.com/openttd/data.cab Resources/data/
END
```

A custom instruction whose handler is executable is a **code instruction**.

This page says what an executable handler does and how a `.wap` file uses one.
How wrappa talks to it, message by message, is the extension protocol:
[messages and processes](protocol/messages.md),
[what wrappa asks](protocol/actions.md) and
[what a handler asks for](protocol/needs.md). `WrappaExtensionKit` speaks it for
a handler [written in Swift](swift-handlers.md).

## Registering one

```wrapp
REGISTER <extension point> [<options>]… [--checksum=sha256:<hash>] <path>
```

- **`<path>` is its implementation**, one of:
  - **an executable**;
  - **a SwiftPM artifact bundle** (`.artifactbundle`): an `info.json` and an
    executable for each architecture, the one for the Mac building being
    used, as Swift package plugins ship their tools. Its `info.json`
    (`schemaVersion` `1.0`) must list exactly one artifact, of type
    `executable`, and the variant used is the one whose `supportedTriples`
    holds the triple of the Mac the build is planned for
    (`arm64-apple-macosx` or `x86_64-apple-macosx`; the caller's
    `Configuration.mac`, or the Mac wrappa runs on:
    [swift-api.md § "Configuring"](../swift-api.md#configuring)). A
    bundle with no such variant, or with other than one artifact, fails the
    plan, naming it.

  It's always built already: wrappa doesn't compile one, as compiling needs
  Xcode's tools, which a Mac as it comes doesn't have
  ([goals-and-principles.md § "Works on a standard macOS install"](../goals-and-principles.md#works-on-a-standard-macos-install)).
  A Swift package's folder is refused, except a core module's.
- **A script is fine**: an executable file with a shebang (`#!/bin/sh`,
  `#!/usr/bin/env swift`) is run by its interpreter, which is allowed with
  its installation ([isolation.md § "Programs a step uses"](../isolation.md#programs-a-step-uses)).
  An interpreter that isn't part of macOS is the author's choice
  ([goals-and-principles.md § "Works on a standard macOS install"](../goals-and-principles.md#works-on-a-standard-macos-install));
  a Mac without it fails the plan, naming it.
- **The path is read as `USE`'s is**: written out, never worked out from a
  value. So is a code instruction's name, as its signature is asked before
  the `.wap` file runs (one with `${…}` fails its line, `not-written-out`).
  A relative path is in the `.wap` file's folder (a module's own, in a
  module), and it's read only when allowed, pinned by `--checksum`, or
  inside an input's path
  ([isolation.md § "Paths outside the app"](../isolation.md#paths-outside-the-app)).
  `--checksum` is of the file's bytes for an executable, and the
  [folder checksum](../wrapp/instructions/add.md) for a bundle.
  A pinned one is copied into a folder of wrappa's own, the copy is
  checked against `--checksum`, and the copy is what runs, so a file
  swapped at the path after it's checked never runs. So a pinned script
  can't reach files beside it through its own path; a bundle is copied
  whole, its symlinks as links (the folder checksum hashes a link's
  target, not what it leads to). A pinned bundle with a symlink leading
  out of it (an absolute one, or one whose `..`s climb out, its own links
  followed) is refused, `handler-unusable`, as what it leads to isn't
  pinned. An unpinned one runs from its path. So the file that runs is
  hashed again each time a process of it starts, whatever it's asked (an
  instruction's `execute`, a path scheme's `resolve` or `download`, an
  unpacker's `match`, `describe` or `execute`), and as it's copied into the
  app for a launch ([In a launch](#in-a-launch)). One that isn't the file
  the build was planned with fails the step that would run it, or the
  build, for the app's copy (`step-failed`), naming it. This holds for
  every process, not only an execute step's. Like every check in
  isolation, this guards against accidents: a file changed between its hash and its
  run isn't caught.
- **A core module's** names the module's own folder of Swift,
  `./Handlers/`, with no `--checksum`: compiled when wrappa itself is, and
  part of it, so nothing is read, hashed or sandboxed to ask it
  ([modules/overview.md § "Core modules"](../modules/overview.md#core-modules)).
  Every handler the module registers is in that one folder, and the
  revision wrappa gives it covers the folder and what it compiles against
  (the kit, the module's library).
- **One program can serve several registrations**, of one extension point
  or several: each request names the extension point it's for and the name
  it was registered under, if it has one
  ([protocol/messages.md § "Requests and responses"](protocol/messages.md#requests-and-responses)).
  The wine module's `./Handlers/` is its tools `audit` and `shadows`,
  its editor and its mount types, among others.
  Registering it for one it doesn't serve fails when it's first asked.

## When it's asked

wrappa asks a handler at four times, the **phases**: when a `.wap` file is
linted, when a build is planned, when it's built, and when the app is
launched. What it's asked depends on its extension point. The last column is
what it's sent, and what it answers:

| Extension point | `lint` | `plan` | `build` | `launch` | Protocol |
| --- | --- | --- | --- | --- | --- |
| [`INSTRUCTION`](extension-points.md#register-instruction) | What's your signature? Is this use right? | What are this use's statements? | Do this step's work | Do this step's work | [Statements](protocol/actions.md#statements) |
| [`UNPACKER`](extension-points.md#register-unpacker) | | Is this archive yours? What are the statements to unpack it? | The same, for an archive only a build has; do this step's work | | [The actions](protocol/actions.md#the-actions) |
| [`PATH-SCHEME`](extension-points.md#register-path-scheme) | Is this path right? | What does this path mean? | Download this path | What does this path mean (one only a launch knows)? Download it | [Resolving](protocol/actions.md#resolving) |
| [`EDITOR`](extension-points.md#register-editor) | Is this edit right? | What are the statements that make it? | Do this step's work | Do this step's work | [The actions](protocol/actions.md#the-actions) |
| [`COMMAND-RUNNER`](extension-points.md#register-command-runner) | Is this command yours, and is it right? | Is this command yours? Rewritten how, or with what statements? | Do this step's work; stop a process it started | Do this step's work; stop a process it started | [Running a command](protocol/actions.md#running-a-command) |
| [`MOUNT-TYPE`](extension-points.md#register-mount-type) | What's your signature? Is this mount right? | What are the statements that place it, and those that remove it? | Do this step's work | Do this step's work | [Mount types](protocol/actions.md#mount-types) |
| [`TOOL`](extension-points.md#register-tool) | What's your signature? | | | | [Tools](protocol/actions.md#tools) |
| [`WATCHABLE`](extension-points.md#register-watchable) | What's your signature? | | Watch until the signal is disarmed | Watch until the signal is disarmed | [Watching](protocol/actions.md#watching) |

- **A tool's work is done in a phase of its own**, `tool`, when a person or a
  caller runs it, outside any build.
- **Asking and doing are separate.** Linting and planning only ask: the
  handler answers, reading what the build may read, writing nothing, with no
  network, so its answer depends on what it's asked alone and can be cached.
  Its work is done later, in a step, in a sandbox built from what it said it
  needs.
- **A plan's answer is statements**: an **instruction statement** (`ADD`,
  `RUN`, `TRIGGER`, …), planned as if written in the `.wap` file, or an
  **execute step**: a piece of the handler's own work, done when the step
  runs, with what it said it needs and the instructions it will call.
- **A code instruction's [signature](../glossary.md#signature) is asked
  once, in advance**: its options and arguments, their kinds, where it may
  be used (`build` and/or `launch`), and what it returns, so `lint`, `fmt` and the plan
  read it without asking about each use
  ([Its signature](#its-signature)). A mount type's, a tool's and a
  watchable's are asked once too. Everything else is found out by
  asking: a use given a value the instruction refuses, or one it can't do
  where it's used, says so when it's linted or planned.

## Code instructions

```wrapp
REGISTER INSTRUCTION [--checksum=sha256:<hash>] <name> <path>

<NAME> [--<option>=<value>]… [<argument>…]
```

- **`<name>`** follows the rules for any custom instruction's name
  ([REGISTER INSTRUCTION](../wrapp/instructions/register.md#register-instruction)),
  and it can be defined, and is used, wherever a block one can be.
- **Its options and arguments are its own**: its signature declares them,
  and the instruction checks their values. An option it doesn't take, or a
  value it refuses, fails the lint or the plan.
- **`${…}` is substituted before it sees them**, as for any instruction.
- **`--monitor-process=<signal>` is wrappa's**, handled and not passed on:
  as for a `RUN`, it [arms](../glossary.md#armed) a signal with parameters
  with the program the use runs, until that program ends
  ([wrapp/states-and-signals.md § "Arming a signal"](../wrapp/states-and-signals.md#arming-a-signal)).
  Only a use with one execute step marked as the process takes it
  ([As a process](#as-a-process)); on any other, it fails the plan.
- **It may return a [handle](../glossary.md#handle)**, which the line
  using it names with `AS`, as a block custom instruction's `RETURN` does
  ([RETURN](../wrapp/instructions/return.md)). Its
  signature gives the handle's kind, so a use is checked without planning
  (a process given to `--monitor-process` is an error), and its plan's
  answer says which of its statements makes it
  ([protocol/actions.md § "The actions"](protocol/actions.md#the-actions)).

One use, from its lint to its work:

```mermaid
sequenceDiagram
  participant W as wrappa
  participant H as The handler
  participant L as The app's launcher
  W->>H: lint: what's your signature?
  H-->>W: its options, arguments and where it may be used
  opt wrappa lint
    W->>H: lint: is this use right?
    H-->>W: nothing wrong, an error, or warnings
  end
  W->>H: plan: what are this use's statements?
  H-->>W: instruction statements and execute steps
  alt used in a build
    W->>H: build: do this execute step's work
    H->>W: its declared calls and downloads
    W-->>H: each one's result
    H-->>W: done, or an error
  else used in a launch
    W->>L: the planned statements, with a copy of the program
    L->>H: launch: do this execute step's work
    H->>L: its declared calls and downloads
    L-->>H: each one's result
    H-->>L: done, or an error
  end
```

### Its signature

A code instruction's signature is asked of its program, the one place it's
written, with the protocol's `signature` action:

- **It's given only the name it's registered under**, and answers the
  same whatever it's used for: its
  options and arguments in the [schema language](../wrapp/types.md),
  where it may be used, `build` and/or `launch` (`used-in`, as the kit's
  `usableIn` declares it), and the kind of handle it returns, if any.
  wrappa expands `used-in` to the [body contexts](../glossary.md#body-context) it may be
  written in: `build` to the top level, a stage, a handler and a build's end,
  `launch` to a launch and its `ON` bodies.
- **It's asked as `lint` asks**, in the planning sandbox: no network,
  nothing written.
- **It's asked again only when the program changes**, as its answer is cached
  ([protocol/actions.md § "Signatures"](protocol/actions.md#signatures)).
- **With no answer** (the program is missing, or built for another kind of
  Mac), `fmt` falls back to the file's indentation and says so, and `lint`
  reports the instruction's uses as unchecked rather than wrong.
- **`WrappaExtensionKit` answers it from the instruction's declarations**
  ([swift-handlers.md § "What it takes, and where it's used"](swift-handlers.md#what-it-takes-and-where-its-used)),
  so it can't drift from what the instruction takes.

### When the build is planned

The instruction is asked for the use's **statements**, each fully planned
(`ADD --checksum=sha256:4c13… --unpack https://example.com/arial.zip
SharedSupport/fonts/`), in order.

- **Each statement is checked as if it were written in the `.wap` file**:
  isolation, `--checksum`, the stores it mounts. One that would fail, fails
  the plan, so `wrappa lint` catches it.
- **An execute step says what its work needs** beyond the tree: files of the
  Mac's to read, programs to run, paths it may download, mounts
  ([What it may reach](#what-it-may-reach)), and **the instructions it will
  call**, in order, each fully planned. Each is checked as a statement is, and
  shown by `wrappa plan`.
- **`wrappa plan` shows the statements under the use's**, and an execute
  step's calls under it:

  ```text
  STAGE game FROM install
    INSTALL-FONTS --fonts=["arial", "times"]
      ADD --checksum=sha256:4c13… --unpack https://example.com/arial.zip SharedSupport/fonts/
      ADD --checksum=sha256:9a1f… --unpack https://example.com/times.zip SharedSupport/fonts/
      install-fonts: rewrite font table
        # needs {"fs-access":[{"checksum":"sha256:…","path":"/Library/Fonts/fonts.table"}]}
        RUN fc-cache -f SharedSupport/fonts
  END
  ```

- **Its statements are where the use is**: a relative path of the Mac's in
  them is read from the folder of the file the use is written in, as if
  written at the use, whoever registered the instruction. In the plan's
  JSON, each is among its `statements` with `origin`, the use it came from
  and the handler, in place of a place in a file, and its runs are `in` the
  use's ([formats/plan.md § "Statements"](../formats/plan.md#statements)).
- **Its statements can't depend on the tree**, which doesn't exist yet when
  the build is planned. Its work, when it's built, can read the tree; which
  statements it has and which instructions it calls can't change because of it.
- **It may set states**: the new values of states declared where it's used,
  as if a `SET` for each were written after its statements. As for any `SET` in a
  build, each value is known when planning. This is how an instruction tells
  a path scheme about a new drive
  ([wrapp/states-and-signals.md](../wrapp/states-and-signals.md)).
  A use whose execute step is skipped, where there's no tree (a target's
  top level, a module's), sets nothing, as what it sets is what its step
  did
  ([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).
- **It names states as they're named where it was registered**, in what it's
  told and what it sets: a module's handler names its module's states by
  their short names (`drives`, not `wine::drives`), whatever the importer
  called the module. A handler the `.wap` file registered names a module's
  as the `.wap` file does (`wine::drives`). So with the stores its
  statements need: a module's handler names its module's by their short
  names (`store://gstreamer-build`), wherever it's used, and a store its
  module doesn't have by its name where it's used, as a store an
  importer's mount gives its type in a setting (`source=store://saves`) is.
  A module's handler may set its own module's states, even used in an
  importer's stage, as the module's instructions are how its states
  change; another's handler may only set the states it could `SET`
  ([SET](../wrapp/instructions/set.md)).
- **It may declare [signals](../glossary.md#signal) of its own**, which its
  execute steps trigger while they run, to report progress: each a name and
  its data's schema. They're named as its states are: a module's handler
  gives a short name (`download`), which the importer reads through the
  module's namespace (`steam::download`). They're in the plan, so a caller
  can follow them and `lint` checks each read of their data, and an `ON`
  may listen to them
  ([wrapp/states-and-signals.md § "A code instruction's signals"](../wrapp/states-and-signals.md#a-code-instructions-signals)).
- **One whose statements are all instruction statements is expanded** into
  them, as a custom instruction's block is: each its own statement, layered as that
  instruction is (so an `ADD` among them keeps none), and it's never run when
  the build runs.

### When it's built

Each statement runs in turn. An instruction statement runs as it would
written out; an execute step asks the handler to do its work in the stage's tree.

- **Its work is sandboxed to what it said it needs**
  ([What it may reach](#what-it-may-reach)), and it can start programs,
  which run in its sandbox with it.
- **It makes its declared calls as it goes**, each the next one declared,
  compared with the call as its plan's answer declared it (its
  instruction, options in order and arguments, equal as JSON), and run as
  wrappa planned it from that declaration
  ([protocol/needs.md § "`call`: running an instruction"](protocol/needs.md#call-running-an-instruction)).
  One that differs, or wasn't declared, fails
  the step, showing both; declared calls it never made fail the step when it
  ends.
- **A call is run by wrappa**, held to its own instruction's rules: an `ADD`
  to `ADD`'s, a `RUN` in `RUN`'s sandbox. Its result, or its failure, is
  answered to the handler, which may carry on after a failure or fail
  itself. A call is part of its step, not a step of its own: use an
  instruction statement when it can come before or after the work, and a call
  when the work needs its result to carry on.
- **It triggers the signals it declared as it goes**, at any point, outside
  its calls' order, with data that must match each signal's schema, or the
  step fails. These are progress, not results: a step restored from a layer
  runs nothing, so its triggers aren't replayed
  ([protocol/needs.md § "`trigger`: a code instruction's signal"](protocol/needs.md#trigger-a-code-instructions-signal)).
- **It downloads what it declared when it wants it**, in any order, or not at
  all: a path in any scheme that downloads (`https://…`, `ftp://…`), another
  stage's file, or a file or folder of the Mac's, given as a copy. wrappa
  downloads it as an `ADD` of the path would, into the step's temporary
  folder ([protocol/needs.md § "`download`: getting a file"](protocol/needs.md#download-getting-a-file)).
  An `http` or `https` one may be declared with `headers`, sent to its
  URL's own origin alone, for a server that answers only with one
  ([protocol/needs.md § "A download's headers"](protocol/needs.md#a-downloads-headers)).
  A step that only finds out what it needs as it goes declares
  `unlisted-downloads` instead, and then may ask for any path, each checked
  as it's asked for, and none of them covered by the step's key. A cached
  step isn't run again when what it would download changes, as a `RUN`
  that downloads isn't.
- **An execute step is one step, and one layer is kept after it**, as after
  a `RUN`. Its key covers what it was planned with (its input, needs and
  calls), the tree before it, and its implementation: the hash of its
  executable or bundle, or wrappa's revision of a core module's
  ([building/what-builds-keep.md](../building/what-builds-keep.md#layers)). The same is in the key of
  every step a handler of any kind takes part in: a command runner's,
  editor's, path scheme's or unpacker's implementation changing builds the
  step again.
- **Its statements show in the build's report under its use**, as a
  custom instruction's body does, and its calls are part of its execute
  step, with no runs of their own: what they write is the step's output
  ([formats/events.md § "The builder's events"](../formats/events.md)).
  What it writes to standard output and standard error is its log
  ([protocol/messages.md § "Messages"](protocol/messages.md#messages)).
- **Each step's work depends on its request alone**
  ([protocol/messages.md § "Processes"](protocol/messages.md#processes)).

### When it's linted

`wrappa lint` asks every use of a code instruction whether it's right,
including those in stages it can't plan and `IF` branches a plan wouldn't
take, before planning what it can. A value only a plan knows (an input, a
state) is marked unknown. wrappa checks the use against the instruction's
signature first (each option's name, the number of arguments, each value's
kind), and the instruction checks what else it can. It answers that
it found nothing wrong, an error, warnings, or that it can't check this
use without planning, which `lint` reports without failing
([protocol/actions.md § "The `lint` phase"](protocol/actions.md#the-lint-phase)).

## As a process

A use run as a process is the handler's to run: a code instruction's use
with `--monitor-process`, or a command a runner runs itself in a `START`
or in a `RUN` given a signal that takes its process
([wrapp/processes-and-mounts.md](../wrapp/processes-and-mounts.md)).
Its program [arms](../glossary.md#armed) the signals given it, as
[states-and-signals.md § "Arming a signal"](../wrapp/states-and-signals.md#arming-a-signal)
says.

- **It's told so when it's planned**, with the name a `START` gives it with
  `AS`, if any, and
  answers with one execute step marked as the process. One that answers
  otherwise fails the plan, naming the use, as only one step can be the
  process.
- **Its work says which program it started**, its path and process id, as
  soon as it has, which fills in the process's `path`, `dir` and `name`
  ([wrapp/states-and-signals.md § "Watching a process"](../wrapp/states-and-signals.md#watching-a-process)).
  Work that ends without saying so fails the step.
- **Its standard output and standard error are the process's `stdout` and
  `stderr`**, and so its `output`
  ([protocol/messages.md § "Messages"](protocol/messages.md#messages)).
- **For a `START`, it can say when the process is ready**, used when
  `--ready-when` isn't given: the step declares so, and its work tells wrappa
  once it is (Wine: once the server answers). Otherwise it's ready once
  started.
- **For a `START`, it can say how to stop the process gracefully**: the step
  gives what wrappa sends when it's to be stopped, by a `STOP` or by
  wrappa, and the handler stops it then. wrappa ends what's left only if
  that fails.

## What it may reach

An executable handler can do what wrappa's own instructions do, as long as it
says so when it's planned: what wrappa's `ADD` and `RUN` reach, it can
reach, under the same rules. In a build, its sandbox is made from what it
says, and it has the network only when it declares `network-access`, as a
`RUN` has it only with `--network=default`
([protocol/needs.md § "What it needs"](protocol/needs.md#what-it-needs)):

| It needs | To | Allowed by |
| --- | --- | --- |
| `fs-access` with a `path`: a file or folder of the Mac's | read and run it | The rules for a path outside the app: allowed, inside an input's path, or pinned by a checksum it gives, checked before the step. Its sandbox allows nothing else. |
| `fs-access` with a `program`: a path, or a name on the search path | run it: wrappa finds and allows its interpreter, installation and libraries | Always, as a `RUN`'s `--uses` |
| `network-access`: a URL | request it itself | The rules for a request wrappa makes: allowed, or beneath an input's URL; a checksum on it doesn't allow it, as wrappa never sees what it fetches. Declaring any gives its sandbox the whole network, as its sandbox can't tell one host from another, so a URL it didn't declare isn't stopped; declaring each lets wrappa refuse one this build doesn't allow before anything runs. |
| `downloads`: a path in a scheme that downloads, an `http` or `https` one with `headers` if it needs them | have wrappa download it, on request | As for an `ADD` of the path |
| `unlisted-downloads` | have wrappa download paths it couldn't list when planned, on request, in a build | Each as for an `ADD` of the path, checked when it's asked for |
| `mounts`: a mount | have a store, a file or a download placed in its tree, in a build | As for a `RUN`'s `--mount` |
| `stores`: a store | reach it by its folder, to read it or to write it too | In a build, a cache or session store. In a launch, any store |

So `FOOBAR [--checksum=…] <path>`, an instruction reading a file of the
Mac's, says it needs to read `<path>`, pinned by the checksum it was given;
if the path isn't allowed some other way and has no checksum, the plan
fails, as an `ADD` of it would.

Without saying so, it can always:

- **read and write** its tree and its temporary folder;
- **read** its own implementation and the Mac's system files. Its
  implementation is its file (a bundle, all of it), the libraries it loads, and
  its shebang's interpreter with that interpreter's installation and
  libraries. The folder it's in isn't: a file beside it, even one the build
  may read, is out of its reach unless it says it needs it;
- **start** macOS's own programs, its own interpreter's, and those its
  `fs-access` allows, which run in its sandbox with it. Its `PATH` is a `RUN`'s
  ([isolation.md § "The search path"](../isolation.md#the-search-path)).

In a build, it never writes outside the app, except to the stores it mounts
and those its `stores` need lets it write. A request it makes itself is
cached on the step's key, as a `RUN`'s download is. A download it has wrappa
make is kept in the download cache when it's pinned.

- **Its needs are checked when the build is planned, and again as its step is
  given them.** An unpacker's steps that a `describe` answers as the build
  runs are checked then. `wrappa plan` shows them, so everything a step
  reaches outside the tree is written down before the build runs.
- **A `bind` mount's source is copied into its tree** by wrappa before it
  starts, so it reads the copy. The source itself is out of its reach unless
  it says it needs it too.
- **Each instruction it calls is run by wrappa**, under that instruction's own
  rules, not in its sandbox.
- **While it's linted or planned**, and while it answers whether an archive or
  a path is its own, it's in the planning sandbox, with no network
  ([protocol/needs.md § "The planning sandbox"](protocol/needs.md#the-planning-sandbox)).

**A [command runner](extension-points.md#register-command-runner)'s work** for a
`RUN` or `START` runs in the same sandbox, from its own needs alone. The
`RUN`'s `--uses`, `--network` and `--mount` aren't added to it, though its
mounts are in place while it runs. Whatever it starts is contained as a `RUN`'s
programs are
([wrapp/processes-and-mounts.md § "A `RUN`'s processes"](../wrapp/processes-and-mounts.md#a-runs-processes)),
except programs it hands to a started process (`belongs-to`). A process it
names in `started` or `belongs-to` must be one its own work started
([protocol/needs.md § "`started`: the process's program"](protocol/needs.md#started-the-processs-program)).
Its `stop` runs in the sandbox of the work that started the process
([protocol/actions.md § "Stopping a started process"](protocol/actions.md#stopping-a-started-process)).

**A [core module](../modules/overview.md#core-modules)'s handlers run inside
wrappa**, held by its code to the needs they declare, and in a build the programs they
start run in the step's sandbox, as in a launch they run in none. A few things only a core module may have done outside the
sandbox: attaching and making disk images, and shutting down its own Wine processes.
A third party's handler can't, as no need gives them.

## Where it can be used

A handler decides **where it can be used**: in a build, in a launch, or
both. It's told where a use's statements will run (`used-in`) when it's linted
and planned, and refuses a use it can't do there. A code instruction says
so in its signature too, as `used-in`
([Its signature](#its-signature)), so `lint` checks a use against it
without asking.

- **Build-only** suits one that only makes sense while the app is built:
  one that changes the tree for good, or reads what only the building Mac
  has.
- **Launch-only** suits one that only makes sense when the app is opened:
  one that works on the person's stores, or what the Mac opening the app
  has.
- **Used where it can't be, it fails the lint or the plan**: directly,
  through a custom instruction's block, or by another code instruction's
  statement or call, however deep. The error names the chain that reached it
  (`LAUNCH` › `SETUP` › `ADD`;
  [LAUNCH § "The block form"](../wrapp/instructions/launch.md#the-block-form)).
- **wrappa's own** follow the same rule, and which of them a launch may run
  is listed with the `LAUNCH` block
  ([LAUNCH § "The block form"](../wrapp/instructions/launch.md#the-block-form)).
  None of wrappa's own is launch-only.
- **One that can be used in both may do different things in each**: declare
  other statements or needs at launch (writing to a store's folder, as the app
  can't be written to then), or refuse options it can only do in one.

## What it may call

The same for its statements and its calls:

- **Statements**: any instruction that does work (`ADD`, `RUN`, `EDIT`, `START`,
  `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`, `TRIGGER`, `APP`), as each is a code
  instruction, and custom instructions in its scope, code instructions
  included. So one can start a process or make a mount, and return it. A
  `RUN` it calls may have `--mount`s of its own, as one in the `.wap` file
  may.
- **Not** declarations or blocks (`LAUNCH`, `STORE`, `IF`, a `REGISTER`):
  what they say is settled when the build is planned.
- **Not `SET`**: a code instruction sets states with its plan's answer
  instead.

## In a launch

In a [`LAUNCH` block](../wrapp/instructions/launch.md#the-block-form), a code
instruction's statements run when the app is opened, by the app's launcher.

- **It isn't planned again.** The launcher sends `execute` with what the build
  planned, and fills in the values only the launch knows, which its statements,
  needs and calls can't depend on
  ([protocol/messages.md § "At launch"](protocol/messages.md#at-launch)). It
  runs unsandboxed, as a launch's `RUN` does
  ([isolation.md § "At launch"](../isolation.md#at-launch)).
- **Every statement and call must be usable in a launch**: one to a build-only
  instruction (`ADD`, or a code instruction that says so) fails the plan,
  naming the chain. In a build, likewise, one to a launch-only one fails it.
- **It mounts only what a launch can**: a mount of a module's type
  usable at launch, whose target is outside the app. wrappa's own mounts
  among its needs fail the plan, as they'd change the signed app. It
  reaches a store through the store's folder, given as a value at launch,
  or its `stores` need. As nothing is unpacked at launch (`ADD` is
  build-only, and there's no `fetch` mount), an unpacker is never asked at
  launch.
- **The build puts it in the app**: the one file that runs (an executable,
  the building Mac's variant from an artifact bundle, or a script itself)
  is copied, keeping its name, with mode 755, to
  `Resources/wrappa/handlers/<sha256>/`, `<sha256>` that file's own
  SHA-256, so two uses of it are one copy. A core module's is part of the
  launcher already, and nothing is copied for it. The launch records which:
  a core module's by its module, path and revision
  ([formats/plan.md § "A step's run"](../formats/plan.md#a-steps-run)),
  and a launcher whose revision of it isn't the plan's fails the step that
  would run it (`step-failed`), naming the module, the path and both
  revisions. Nothing beside it is copied:
  a script that reads its sibling files, or a program that loads its own
  libraries from beside it, finds them missing at launch, so a handler
  used in a launch is one self-contained file.
- **Every other handler the launch uses is put in the app the same way**: a
  path scheme's, an editor's, a command runner's, a mount type's and a
  watchable's.
