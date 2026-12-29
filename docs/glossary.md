# Glossary

Every term the spec gives a meaning of its own. Most are Docker's, and mean
what they do in a Dockerfile. A doc links a term here where it first uses it.
Each has one meaning, in the spec, the CLI and the Swift API alike. An entry
defines its term and links to the page that states its rules.

## The Wrapp language

### Any path

Text naming a path wherever it is: a relative one in the app, an absolute
one the [host](#host)'s, or a scheme's (`stage://…`, `wine://…`), never a
URL. `--kind=any-path` is its [kind](#kind)
([wrapp/types.md § "Text with a meaning"](wrapp/types.md#text-with-a-meaning)).

### App-relative path

A path in the app being built, relative to its `Contents/`, such as `ADD`'s
destination. `--kind=app-relative-path` is its [kind](#kind)
([wrapp/types.md § "Text with a meaning"](wrapp/types.md#text-with-a-meaning)).
See [Host-relative path](#host-relative-path).

### Argument

A [word](#word) given in a [statement](#statement) that isn't an [option](#option):
what it works on, such as `ADD`'s source and destination. A custom
instruction's arguments are its [parameters](#parameter) without
`--option`, given by position.

### Armed

Of a [signal](#signal), or an `ON` with a watcher of its own: watching, so able
to be [triggered](#trigger). A declared signal is armed from its declaration to
the end of its scope, and an `ON` in a [`WITH`](#with) while its statement's
[process](#process) is alive. After that it's **disarmed**
([wrapp/variables-and-signals.md § "When a signal listens"](wrapp/variables-and-signals.md#when-a-signal-listens)).

### Block

A [statement](#statement) with a [body](#body), up to its `END`. A **scope
block** (`STAGE`, `REGISTER`, `SIGNAL`) has a scope of its own. A **plain
block** (`IF`, `ON`, `TRY`, the loops and others) only groups statements
([wrapp/blocks-and-scope.md](wrapp/blocks-and-scope.md)).

### Body

The [statements](#statement) inside a statement that opens one, up to its
closing word: `END`, or another its [signature](#signature) names (`ELSE`,
`ELSE IF`, `UNTIL`). Which instructions a body may hold is its
[body context](#body-context)'s to say
([wrapp/syntax.md](wrapp/syntax.md#lines)).

### Body context

A kind of [body](#body). It says which [instructions](#instruction) may be
used in it, and when its values must be known: a stage's body takes a
build's instructions, and a `REGISTER KIND`'s body takes `FIELD`
([wrapp/blocks-and-scope.md § "Body contexts"](wrapp/blocks-and-scope.md#body-contexts)).
What a handler is told about where it's used is another thing, the
[extension request context](#extension-request-context).

### Build end

Where [`ON BUILD END`](wrapp/instructions/on.md#on-build-end)'s steps
run: after the [target](#target)'s last [step](#step), on the finished
[tree](#tree), before the app is signed.

### Custom instruction

An instruction a `.wap` file or module defines, used by its name: a block of
statements (`REGISTER INSTRUCTION <name>` … `END`) expanded while planning,
or a program, a [code instruction](#code-instruction)
([wrapp/instructions/register.md § "REGISTER INSTRUCTION"](wrapp/instructions/register.md#register-instruction)).

### Expression

What works a [value](#value) out: names, JSON values, lists and objects, and
operators (`==`, `+`, `AND`). It makes values, never instructions or blocks
([wrapp/value-expressions.md](wrapp/value-expressions.md)).

### Field

One named part of an object's [kind](#kind), declared with
`FIELD <name> --kind=…`: in a `REGISTER KIND`, a field of the kind it
declares; in a `SIGNAL` block, a field of its [triggers](#trigger)' data.
`FIELD` belongs to those [body contexts](#body-context) only
([wrapp/instructions/register.md § "REGISTER KIND"](wrapp/instructions/register.md#register-kind)).

### Handle

A declared thing, written by its **name**: a variable, signal, process, store,
lock, stage or mount (`SET mode`, `STOP wineserver`). A handle isn't a
[value](#value), though its fields are read as values
(`${process.wineserver.output}`)
([wrapp/syntax.md § "Handles and values"](wrapp/syntax.md#handles-and-values)).

### Host-relative path

Text naming somewhere to read from, outside the app: a path of the
[host](#host), relative to the `.wap` file's folder, a scheme's
(`stage://…`, `store://…`), or a URL. `ADD`'s source is one.
`--kind=host-relative-path` is its [kind](#kind)
([wrapp/types.md § "Text with a meaning"](wrapp/types.md#text-with-a-meaning)).
See [App-relative path](#app-relative-path).

### Inherited scope

The [scope](#scope) almost every declaration has, as a Dockerfile's `ENV`
does: usable from where it's reached in its stage, and passed on to every
stage built `FROM` that stage
([wrapp/blocks-and-scope.md § "Inherited scope"](wrapp/blocks-and-scope.md#inherited-scope)).

### Input

A [value](#value) the build is given from outside (`INPUT`, `--input`), as
Docker's build arguments are: text, a number, a bool, a list, an object, a
host-relative path such as a disc, or a URL
([wrapp/instructions/input.md](wrapp/instructions/input.md)).

### Instruction

What a [statement](#statement) does, named by its [keyword](#keyword):
`ADD`, `RUN`, `STAGE`, `IF`, or a [custom instruction](#custom-instruction).
An instruction is the kind; each use of it is a statement. Docker's
"instruction" names both; wrappa keeps the word for the kind. An instruction
belongs to the [body contexts](#body-context) that take it
([wrapp/instructions.md](wrapp/instructions.md)).

### Keyword

The word a [statement](#statement) starts with, naming its
[instruction](#instruction): `ADD` in
`ADD assets/a.icns Resources/`. Keywords are case-insensitive, upper case by
convention ([wrapp/syntax.md](wrapp/syntax.md#case)).

### Kind

What a slot takes, written `--kind=<kind>` with its options (`--of=`,
`--default=`): a JSON value's, text with a meaning's, a [handle](#handle)'s,
or one a module declares
([wrapp/types.md § "Kinds"](wrapp/types.md#kinds)).

### Known when planned

Of a [value](#value): worked out once, while planning, so it's the same in
every build of the plan. A build's steps take only values known when planned
([execution-model.md § "When a value is known"](execution-model.md#when-a-value-is-known)).

### Known when reached

Of a [value](#value): worked out once, when the line reading it is reached,
during a build (in an `ON`'s body) or a launch: a trigger's data, a started
process's fields, a store's folder at launch, a variable or `${platform.…}` at launch
([execution-model.md](execution-model.md#when-a-value-is-known)).

### Lexical scope

The [scope](#scope) a [parameter](#parameter), a handler's
`${handler.…}`, a `FOR`'s name, a returned handle's name in the body
returning it, and a failure's `${error.…}` have, as in most programming languages: it belongs to the
block it's written in, and ends at that block's `END`
([wrapp/blocks-and-scope.md § "Lexical scope"](wrapp/blocks-and-scope.md#lexical-scope)).

### Lock

What makes a [store](#store) one user at a time, across builds and running
apps (`LOCK`, `--exclusive=`). It's named by a [store key](#store-key), so
stores locked with the same key, shared the same way, share one lock: within
one app by default, or across apps with `--shared-by=key` ([wrapp/instructions/lock.md](wrapp/instructions/lock.md)).

### Mount

Something placed in the [tree](#tree) for a while, a link to a store's
folder or a file of the Mac's: for one step (a `MOUNT` in a `RUN`'s
[`WITH`](#with)), or until its `UNMOUNT`. Its type is wrappa's or a module's
[mount type](#mount-type)
([wrapp/processes-and-mounts.md](wrapp/processes-and-mounts.md)).

### Option

A `--name` or `--name=<value>` [word](#word) given in a statement, as a
Dockerfile's flags are (`ADD --checksum=…`)
([wrapp/syntax.md § "Options"](wrapp/syntax.md#options)).

### Parameter

A slot of a [signature](#signature), declared with `PARAM` first in a
`REGISTER INSTRUCTION`, `REGISTER COMMAND-RUNNER` or `SIGNAL` block, or at a
module's top level, and read there as `${param.<name>}`. It has
[lexical scope](#lexical-scope)
([wrapp/instructions/param.md](wrapp/instructions/param.md)).

### Place

Where something is in a `.wap` file: its line and its column, both from 1.
A column counts Unicode scalar values (code points), so it means the same
thing whichever version of Unicode a reader has
([wrapp/syntax.md § "Places in a file"](wrapp/syntax.md#places-in-a-file)).

### Process

A program a `RUN` or `START` runs. A `RUN`'s lives only for its step; a
`START`ed one runs beside the statements after it until it's stopped or its
stage ends
([wrapp/processes-and-mounts.md](wrapp/processes-and-mounts.md)).

### Record

An instruction whose statements record something into the app rather than
build it: `APP` (the app's settings) and `LAUNCH`. It isn't a step, and
changes no layer's key ([wrapp/instructions/app.md](wrapp/instructions/app.md),
[wrapp/instructions/launch.md](wrapp/instructions/launch.md)).

### Schema language

The one way [kinds](#kind) are written, for an `INPUT`, a `PARAM`, a `FIELD`
and the rest: `--kind=` and its options in a `.wap` file, and elsewhere
JSON, a strict subset of JSON Schema 2020-12
([wrapp/types.md § "The JSON form"](wrapp/types.md#the-json-form)).

### Scope

Where something declared can be used. Most declarations have
[inherited scope](#inherited-scope); a [parameter](#parameter) and a few
other names have [lexical scope](#lexical-scope). Which apps share a store
is its [key](#store-key)'s to say, not its scope's
([wrapp/blocks-and-scope.md § "Scope"](wrapp/blocks-and-scope.md#scope)).

### Signal

Something happening, that an `ON` hears: a [watcher](#watcher), named
(`SIGNAL <name>`) or written in place after an `ON`. Each time it happens is
a [trigger](#trigger)
([wrapp/variables-and-signals.md § "Signals"](wrapp/variables-and-signals.md#signals)).

### Signature

What a [keyword](#keyword)'s statement takes: its arguments and options with
their [kinds](#kind), the words between them, and whether it opens a body.
Every instruction has one; a custom instruction's comes from its `PARAM`s
([wrapp/syntax.md § "What a signature tells the parser"](wrapp/syntax.md#what-a-signature-tells-the-parser)).

### Source

Docker's meaning only: what `ADD` reads from, and a mount's `--source`. Its
[kind](#kind) is a [host-relative path](#host-relative-path).

### Stage

A named [tree](#tree) a `.wap` file can build, as in a multi-stage Dockerfile:
a `STAGE <name> [FROM <stage or path>]` block. A stage can be built on
(`FROM <stage>`), added from (`ADD stage://<stage>/<path>`), or built as the
[target](#target) ([wrapp/instructions/stage.md](wrapp/instructions/stage.md)).

### Statement

One use of an [instruction](#instruction), in any [body context](#body-context): its
[keyword](#keyword), then its options and arguments, and the [body](#body)
it opens, up to its closing words (`END`, `ELSE`, `UNTIL`), which belong to
it. A `.wap` file is made up of statements; some are [steps](#step)
([wrapp/syntax.md](wrapp/syntax.md)).

### Step

A [statement](#statement) that changes the [tree](#tree) when the build
runs it (an `ADD`, `RUN` or `EDIT`), as a Dockerfile instruction that makes
a layer does ([building/what-builds-keep.md](building/what-builds-keep.md#layers)).

### Store

A named folder kept outside every app, for a game's saves, a cache or a
shared sign-in. Like a Docker named volume, it's kept apart from what it's
mounted into and outlives it; unlike one, it's declared with a retention and
who shares it ([wrapp/instructions/store.md](wrapp/instructions/store.md),
[wrapp/stores.md](wrapp/stores.md)).

### Store key

What names a [store](#store) or [lock](#lock) on disk (`--key=`), its name by
default. Not to be confused with a step's key in the [layer](#layer) cache
([wrapp/instructions/store.md](wrapp/instructions/store.md)).

### Top level

Everything outside every `STAGE` and `REGISTER` block. Without a target,
it's the [default build](#default-build)
([execution-model.md § "The top level and the tree"](execution-model.md#the-top-level-and-the-tree)).

### Trigger

Each time a [signal](#signal) happens: an armed signal's watcher finds
something, an `ON`'s own watcher does, or `TRIGGER` names it. It carries
data, read in an `ON` as `${event.<field>}`. The verb is *trigger* too
([wrapp/variables-and-signals.md § "A trigger's data"](wrapp/variables-and-signals.md#a-triggers-data)).

### Value

What a `${…}` reads and an [expression](#expression) works out. A value is
JSON: text, a number, `true` or `false`, `null`, a list or an object. A
[handle](#handle) isn't a value, though its fields are
([wrapp/types.md § "Values"](wrapp/types.md#values)).

### Variable

A value that can change, declared with `VAR` and changed with `SET`: one
[handle](#handle), with one value along the [run order](#run-order), as a
shell script's variable has
([wrapp/variables-and-signals.md § "Variables"](wrapp/variables-and-signals.md#variables)).

### `.wap` file

A text file of [statements](#statement), written in [Wrapp](#wrapp), saying
how to build an app, as a Dockerfile says how to build an image
([wrapp/overview.md](wrapp/overview.md)).

### Watcher

A [watchable](#watchable) written with its arguments
(`LOG setup.log MATCHES "…"`, `PROCESS server --end`),
after an `ON` or a `SIGNAL`'s `ON`. Every [signal](#signal) has one, written
the same way after either `ON`
([wrapp/variables-and-signals.md](wrapp/variables-and-signals.md)).

### `WITH`

What follows a [statement](#statement)'s command to attach things to it: the
`ON`s that hear what its [process](#process) does, and the
[mounts](#mount) it needs, for as long as it runs
([wrapp/syntax.md § "`WITH`: what's attached to a statement"](wrapp/syntax.md#with-whats-attached-to-a-statement)).

### Word

One item of a line, split on spaces: bare text, quoted text and `${…}`
values, touching
([wrapp/syntax.md § "Words and quoting"](wrapp/syntax.md#words-and-quoting)).

### Wrapp

The language a [`.wap` file](#wap-file) is written in: [statements](#statement),
one to a line, in the shape `keyword item* [= expression] [AS name] [body]`
([wrapp/overview.md](wrapp/overview.md)). wrappa is the tool and library
that reads it; Wrapp is what it reads.

## Building

### App

What a build makes: a macOS `.app` bundle, holding the target's
[tree](#tree), the [launch](#launch), and the [launcher](#launcher) that
carries it out
([app-runtime.md](app-runtime.md)).

### Caller

Whoever runs a build: the person running `wrappa build`, or a program using
the Swift API. A caller follows a build through its [events](#event) and
its signals' [triggers](#trigger), never its variables
([wrapp/variables-and-signals.md § "Following a build"](wrapp/variables-and-signals.md#following-a-build)).

### Default build

What a `.wap` file builds when no [target](#target) is given: its
[top level](#top-level), as one stage, from an empty tree or from what its
`FROM` names. A module's default
build is its own: its top-level `APP`s and `LAUNCH`es are never the
importer's ([execution-model.md](execution-model.md#the-top-level-and-the-tree)).

### Detail level

How much of a build `wrappa build`'s table shows: **compact** (the default),
**full** (`-v`) or **debug** (`-vv`)
([cli/build.md § "Detail levels"](cli/build.md#detail-levels)).

### Event

Something the builder reports doing, as it happens: a statement reached
and ended, a layer restored, a wait for a [lock](#lock), a signal's
[trigger](#trigger). A [caller](#caller) follows a build by its events,
and `wrappa build` draws its table from them alone
([formats/events.md § "The builder's events"](formats/events.md)).

In a `.wap` file, an event is something an `ON` in a statement's `WITH` hears:
a line its process writes, its end, or one a code instruction's work reports
([wrapp/variables-and-signals.md § "Events of a statement's own"](wrapp/variables-and-signals.md#events-of-a-statements-own)).

### Host

The Mac that wrappa, or an [app](#app) it built, is running on: the Mac
building, during a build, and the Mac the app is opened on, at
[launch](#launch). The two needn't be the same Mac
([wrapp/value-expressions.md](wrapp/value-expressions.md)).

### Layer

A [tree](#tree) as it was after a step, kept so a later build that would
make the same restores it rather than running the steps again, as Docker's
build cache does ([building/what-builds-keep.md](building/what-builds-keep.md#layers)).

### Mirror

Another URL for the same download, given with `ADD --mirror` or a `fetch`
mount's `--mirror`, and tried in order after the main URL fails. It's
allowed only with a checksum, which is what makes another URL safe
([wrapp/instructions/add.md](wrapp/instructions/add.md)).

### Phase

What wrappa is doing: `lint` (checking), `plan` (working a target out),
`build` (running the plan's steps) or `launch` (the app running what the
build recorded)
([execution-model.md § "The phases"](execution-model.md#the-phases)).

### Plan

A [target](#target) worked out before anything runs: the stages it needs, in
the [run order](#run-order), with custom instructions expanded. `wrappa plan`
prints one ([building/planning.md](building/planning.md)).

### Run

One time a build reaches a [statement](#statement), in the
[run order](#run-order): a statement in a `FOR`'s body has a run for each
round. Each run has an id, which the plan and the builder's
[events](#event) name it by
([formats/plan.md § "The run order"](formats/plan.md#the-run-order)).

### Run order

The order a build runs its [statements](#statement) in, fixed by the
[target](#target), so whatever a step reads is the same in every build of
that target
([execution-model.md § "The run order"](execution-model.md#the-run-order)).

### Session

What belongs to one build, or one [launch](#launch), and is removed when it
ends, however it ends, such as its session [stores](#store)
([wrapp/stores.md § "Where each lives"](wrapp/stores.md#where-each-lives)).

### Staging

Where a build puts the [app](#app), complete and signed, until it's
installed: a hidden folder beside the destination, when there is one, so
installing is a rename, or in the caches. A **staged app** is one there,
which a [caller](#caller) installs or discards
([swift-api.md § "Staging"](swift-api.md#staging)).

### Target

What a build makes the app from: the stage `--target` names, or without one
the [top level](#top-level), the [default build](#default-build). Only the
stages it needs are built, and it fixes the [run order](#run-order).

### Tree

The files a stage builds: an app's folder, a relative path starting at its
`Contents/`. The target's tree becomes the app. What runs a process or
changes the tree needs one
([execution-model.md](execution-model.md#the-top-level-and-the-tree)).

## Launching

### Error window

The alert the [launcher](#launcher) shows when a [launch](#launch) fails:
what happened, with Show Log and Quit
([app-runtime.md § "The error window"](app-runtime.md#the-error-window)).

### Launch

What the [app](#app) does when someone opens it: starts one program, or runs
the statements of a `LAUNCH` block. `launch` is also the [phase](#phase) it
runs in ([app-runtime.md](app-runtime.md),
[wrapp/instructions/launch.md](wrapp/instructions/launch.md)).

### Launcher

The app's executable, which carries out its [launch](#launch): it starts the
program, or runs the launch's statements, and shows the error window if it fails. An app
built with `APP --executable` has another program in its place, and no
launcher ([app-runtime.md](app-runtime.md)).

## Extensions

### Code instruction

A [custom instruction](#custom-instruction) implemented by a program, an
[executable handler](#executable-handler):
`REGISTER INSTRUCTION <name> <path>`. wrappa's own instructions that do work
(`ADD`, `RUN`, `EDIT`, `START` and the like) are code instructions too, run
in-process
([extensions/executable-handlers.md](extensions/executable-handlers.md)).

### Command runner

A way to run a `RUN`'s or `START`'s command, rewriting it or running it
itself, such as with a bundled program: one of the
[extension points](#extension-point), registered with
`REGISTER COMMAND-RUNNER`
([extensions/extension-points.md](extensions/extension-points.md)).

### Editor

A kind of change `EDIT` makes, chosen by the options it's given (`--ini`,
`--plist`, Windows' registry): one of the
[extension points](#extension-point), registered with `REGISTER EDITOR`
([extensions/extension-points.md](extensions/extension-points.md)).

### Executable handler

A [handler](#handler) implemented by a program rather than a block, which
wrappa talks to over JSON, in a sandbox: a code instruction's, an
unpacker's, a path scheme's, an editor's, a command runner's or a
watchable's ([extensions/executable-handlers.md](extensions/executable-handlers.md),
[extensions/protocol/messages.md](extensions/protocol/messages.md)).

### Extension point

A place where wrappa looks something up while planning, which `REGISTER`
adds a [handler](#handler) to: `INSTRUCTION`
([custom instructions](#custom-instruction)), `UNPACKER`
([unpackers](#unpacker)), `PATH-SCHEME` ([path schemes](#path-scheme)),
`EDITOR` ([editors](#editor)), `COMMAND-RUNNER`
([command runners](#command-runner)), `MOUNT-TYPE`
([mount types](#mount-type)), `TOOL` ([tools](#tool)) and `WATCHABLE`
([watchables](#watchable)). wrappa's own support is registered the same way
([extensions/extension-points.md](extensions/extension-points.md)).

### Extension request context

What a request to an [executable handler](#executable-handler) says about the
place it's asked about: whether that's in a build or a launch, its stage and
folder, and the variables and processes there. It's the request's `context`.
Whether a request has one, and what's in it, depends on its action and phase.
On a page about extensions, it's called the request context. The kind of body
a statement is in is another thing, its [body context](#body-context)
([extensions/protocol/actions.md § "The actions"](extensions/protocol/actions.md#the-actions)).

### Handler

What's registered for an [extension point](#extension-point): a block of
statements, or a program, an [executable handler](#executable-handler)
([extensions/extension-points.md](extensions/extension-points.md)).

### Mount type

A kind of [mount](#mount) a module adds, registered with
`REGISTER MOUNT-TYPE` and written as a mount's type (`MOUNT wine::drive`)
([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](extensions/extension-points.md#register-mount-type)).

### Path scheme

A kind of path, such as Windows' (`wine://C:\…`), what it means and how to
download one: one of the [extension points](#extension-point), registered
with `REGISTER PATH-SCHEME`. `stage://…`, `store://…`, `http` and `https`
are wrappa's own ([wrapp/paths.md](wrapp/paths.md),
[extensions/extension-points.md](extensions/extension-points.md)).

### Tool

A command a module offers outside any build, registered with
`REGISTER TOOL` and run with `wrappa module <module> <tool>`, such as the
wine module's `audit`
([extensions/extension-points.md § "REGISTER TOOL"](extensions/extension-points.md#register-tool)).

### Unpacker

A way to unpack an archive of a format, chosen by its name or first bytes
where something is unpacked: one of the
[extension points](#extension-point), registered with `REGISTER UNPACKER`
([extensions/extension-points.md](extensions/extension-points.md)).

### Watchable

A kind of thing that can be watched (`LOG`, `FILE`, `PROCESS`,
`VAR CHANGE`, `MANUAL TRIGGER`), registered with
`REGISTER WATCHABLE <keyword>`, one of the
[extension points](#extension-point). Its handler is what wrappa runs to
make a [watcher](#watcher) work
([extensions/extension-points.md](extensions/extension-points.md)).

## Modules

### Core module

A [module](#module) that comes with wrappa, imported by its name rather
than a path (`USE wine`) ([modules/overview.md](modules/overview.md)).

### Host mode

A Wine build's Mac driver handing a program's windows to the app that
started Wine, which shows them as its own (the `app-embedded`
[Wine feature](#wine-feature)). `WineHostKit` holds it, and wrappa's
launcher uses it for every Wine program a launch runs, unless its `RUN` says
`--windows=wine` ([modules/wine/running-programs.md § "A program's windows in the app's own"](modules/wine/running-programs.md#a-programs-windows-in-the-apps-own)).

### Module

A `.wap` file imported by another with `USE`. What it defines is the
importer's from that statement on, in its [namespace](#namespace)
(`wine::macfixes-11.23-build4`)
([modules/overview.md](modules/overview.md)).

### Namespace

A module's name and `::`, written before each name it provides:
`wine::macfixes-11.23-build4`, `WINE::INSTALL`, `${wine::const.bin}`. Names nest
(`b::c::helper`) ([modules/overview.md](modules/overview.md)).

### Registry layer

A `.reg` file in a [store](#store), laid over a Wine prefix's registry
for the keys it owns, by a `wine::registry` [mount](#mount): composed in
before Wine starts, and split back out after it stops, so a game's
settings or a sign-in outlive the [shadow](#shadow)
([modules/wine/registry.md § "Registry layers"](modules/wine/registry.md#registry-layers)).

### Shadow

The file that takes every write to a Wine prefix's disk image at launch,
kept in the wine module's `prefix-data` [store](#store)
([modules/wine/prefix.md § "Shadows"](modules/wine/prefix.md#shadows)).

### Wine feature

A capability a version of Wine lists in its `has`, by name (`color-depth`,
`view-layer`, `app-embedded`), so nothing guesses from a version number
what a build of Wine can do. The wine module's instructions check them
when planning, and `WineKit` acts on them
([modules/wine.md § "Versions and their features"](modules/wine.md#versions-and-their-features)).

### Wine session

Wine running for an app's prefix, from its opening to its close: a started
`wineserver`, or a Wine `RUN`'s own server when none is alive. It isn't a
build's or launch's own [session](#session)
([modules/wine/running-programs.md § "Sharing a Wine server"](modules/wine/running-programs.md#sharing-a-wine-server)).
