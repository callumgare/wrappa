# Executable handlers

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
How wrappa talks to it, message by message, is the
[extension protocol](extension-protocol.md).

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
  ([extension-protocol.md § "Requests and responses"](extension-protocol.md#requests-and-responses)).
  The wine module's `./Handlers/` is its tools `audit` and `shadows`,
  its editor and its mount types, among others.
  Registering it for one it doesn't serve fails when it's first asked.

## When it's asked

wrappa asks a handler at four times, the **phases**: when a `.wap` file is
linted, when a build is planned, when it's built, and when the app is
launched. What it's asked depends on its extension point:

| Extension point | `lint` | `plan` | `build` | `launch` |
| --- | --- | --- | --- | --- |
| `INSTRUCTION` | What's your signature (asked once, and cached)? Is this use right? | What are this use's statements? | Do this step's work | Do this step's work |
| `UNPACKER` | | Is this archive yours? What are the statements to unpack it? | The same, for an archive only a build has; do this step's work | |
| `PATH-SCHEME` | Is this path right? | What does this path mean? | Download this path | What does this path mean (one only a launch knows)? Download it |
| `COMMAND-RUNNER` | Is this command yours, and is it right? | Is this command yours? Rewritten how, or with what statements? | Do this step's work | Do this step's work |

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
  ([Its signature](#its-signature)). Everything else is found out by
  asking: a use given a value the instruction refuses, or one it can't do
  where it's used, says so when it's linted or planned.

## Code instructions

```wrapp
REGISTER INSTRUCTION [--checksum=sha256:<hash>] <name> <path>

<NAME> [--<option>=<value>]… [<argument>…]
```

- **`<name>`** follows the rules for any custom instruction's name
  ([wrapp/instructions.md § "REGISTER INSTRUCTION"](../wrapp/instructions/register.md#register-instruction)),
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
  ([wrapp/instructions.md § "RETURN"](../wrapp/instructions/return.md)). Its
  signature gives the handle's kind, so a use is checked without planning
  (a process given to `--monitor-process` is an error), and its plan's
  answer says which of its statements makes it
  ([extension-protocol.md § "The actions"](extension-protocol.md#the-actions)).

### Its signature

A code instruction's signature is asked of its program, the one place it's
written, with the protocol's `signature` action
([extension-protocol.md § "Signatures"](extension-protocol.md#signatures)):

- **It's given only the name it's registered under**, and answers the
  same whatever it's used for: its
  options and arguments in the [schema language](../wrapp/types.md),
  where it may be used, `build` and/or `launch` (`used-in`, as the kit's
  `usableIn` declares it), and the kind of handle it returns, if any.
  wrappa expands `used-in` to the contexts it may be written in: `build` to
  the top level, a stage and a handler, `launch` to a launch.
- **It's asked as `lint` asks**, in the planning sandbox: no network,
  nothing written.
- **Its answer is cached against the implementation's checksum and the
  name**, in memory while wrappa runs, so it's asked again only when the
  program changes.
- **With no answer** (the program is missing, or built for another kind of
  Mac), `fmt` falls back to the file's indentation and says so, and `lint`
  reports the instruction's uses as unchecked rather than wrong.
- **`WrappaExtensionKit` answers it from the instruction's declarations**
  ([WrappaExtensionKit](#wrappaextensionkit)), so it can't drift from what
  the instruction takes.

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
  use's ([building/planning.md § "Statements"](../building/planning.md#statements)).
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
  ([wrapp/instructions.md § "SET"](../wrapp/instructions/set.md)).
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
  ([extension-protocol.md § "`call`: running an instruction"](extension-protocol.md#call-running-an-instruction)).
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
  ([extension-protocol.md § "`trigger`: a code instruction's signal"](extension-protocol.md#trigger-a-code-instructions-signal)).
- **It downloads what it declared when it wants it**, in any order, or not at
  all: a path in any scheme that downloads (`https://…`, `ftp://…`), another
  stage's file, or a file or folder of the Mac's, given as a copy. wrappa
  downloads it as an `ADD` of the path would, into the step's temporary
  folder ([extension-protocol.md § "`download`: getting a file"](extension-protocol.md#download-getting-a-file)).
  An `http` or `https` one may be declared with `headers`, sent to its
  URL's own origin alone, for a server that answers only with one
  ([extension-protocol.md § "A download's headers"](extension-protocol.md#a-downloads-headers)).
  A step that only finds out what it needs as it goes declares
  `unlisted-downloads` instead, and then may ask for any path, each checked
  as it's asked for, and none of them covered by the step's key. A cached
  step isn't run again when what it would download changes, as a `RUN`
  that downloads isn't.
- **An execute step is one step, and one layer is kept after it**, as after
  a `RUN`. Its key covers what it was planned with (its input, needs and
  calls), the tree before it, and its implementation: the hash of its
  executable or bundle, or wrappa's revision of a core module's
  ([building/layers.md](../building/layers.md)). The same is in the key of
  every step a handler of any kind takes part in: a command runner's,
  editor's, path scheme's or unpacker's implementation changing builds the
  step again.
- **Its statements show in the build's report under its use**, as a
  custom instruction's body does, and its calls are part of its execute
  step, with no runs of their own: what they write is the step's output
  ([swift-api.md § "The builder's events"](../swift-api.md#the-builders-events)).
  What it writes to standard error is its log, kept with the
  step's output, and, for a use run as a process, is the process's
  `stderr` and `output`.
- **Each request stands alone.** One process may be sent many requests, or
  each may get a fresh one, as wrappa chooses
  ([extension-protocol.md § "Processes"](extension-protocol.md#processes)).

### When it's linted

`wrappa lint` asks every use of a code instruction whether it's right,
including those in stages it can't plan and `IF` branches a plan wouldn't
take, before planning what it can. A value only a plan knows (an input, a
state) is marked unknown. wrappa checks the use against the instruction's
signature first (each option's name, the number of arguments, each value's
kind), and the instruction checks what else it can. It answers that
it found nothing wrong, an error, warnings, or that it can't check this
use without planning, which `lint` reports without failing
([extension-protocol.md § "The `lint` phase"](extension-protocol.md#the-lint-phase)).

## Unpackers

```wrapp
REGISTER UNPACKER [--extension=<suffix>]… [--magic=<hex>]… [--checksum=sha256:<hash>] <path>
```

- **Matching**: with `--extension` or `--magic`, it's matched as a block
  handler is ([extension-points.md § "REGISTER UNPACKER"](extension-points.md#register-unpacker)).
  Without either, it's asked whether each archive is its own, given the file,
  when the archive can be read: while planning, or while building for a
  download not yet in the cache.
- **Once chosen, it's asked for the statements** to unpack the archive into
  the destination, as a code instruction is for its use's, and its execute
  steps run as a code instruction's do. Its statements are part of the step that
  unpacks (an `ADD --unpack`, a `RUN`'s `fetch` mount).
- **One chosen while building** is shown in the plan as decided when built,
  with the unpackers that could match, newest first
  ([extension-points.md § "Which one is used"](extension-points.md#which-one-is-used)).

## Path schemes

```wrapp
REGISTER PATH-SCHEME <name> [--short=<pattern>] [--checksum=sha256:<hash>] <path>
```

An executable handler can do two things for a path scheme
([extension-points.md § "REGISTER PATH-SCHEME"](extension-points.md#register-path-scheme)):

- **Resolve** a path, when the scheme has no `--match` and `--to`. It's
  given a path in its full form and how it's used. It answers with a path
  as if written in its place (a path in the app, a file of the Mac's, another
  scheme's path, or its own to download), or that the path isn't its own,
  or an error. It's asked while planning, while linting for a path that's
  written out, and while launching for a path only a launch knows.
- **Download** a path it resolved to its own scheme, when a build or launch
  reads it: it writes the file or folder into its temporary folder, and
  wrappa takes it from there, as for an `https://` URL. What it will reach
  and call is said when it resolves the path, so `lint` and the plan see
  it.

## Editors

```wrapp
REGISTER EDITOR --option=<name>… [--default-target=<path>] [--checksum=sha256:<hash>] <path>
```

- **It's chosen by its options**, as written on the `REGISTER`
  ([extension-points.md § "REGISTER EDITOR"](extension-points.md#register-editor)),
  never asked whether an `EDIT` is its own.
- **Once chosen, it's asked for the statements** that make the change, given the
  target (the `EDIT`'s, or its default), its options in the order written,
  whether `--create` was given, and what's alive. It checks what follows
  each option's `=`, as a code instruction checks its options, and refuses
  what it can't read, in `lint` as in `plan`.
- **What `describe` is sent**: `target`, `options`, `create` and
  `context`. `target` is the path in the app as a plan writes one, from
  `Contents/` (a glob as written), once any path scheme has resolved it. In
  a launch, a target known only when reached is
  `{ "unknown": "<its source text>" }`, which its execute steps' input may
  carry for the launcher to fill in
  ([extension-protocol.md § "At launch"](extension-protocol.md#at-launch)).
  `options` holds each option as `{ "name", "value" }` (no `value` for one
  given bare), in the order written, a repeat a separate entry. `create` is
  `true` or `false`. An editor is registered under no name, so its
  requests carry no `name`.
- **It can make the change through a process that's alive**, rather than in
  the file, when one holds what the target holds, by calling an
  instruction ([What it may call](#what-it-may-call)). The wine module's
  editor writes `user.reg` and `system.reg` itself when nothing of Wine's
  is alive, and otherwise calls `RUN wine regedit /S` with a `.reg` file of
  the change, so the running server takes it. The plan shows which it
  chose.
- **It's told where the `EDIT` is used**, `build` or `launch`, and may
  refuse one it can't do there
  ([Where it can be used](#where-it-can-be-used)): a launch may `EDIT` a
  file in a store's folder, and an editor that can is sent its work at
  launch as a code instruction is.
- **Its statements are part of the `EDIT`'s step**, as an unpacker's are, and its
  execute steps run as a code instruction's do.

## Command runners

```wrapp
REGISTER COMMAND-RUNNER [--match=<pattern>] [--checksum=sha256:<hash>] <path>
```

An executable handler is asked about each `RUN`'s command, the whole of it
([extension-points.md § "REGISTER COMMAND-RUNNER"](extension-points.md#register-command-runner)):
with `--match`, only those it matches, and without, every one. It answers
in one of three ways:

- **Not its own**, and the next runner is asked.
- **A rewritten command**, which the same `RUN` runs instead, with the same
  options. It may read the command its own way, as a shell can't: Windows'
  `\`, or a program's own syntax.
- **Its own**: it's then asked for the command's statements, given the `RUN`'s
  options, as a code instruction is for a use, and its execute steps' work
  is done as a code instruction's is. Options `RUN` doesn't have are its
  own, which it checks as a code instruction does, refusing one it doesn't
  take ([extension-points.md § "Its options"](extension-points.md#its-options)). A command that runs in a `LAUNCH`
  block runs as any launch step does ([In a launch](#in-a-launch)).

A program its command starts that serves a started process rather than
the step (Wine's own services, serving the server) is handed to that
process, by its work's
[`belongs-to`](extension-protocol.md#belongs-to-a-started-processs-programs),
so the `RUN`'s clean-up leaves it
([wrapp/processes-and-mounts.md § "A `RUN`'s processes"](../wrapp/processes-and-mounts.md#a-runs-processes)).

Its answers are planned, as all its asking is, so the plan shows what runs.
A `START`'s command, or that of a `RUN` given a signal that takes its
process (`--monitor-process`, `--fail-when`, `--done-when`), that it runs
itself is a process as a code instruction's use is
([As a process](#as-a-process)).
It's told which processes are alive when it's asked about a command, so it
can allow what a step needs to reach one (Wine's server socket).

## Mount types

```wrapp
REGISTER MOUNT-TYPE <name> [--checksum=sha256:<hash>] <path>
```

- **It's asked for its signature once**: its settings, each a schema,
  which `lint` checks every mount of it against; where it can be used; and
  whether it replaces its target
  ([extension-points.md § "REGISTER MOUNT-TYPE"](extension-points.md#register-mount-type)).
- **Then, for each mount of it, for two lists of statements**: those that place
  it, before its step or at its `MOUNT`, and those that remove it, after
  its step, at its `UNMOUNT`, or wherever wrappa removes what's in place
  ([wrapp/processes-and-mounts.md § "What ends them"](../wrapp/processes-and-mounts.md#what-ends-them)).
  It's given the mount's settings, resolved, and what's alive, and answers
  with what its statements need (the folders they read, through wrappa's own
  mounts, and the stores they reach) and the paths in the tree they write.
  A `MOUNT`'s removal is asked about again where it's removed, with what's
  alive there, so a type can refuse to be removed beside a process started
  after it ([extension-protocol.md § "Mount types"](extension-protocol.md#mount-types)).
- **Its execute steps' work is done as a code instruction's is**, in the sandbox
  its needs make at build, unsandboxed at launch.
- **One that replaces its target** asks wrappa, as it's placed, to set
  the path its target resolved to aside
  ([extension-protocol.md § "`set-aside`"](extension-protocol.md#set-aside-moving-a-targets-contents-aside)),
  and wrappa puts it back after its remove statements, whatever happened.
- **The plan shows each mount's statements** under the step or `MOUNT` that
  places it, as an editor's are under its `EDIT`: a `MOUNT`'s remove statements
  too, which run at its `UNMOUNT` or wherever wrappa removes it, and
  nothing under the `UNMOUNT`.

## Tools

```wrapp
REGISTER TOOL <name> [--checksum=sha256:<hash>] <path>
```

- **It's asked for its signature**, its arguments, options and the value
  it returns, so `wrappa module <module> <name>` parses its command line
  and prints its value with nothing written for it
  ([extension-points.md § "REGISTER TOOL"](extension-points.md#register-tool)).
- **Then it's run**, outside any build, unsandboxed, given what the person
  or caller gave it, and answers with its value
  ([extension-protocol.md § "Tools"](extension-protocol.md#tools)). It does
  its own work, with no statements to plan, and takes the locks of the stores
  it changes itself.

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
  `stderr`**, and so its `output`, as above: the protocol has a descriptor
  of its own ([extension-protocol.md § "Messages"](extension-protocol.md#messages)).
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
reach, under the same rules. Its sandbox is built from what it says, and
it has the network only when it declares `network-access`, as a `RUN` has
it only with `--network=default`
([extension-protocol.md § "What it needs"](extension-protocol.md#what-it-needs)):

| It needs | To | Allowed by |
| --- | --- | --- |
| `fs-access` with a `path`: a file or folder of the Mac's | read and run it | The rules for a path outside the app: allowed, inside an input's path, or pinned by a checksum it gives, checked before the step. Its sandbox allows nothing else. |
| `fs-access` with a `program`: a path, or a name on the search path | run it: wrappa finds and allows its interpreter, installation and libraries | Always, as a `RUN`'s `--uses` |
| `network-access`: a URL | request it itself | The rules for a request wrappa makes: allowed, or beneath an input's URL; a checksum on it doesn't allow it, as wrappa never sees what it fetches. Declaring any gives its sandbox the whole network, as its sandbox can't tell one host from another, so a URL it didn't declare isn't stopped; declaring each lets wrappa refuse one this build doesn't allow before anything runs. |
| `downloads`: a path in a scheme that downloads, an `http` or `https` one with `headers` if it needs them | have wrappa download it, on request | As for an `ADD` of the path |
| `unlisted-downloads` | have wrappa download paths it couldn't list when planned, on request, in a build | Each as for an `ADD` of the path, checked when it's asked for |
| A mount | have a store, a file or a download placed in its tree, in a build | As for a `RUN`'s `--mount` |

So `FOOBAR [--checksum=…] <path>`, an instruction reading a file of the
Mac's, says it needs to read `<path>`, pinned by the checksum it was given;
if the path isn't allowed some other way and has no checksum, the plan
fails, as an `ADD` of it would.

Without saying so, it can always read and write its tree and temporary
folder, and start macOS's own programs, its own interpreter's, and those its
`fs-access` allows. In a build, it never writes outside the app but to its
mounted stores.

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
  [wrapp/instructions.md § "The block form"](../wrapp/instructions/launch.md#the-block-form)).
- **wrappa's own** follow the same rule, and which of them a launch may run
  is listed with the `LAUNCH` block
  ([wrapp/instructions.md § "The block form"](../wrapp/instructions/launch.md#the-block-form)).
  None of wrappa's own is launch-only.
- **One that can be used in both may do different things in each**: declare
  other statements or needs at launch (writing to a store's folder, as the app
  can't be written to then), or refuse options it can only do in one.

## What it may call

The same for its statements and its calls:

- **Statements**: any instruction that does work (`ADD`, `RUN`, `EDIT`, `START`,
  `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`, `TRIGGER`, `APP`), as each is a code
  instruction, and custom instructions in its scope, code instructions
  included. So one can start a process or make a mount, and return it.
- **Not** declarations or blocks (`LAUNCH`, `STORE`, `IF`, a `REGISTER`):
  what they say is settled when the build is planned.
- **Not `SET`**: a code instruction sets states with its plan's answer
  instead.
- Not decided yet: whether a call may give `RUN` mounts of its own, or only
  use what its step was given.

## In a launch

In a [`LAUNCH` block](../wrapp/instructions/launch.md#the-block-form), a code
instruction's statements run when the app is opened, by the app's launcher.

- **It isn't planned again.** Its use was planned when the app was built,
  told it was for a launch, and the app records its statements, needs and calls.
  The launcher asks it only to do its execute steps' work, and answers only
  the calls and downloads it declared, and triggers of the signals it
  declared.
- **A value only the launch knows reaches its work, not its plan.** An
  option or argument that reads a state, a trigger's data or a process is
  marked unknown when its use is planned, as when it's linted, and its
  statements, needs and calls can't depend on it. An execute step may carry the
  marked value in its input, and the launcher fills it in, read as the app
  reaches the step, before it asks for the work
  ([extension-protocol.md § "At launch"](extension-protocol.md#at-launch)).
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
  ([building/planning.md § "Its schema"](../building/planning.md#its-schema)),
  and a launcher whose revision of it isn't the plan's fails the step that
  would run it (`step-failed`), naming the module, the path and both
  revisions. Nothing beside it is copied:
  a script that reads its sibling files, or a program that loads its own
  libraries from beside it, finds them missing at launch, so a handler
  used in a launch is one self-contained file.
- **A download it declared is fetched at launch** as the build allowed it
  when the use was planned, not checked against the build's rules again. A
  pinned one is checked against its checksum and kept in the Mac's
  download cache, and one that isn't is fetched each time it's asked for
  ([extension-protocol.md § "At launch"](extension-protocol.md#at-launch)).
- **It runs as a launch's `RUN` does**
  ([isolation.md § "At launch"](../isolation.md#at-launch)).
- **A path scheme's** handler may be asked to resolve a path only a launch
  knows, and to download what a launch's work declared in its scheme; the
  app holds its program for either. A path only a launch knows is one read
  from a state an `ON` sets, which only a launch's `ON` can: in a build,
  every state is known when planned.
- **A command runner's** answer for a `RUN` in a `LAUNCH` block was planned
  when the app was built; a value only the launch knows is marked unknown
  in the command, and filled in when the app reaches the step. A command
  it runs itself is run by the app's copy of its program, sent `execute`
  in the `launch` phase. A `START`'s is started, ready and stopped as at
  build, its `stop` sent in the `launch` phase too, and what a `RUN`'s work
  hands a started process with `belongs-to` is left to that process, which
  the `RUN` doesn't wait for.

## WrappaExtensionKit

`WrappaExtensionKit` is a library for writing an executable handler in
Swift, a product of wrappa's own package: a handler's package depends on
wrappa's by URL and links only it
([swift-api.md § "Where it lives"](../swift-api.md#where-it-lives)). Any
language can implement the [protocol](extension-protocol.md); the kit is
a convenience. A code instruction is written as **one function, which runs
when it's planned and when it's built**, so what's declared and what's done
can't drift apart:

```swift
import WrappaExtensionKit

@main struct InstallFonts: WrappaInstruction {
  static let keyword = "INSTALL-FONTS"
  @Option(name: "fonts") var fonts: [String]

  func body(_ step: any StepContext) async throws {
    for font in fonts {
      let (url, hash) = try Catalogue.lookup(font)
      try await step.add(url, to: "SharedSupport/fonts/", checksum: hash, unpack: true)
    }
    let table = try await step.fsAccess("/Library/Fonts/fonts.table", checksum: tableHash)
    try await step.work("rewrite font table") { try rewriteFontTable(in: step.tree(), from: table) }
    try await step.run("fc-cache -f SharedSupport/fonts")
  }
}
```

- **When it's planned**, each instruction (`step.add`, `step.run`,
  `step.edit(_:ini:)` and `step.edit(_:plist:)`, or
  `step.call(_:options:arguments:)` for any instruction) and each need
  (`step.fsAccess(path, checksum:)`, `step.fsAccess(program:)`,
  `step.networkAccess(url, checksum:)`, `step.download(path, checksum:)`
  and `step.download(path, checksum:, headers:)`,
  `step.unlistedDownloads()`, `step.mount(…)`,
  `step.store(_:write:rebuildOnContentsChange:)`) is recorded, not made,
  and `step.work { … }` is skipped. What a need gives the work (the file
  `step.download` fetched, a store's folder) is a URL it reads when built. The instructions before the first
  `step.work` become instruction statements; from it on, everything is one
  execute step, and its instructions are its calls. One with no `step.work`
  is expanded.
- **When it's built**, it's run from the first `step.work`: the work is
  done, and the calls and downloads are made, in order.
- **States** are read with `step.states`, the states as they stand at the
  use (`context.states`, by the names its handler gives them), and set with
  `step.set(_:to:)`, answered as `sets`
  ([When the build is planned](#when-the-build-is-planned)). Both are the
  plan's: `step.states` is empty when it's linted or built. A set is
  ignored when it's linted, so a body shares its plan's code with its
  check, and refused when it's built or launched, before its work or in
  it, so a body that sets a state does so only when `step.phase` is
  `.plan`.
- **Its signals** are declared with `step.signal(_:fields:)`, recorded when
  it's planned, and triggered from its work with `trigger(_:)` on what that
  returns, at any point.
- **When it's linted**, its options are parsed with unknown values marked.
  Reading one that's unknown ends the check, answering that the use can't be
  checked without planning, so a body that's right when planned needs
  nothing more to be linted.
- **It's what wrappa's own instructions that do work are written with**:
  `ADD`, `RUN`, `EDIT`, `START`, `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`,
  `TRIGGER` and `APP` use the same `StepContext`
  ([internals/handlers.md § "Two transports, one protocol"](../internals/handlers.md#two-transports-one-protocol)),
  and a third party's statements and calls may include any of them
  ([What it may call](#what-it-may-call)).
- **Work that changes which calls are made** (a call whose arguments came
  from the tree) makes the two phases differ, and the build's check fails
  the step, naming the call.
- **Options and arguments are declared as properties** (`@Option`,
  `@Argument`), each given its name as the `.wap` file writes it, and
  checked when it's linted and planned. Its keyword is `static let
  keyword`, upper case. A property's
  Swift type gives its kind: `String` is `text`, `Int` is `integer`,
  `Double` is `number`, `Bool` is `bool`, an array is a `list` of its
  element's kind. With
  `usableIn`, below, and `returns`, they're its signature, which the kit
  answers `signature` with, without running `body`
  ([Its signature](#its-signature)).
- **The kind of handle it returns** is `static var returns: Schema?`,
  `nil` (none) unless it says otherwise, answered as the signature's
  `returns`.
- **The kit answers each request with a fresh value**, so its properties
  never carry one request's state into the next. Shared state is only
  what's kept outside it, which must only save time.
- **Where it can be used** is `static let usableIn: Set<Use>`, `[.build,
  .launch]` unless it says otherwise, answered as the signature's `used-in`
  (`["build", "launch"]`), and `step.usedIn` (`.build` or `.launch`) tells
  one where it's used. The kit refuses a use anywhere else by itself,
  before `body` runs (`INSTALL-FONTS can only be used in a build`).
- **Unpackers, path schemes and command runners** conform to
  `WrappaUnpacker`, `WrappaPathScheme` and `WrappaCommandRunner`:
  `matches(_:)`; `resolve(_:)` and `download(_:)`; and `resolve(_:)`,
  answering `.notMine`, `.rewrite(_:)` or `.handle`; besides a `body` for
  their statements. **Editors** conform to `WrappaEditor`, with a `body`.
  **Mount types** conform to `WrappaMountType`: its settings, and the
  statements that place and remove a mount. **Tools** conform to
  `WrappaTool`: its options, arguments and `returns`, and the work it does
  when run. **Watchables** conform to `WrappaWatchable`: its arguments and fields, and
  `watch(_:)`, calling `trigger(_:)` for each thing it finds until it's
  cancelled ([extension-protocol.md § "Watching"](extension-protocol.md#watching)).
- **One program can be several of them**: `@main` on one type serves that
  type alone, under whatever name it's registered with, as a program of one
  type needs none to tell it apart. On a `WrappaHandlerProgram`, listing
  several, it serves each. It answers a request with the type of its
  provider and name (an instruction's or watchable's keyword, a path
  scheme's, mount type's or tool's name), and with an `error` for one it
  doesn't list
  ([Registering one](#registering-one)).
- **Its revision** is `static var revision: String?`, sent in `hello`'s
  reply ([extension-protocol.md § "The handshake"](extension-protocol.md#the-handshake)).
  A type is used in-process only when its revision is the program's, so
  one with none (`nil`, unless it says otherwise) never is
  ([swift-api.md § "In-process handlers"](../swift-api.md#in-process-handlers)).

`InstallFonts` above adds files to the app for good, so it's build-only:

```swift
@main struct InstallFonts: WrappaInstruction {
  static let usableIn: Set<Use> = [.build]   // in a LAUNCH block: "INSTALL-FONTS can only be used in a build"
  …
}
```

`SetResolution` sets the game's resolution in its settings file. Used while
the app is built, it sets the default in the app; used in a launch, it
changes the person's own copy, in a store's folder, as the app can't be
written to then:

```swift
@main struct SetResolution: WrappaInstruction {
  @Option var width: Int
  @Option var height: Int
  @Option var file = "Resources/game/scummvm.ini"   // --file: the settings file
  @Option var asDefault = false                     // --as-default

  func body(_ step: StepContext) async throws {
    let values = ["Video.Width": "\(width)", "Video.Height": "\(height)"]
    switch step.usedIn {
    case .build:
      try await step.edit(file, ini: values)
    case .launch:
      if asDefault {
        throw step.refuse("--as-default sets what's built into the app, so it can't be used at launch")
      }
      // --file names a store's folder, known only when the app is opened,
      // so it's read in the work alone
      try await step.work("set resolution") { try Ini.set(values, in: file) }
    }
  }
}
```

```wrapp
STORE settings
REGISTER INSTRUCTION set-resolution tools/set-resolution

SET-RESOLUTION --width=640 --height=480 --as-default   # built in: Resources/game/scummvm.ini

LAUNCH
  SET-RESOLUTION --width=1280 --height=960 --file="${store.settings}/scummvm.ini"   # each launch: the person's copy
  RUN Resources/game/scummvm --config="${store.settings}/scummvm.ini"
END
```

When the app is built, the first is planned for a build and answers with one
`EDIT` of the app's file, which, with no `step.work`, is expanded: wrappa
makes the `EDIT` itself, as a step of the build. The second is planned for a
launch with `--file` unknown, and answers with one execute step, which the
app records for its launch; each time the app is opened, the launcher fills
in the store's folder and asks for the work
([extension-protocol.md § "At launch"](extension-protocol.md#at-launch)).
