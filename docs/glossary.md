# Glossary

Every term the spec gives a meaning of its own, as the spec now stands. Most
are Docker's, and mean what they do in a Dockerfile. A doc links a term here
where it first uses it. Each has one meaning, in the spec, the CLI and the
Swift API alike.

| Term | Area | Means |
| --- | --- | --- |
| [Any path](#any-path) | Wrapp language | A path wherever it is: in the app, the Mac's, or a scheme's |
| [App](#app) | building | The macOS `.app` bundle a build makes |
| [App-relative path](#app-relative-path) | Wrapp language | A path in the app being built, relative to its `Contents/` |
| [Argument](#argument) | Wrapp language | A word given in a statement that isn't an option |
| [Armed](#armed) | Wrapp language | Of a signal: able to be triggered |
| [Block](#block) | Wrapp language | A statement with a body, up to its `END` |
| [Body](#body) | Wrapp language | The statements inside a statement that opens a body, up to its closing word |
| [Build end](#build-end) | Wrapp language | Where `ON BUILD END`'s steps run: after the target's last step, before signing |
| [Caller](#caller) | building | Whoever runs a build: a person at the CLI, or a program using the [Swift API](swift-api.md) |
| [Code instruction](#code-instruction) | extensions | A custom instruction implemented by a program |
| [Command runner](#command-runner) | extensions | A way to run a `RUN`'s command, registered with `REGISTER COMMAND-RUNNER` |
| [Context](#context) | Wrapp language | A kind of body, saying which instructions it takes and when its values must be known |
| [Core module](#core-module) | modules | A module that comes with wrappa, imported by its name |
| [Custom instruction](#custom-instruction) | Wrapp language | An instruction a `.wap` file or module defines |
| [Default build](#default-build) | building | What a `.wap` file builds with no target: its top level |
| [Detail level](#detail-level) | building | How much of a build `wrappa build`'s table shows: compact, full or debug |
| [Editor](#editor) | extensions | A kind of change `EDIT` makes, registered with `REGISTER EDITOR` |
| [Error window](#error-window) | launching | The alert the launcher shows when a launch fails |
| [Event](#event) | building | Something the builder reports doing: a statement reached, a layer restored |
| [Executable handler](#executable-handler) | extensions | A handler implemented by a program |
| [Expression](#expression) | Wrapp language | What works a value out: names, values and operators |
| [Extension point](#extension-point) | extensions | A place wrappa looks something up, which `REGISTER` adds a handler to |
| [Field](#field) | Wrapp language | One named part of an object's kind or a trigger's data (`FIELD`) |
| [Handle](#handle) | Wrapp language | A declared thing, written by its name |
| [Handler](#handler) | extensions | What's registered for an extension point: a block or a program |
| [Host](#host) | building | The Mac that wrappa, or an app it built, is running on |
| [Host mode](#host-mode) | modules | Our Wine builds handing a program's windows to the app that started Wine, to show as its own |
| [Host-relative path](#host-relative-path) | Wrapp language | Somewhere to read from outside the app; relative to the `.wap` file's folder |
| [Inherited scope](#inherited-scope) | Wrapp language | Scope like a Dockerfile's `ENV`: passed on through `FROM` |
| [Input](#input) | Wrapp language | A value a build is given from outside |
| [Instruction](#instruction) | Wrapp language | What a statement does, named by its keyword: `ADD`, `RUN`, `IF`, a custom instruction |
| [Keyword](#keyword) | Wrapp language | The word a statement starts with, naming its instruction |
| [Kind](#kind) | Wrapp language | What a slot takes, written `--kind=` |
| [Known when planned](#known-when-planned) | Wrapp language | Of a value: worked out once, while planning |
| [Known when reached](#known-when-reached) | Wrapp language | Of a value: worked out once, when the line reading it is reached |
| [Launch](#launch) | launching | What the app does when someone opens it |
| [Launcher](#launcher) | launching | The app's executable, which carries out its launch |
| [Layer](#layer) | building | A tree as it was after a step, kept for a later build |
| [Lexical scope](#lexical-scope) | Wrapp language | Scope that ends at its block's `END` |
| [Lock](#lock) | Wrapp language | What makes a store one user at a time |
| [Mirror](#mirror) | building | Another URL for the same pinned download, tried after the main one fails |
| [Module](#module) | modules | A `.wap` file imported by another with `USE` |
| [Mount](#mount) | Wrapp language | Something placed in the tree for a while, by `--mount` or `MOUNT` |
| [Mount type](#mount-type) | extensions | A kind of mount a module adds, with `REGISTER MOUNT-TYPE` |
| [Namespace](#namespace) | modules | A module's name and `::` before the names it provides |
| [Option](#option) | Wrapp language | A `--name` or `--name=<value>` word |
| [Parameter](#parameter) | Wrapp language | A slot of a signature, declared with `PARAM` |
| [Path scheme](#path-scheme) | extensions | A kind of path, such as `wine://…`, registered with `REGISTER PATH-SCHEME` |
| [Phase](#phase) | building | What wrappa is doing: `lint`, `plan`, `build` or `launch` |
| [Place](#place) | Wrapp language | A line and a column in a `.wap` file, the column counting Unicode scalars |
| [Plan](#plan) | building | A target worked out before anything runs |
| [Process](#process) | Wrapp language | A program a step or `START` runs |
| [Record](#record) | Wrapp language | What a stage records into the app rather than builds: `APP`, `LAUNCH` |
| [Registry layer](#registry-layer) | modules | A `.reg` file in a store, laid over a Wine prefix's registry for the keys it owns |
| [Run](#run) | building | One time a build reaches a statement, with an id of its own |
| [Run key](#run-key) | building | What says whether a statement worked out while planning is unchanged since an earlier build |
| [Run order](#run-order) | building | The order a build runs its statements in, fixed by the target |
| [Schema language](#schema-language) | Wrapp language | The one way kinds are written, as `--kind=` or as JSON |
| [Scope](#scope) | Wrapp language | Where something declared can be used |
| [Session](#session) | building | A build's or launch's own, removed when it ends: its session stores, and at launch its processes' output |
| [Shadow](#shadow) | modules | The file that takes every write to a Wine prefix's disk image at launch |
| [Signal](#signal) | Wrapp language | A watcher, with any parameters: something happening, armed or not |
| [Signature](#signature) | Wrapp language | What a keyword's line takes, and where it may be used |
| [Source](#source) | Wrapp language | What `ADD` reads from, or a mount's `source=` |
| [Staging](#staging) | building | Where a build puts the app, complete and signed, until it's installed |
| [Stage](#stage) | Wrapp language | A named tree a `.wap` file can build |
| [State](#state) | Wrapp language | A value that can change, with one value along the run order |
| [Statement](#statement) | Wrapp language | One use of an instruction: what a `.wap` file is made up of |
| [Step](#step) | Wrapp language | A statement that changes the tree: an `ADD`, `RUN` or `EDIT` |
| [Store](#store) | Wrapp language | A named folder kept outside every app |
| [Store key](#store-key) | Wrapp language | What names a store or lock on disk, and with its sharing says which apps share it |
| [Target](#target) | building | What a build makes the app from |
| [Tool](#tool) | extensions | A command a module offers outside any build, run with `wrappa module` |
| [Top level](#top-level) | Wrapp language | Everything outside every `STAGE` and `REGISTER` block |
| [Tree](#tree) | building | The files a stage builds, which become the app |
| [Trigger](#trigger) | Wrapp language | Each time a signal happens, and the verb for it |
| [Unarmed](#unarmed) | Wrapp language | Of a signal: unable to be triggered |
| [Unpacker](#unpacker) | extensions | A way to unpack an archive, registered with `REGISTER UNPACKER` |
| [Value](#value) | Wrapp language | JSON: what a `${…}` reads and an expression works out |
| [`.wap` file](#wap-file) | Wrapp language | A file of statements saying how to build an app |
| [Watchable](#watchable) | extensions | A kind of thing that can be watched, such as `LOG` |
| [Watcher](#watcher) | Wrapp language | A watchable written with its arguments |
| [Wine feature](#wine-feature) | modules | A capability a Wine version lists in its `has`, by name |
| [Wine session](#wine-session) | modules | Wine running for an app's prefix: opened with its links and (at launch) its image, closed when Wine is shut down |
| [Word](#word) | Wrapp language | One item of a line, split on spaces |
| [Wrapp](#wrapp) | Wrapp language | The language a `.wap` file is written in, which wrappa reads |

## Terms

### Any path

Text naming a path wherever it is: a relative one in the app, as a
[app-relative path](#app-relative-path) is; an absolute one the
[host](#host)'s; or a scheme's (`stage://…`, `store://…`, `wine://…`),
but never a URL. `APP --icon` takes one, as does a module's option naming
a folder that may be anywhere. `--kind=any-path` is its [kind](#kind)
([wrapp/types.md](wrapp/types.md#text-with-a-meaning)).

### App

What a build makes: a macOS `.app` bundle, holding the target's
[tree](#tree), the [launch](#launch), and the [launcher](#launcher) that
carries it out
([app-runtime.md](app-runtime.md)).

### App-relative path

A path in the app being built, relative to its `Contents/`:
`ADD`'s destination, `EDIT`'s file, a mount's `target=`, a relative
`LAUNCH` program. `..` is the app's top level, and an absolute path is
refused where only the app is taken. `--kind=app-relative-path` is its
[kind](#kind) ([wrapp/types.md](wrapp/types.md#text-with-a-meaning)).
See [Host-relative path](#host-relative-path).

### Argument

A [word](#word) given in a [statement](#statement) that isn't an [option](#option):
what it works on, such as `ADD`'s source and destination. A custom
instruction's arguments are its [parameters](#parameter) without
`--option`, given by position.

### Armed

Of a [signal](#signal): able to be [triggered](#trigger). A signal with no
parameters is armed from its declaration to the end of its scope. One with
parameters is unarmed until something **arms** it, giving it its arguments
(`RUN --monitor-process`, `START --monitor-process`, `START --ready-when`,
`--fail-when` or `--done-when`, or a code instruction run as a process), and
is armed until that thing ends, or, for `--ready-when`, `--fail-when` and
`--done-when`, until its first trigger.
Arming one that's armed already is an error naming both causes. `ON` never
arms a signal: it only listens
([wrapp/states-and-signals.md](wrapp/states-and-signals.md)). See
[Unarmed](#unarmed).

### Block

A [statement](#statement) with a [body](#body), up to its `END`.
A **scope block** (`STAGE`, `REGISTER`, `SIGNAL`) has a scope of its own: a
stage passes what it declares on to the stages built `FROM` it, and a
`REGISTER` or `SIGNAL` block gives its body its [parameters](#parameter). A
**plain block** (`IF`, `LAUNCH`'s block form, `LAYER-HINT`, `ON`, `TRY`, and the
loops) only groups statements
([wrapp/blocks-and-scope.md](wrapp/blocks-and-scope.md)).

### Body

The [statements](#statement) inside a statement that opens one, up to its
closing word: `END`, or another its [signature](#signature) names (`ELSE`,
`ELSE IF`, `UNTIL`). Which instructions a body may hold is its
[context](#context)'s to say
([wrapp/syntax.md](wrapp/syntax.md#lines)).

### Build end

Where [`ON BUILD END`](wrapp/instructions/on.md#on-build-end)'s steps
run: after the [target](#target)'s last [step](#step), on the finished
[tree](#tree), before the app is signed, last-registered first, as Go's
`defer` runs. They're inherited through `FROM`, keep one [layer](#layer),
and end the [run order](#run-order).

### Caller

Whoever runs a build: the person running `wrappa build`, or a program using
the Swift API. A caller follows a build through its [events](#event) and
its signals' [triggers](#trigger), never its states
([execution-model.md](execution-model.md#following-a-build)).

### Code instruction

A [custom instruction](#custom-instruction) implemented by a program, an
[executable handler](#executable-handler):
`REGISTER INSTRUCTION <name> <path>`. Asked while planning, it gives back the
steps it's made of, and may do work of its own when they run
([extensions/executable-handlers.md](extensions/executable-handlers.md)).
wrappa's own instructions that do work (`ADD`, `RUN`, `EDIT`, `START` and
the like) are code instructions too, run in-process.

### Command runner

A way to run a `RUN`'s or `START`'s command, rewriting it or running it
itself, such as with a bundled program: one of the
[extension points](#extension-point), registered with
`REGISTER COMMAND-RUNNER`
([extensions/extension-points.md](extensions/extension-points.md)).

### Context

A kind of [body](#body). It says which [instructions](#instruction) may be
used in it, and when its values must be known. The top level, a stage, a
handler's body, a launch and an `ON`'s body take the build's and launch's
instructions; a [signature](#signature) takes `PARAM`; a `REGISTER KIND`'s
body takes `FIELD`; a `SIGNAL`'s body takes `PARAM`, its watcher's `ON` and
`FIELD`. Each instruction belongs to the contexts that take it, so `FIELD` in
a stage is an error, and an extension can add a context with instructions of
its own. A custom instruction may share a name with one of the language's:
in a context that takes the language's instruction, the name means the
language's, and in any other, the custom one. `PARAM` and `RETURN` are the
exceptions, which no custom instruction may be named
([wrapp/blocks-and-scope.md](wrapp/blocks-and-scope.md),
[execution-model.md](execution-model.md#when-a-value-is-known)).

### Core module

A [module](#module) that comes with wrappa, imported by its name rather
than a path (`USE wine`) ([modules/overview.md](modules/overview.md)).

### Custom instruction

An instruction a `.wap` file or module defines, used by its name
(`PRE-INSTALL-SETUP`): made of the statements in its body
(`REGISTER INSTRUCTION <name>` … `END`), as if they were written where it's
used, or implemented by a program, a [code instruction](#code-instruction).
It's a macro, expanded while planning, and never recursive. One may return a
[handle](#handle), which the caller names with `AS`
([wrapp/instructions.md](wrapp/instructions/register.md#register-instruction)).

### Default build

What a `.wap` file builds when no [target](#target) is given: its
[top level](#top-level), as one stage, from an empty tree or from what its
`FROM` names. A module's default
build is its own: its top-level `APP`s and `LAUNCH`es are never the
importer's ([execution-model.md](execution-model.md#the-top-level-and-the-tree)).

### Detail level

How much of a build `wrappa build`'s table of the [run order](#run-order)
shows: **compact**, a row for each [step](#step) (the default); **full**
(`-v`), every [statement](#statement) the build reaches, as `wrappa fmt`
writes it; or **debug** (`-vv`), full with each step's output kept and the
notes only debugging needs
([cli.md § "Detail levels"](cli.md#detail-levels)).

### Editor

A kind of change `EDIT` makes, chosen by the options it's given (`--ini`,
`--plist`, Windows' registry): one of the
[extension points](#extension-point), registered with `REGISTER EDITOR`
([extensions/extension-points.md](extensions/extension-points.md)).

### Error window

The alert the [launcher](#launcher) shows when a [launch](#launch) fails:
what happened, with Show Log and Quit
([app-runtime.md § "The error window"](app-runtime.md#the-error-window)).

### Event

Something the builder reports doing, as it happens: a statement reached
and ended, a layer restored, a wait for a [lock](#lock), a signal's
[trigger](#trigger). A [caller](#caller) follows a build by its events,
and `wrappa build` draws its table from them alone
([swift-api.md § "The builder's events"](swift-api.md#the-builders-events)).

### Executable handler

A [handler](#handler) implemented by a program rather than a block, which
wrappa talks to over JSON, in a sandbox: a code instruction's, an
unpacker's, a path scheme's, an editor's, a command runner's or a
watchable's ([extensions/executable-handlers.md](extensions/executable-handlers.md),
[extensions/extension-protocol.md](extensions/extension-protocol.md)).

### Expression

What works a [value](#value) out: names (`state.attempt`), JSON values,
lists and objects, and operators (`==`, `+`, `AND`, `HAS`). It's written
bare where a line expects a whole one (after `=`, an `IF`'s condition) and
in `${…}` inside a word. It makes values, never instructions or blocks
([wrapp/value-expressions.md](wrapp/value-expressions.md),
[wrapp/syntax.md](wrapp/syntax.md#after-)).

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

### Field

One named part of an object's [kind](#kind), declared with
`FIELD <name> --kind=…`: in a `REGISTER KIND`, a field of the kind it
declares; in a `SIGNAL` block, a field of its [triggers](#trigger)' data.
`FIELD` belongs to those [contexts](#context) only
([wrapp/types.md](wrapp/types.md#register-kind)).

### Handle

A declared thing, written by its **name**: a state, signal, process, store,
lock, stage or mount. A slot that takes a handle takes its name, bare
(`SET mode`, `STOP wineserver`, `FROM base`); a value is read with `${…}`,
such as a handle's fields (`${process.wineserver.output}`). A handle isn't a
[value](#value): it can't be stored in a state, but it can be a
[parameter](#parameter)'s kind, and a custom instruction can return one
([wrapp/syntax.md](wrapp/syntax.md#handles-and-values),
[wrapp/types.md](wrapp/types.md#handles)).

### Handler

What's registered for an [extension point](#extension-point): a block of
statements, or a program, an [executable handler](#executable-handler)
([extensions/extension-points.md](extensions/extension-points.md)).

### Host

The Mac that wrappa, or an [app](#app) it built, is running on: the Mac
building, while a build runs, and the Mac the app is opened on, at
[launch](#launch). The two needn't be the same Mac, so what's true of one
(its architecture, its macOS, a program installed on it) needn't be true of
the other. `${platform.…}` describes the host
([wrapp/value-expressions.md](wrapp/value-expressions.md)).

### Host mode

Our Wine builds' Mac driver handing a program's windows to the app that
started Wine, which shows them as its own (the `app-embedded`
[Wine feature](#wine-feature)). It's `WineHostKit`'s, not the wine
module's ([modules/wine.md § "A program's windows in the app's own"](modules/wine.md#a-programs-windows-in-the-apps-own)).

### Host-relative path

Text naming somewhere to read from, outside the app: a path of the
[host](#host) (a relative one in the `.wap` file's folder, a module's own in a
module's), a stage's (`stage://…`), a store's (`store://…`), a scheme's
(`wine://…`), or a URL.
`ADD`'s source, a `bind` mount's `source=` and `USE`'s module are
host-relative paths; `--kind=host-relative-path` is its [kind](#kind)
([wrapp/types.md](wrapp/types.md#text-with-a-meaning)). See
[App-relative path](#app-relative-path).

### Inherited scope

The [scope](#scope) almost every declaration has, as a Dockerfile's `ENV`
does: it's made in the stage being built when it's reached, and usable from
there on. It's passed on to every stage built `FROM` that stage, and to the
top level built on it with its own `FROM`, and from the top level to every
stage
([wrapp/blocks-and-scope.md](wrapp/blocks-and-scope.md)).

### Input

A [value](#value) the build is given from outside (`INPUT`, `--input`), as
Docker's build arguments are: text, a number, a bool, a list, an object, a
host-relative path such as a disc, or a URL ([wrapp/input.md](wrapp/input.md)).

### Instruction

What a [statement](#statement) does, named by its [keyword](#keyword):
`ADD`, `RUN`, `STAGE`, `IF`, or a [custom instruction](#custom-instruction).
`ADD`, `RUN` and `EDIT` statements are [steps](#step); others declare
something (`INPUT`, `STORE`, `CONST`), [record](#record) something
(`LAUNCH`, `APP`), import a module (`USE`), or open a [block](#block)
(`STAGE`, `IF`) ([wrapp/instructions.md](wrapp/instructions.md)).
An instruction is the kind; each use of it is a statement. Docker's
"instruction" names both; wrappa keeps the word for the kind. An instruction
belongs to the [contexts](#context) that take it: `PARAM` to signatures,
`FIELD` to a `REGISTER KIND`'s and a `SIGNAL`'s bodies, most to a build's and
a launch's.

### Keyword

The word a [statement](#statement) starts with, naming its
[instruction](#instruction): `ADD` in
`ADD assets/a.icns Resources/`. Keywords are case-insensitive, upper case by
convention ([wrapp/syntax.md](wrapp/syntax.md#case)).

### Kind

What a slot takes, written `--kind=<kind>` with its options (`--of=`,
`--one-of=`, `--default=`): a JSON value's (`text`, `number`, `integer`,
`bool`, `list`, `object`, `any`), text with a meaning (`app-relative-path`, `host-relative-path`, `url`,
`regex`, `checksum`, `duration`), a [handle](#handle)'s (`process`, `signal`, …), or one
a module declares with `REGISTER KIND`. A `STATE` or `CONST` without one
takes its value's ([wrapp/types.md](wrapp/types.md#kinds)).

### Known when planned

Of a [value](#value): worked out once, while planning, so it's the same in
every build of the plan. An input, a `CONST`, a custom instruction's `PARAM`, and
`${platform.…}` and a state in a build are known when planned, and a build's steps take only
values known when planned
([execution-model.md](execution-model.md#when-a-value-is-known)).

### Known when reached

Of a [value](#value): worked out once, when the line reading it is reached,
during a build (in an `ON`'s body) or a launch: a trigger's data, a started
process's fields, a store's folder at launch, a state or `${platform.…}` at launch
([execution-model.md](execution-model.md#when-a-value-is-known)).

### Launch

What the [app](#app) does when someone opens it: starts one program
(`LAUNCH <program>`), or runs the statements of a `LAUNCH` block. It's recorded
with the app, not run by the build, and the last `LAUNCH` a stage reaches
wins ([app-runtime.md](app-runtime.md),
[wrapp/instructions.md](wrapp/instructions/launch.md)). `launch` is
also the [phase](#phase) in which it runs.

### Launcher

The app's executable, which carries out its [launch](#launch): it starts the
program, or runs the launch's statements, and shows the error window if it fails. An app
built with `APP --executable` has another program in its place, and no
launcher ([app-runtime.md](app-runtime.md)).

### Layer

A [tree](#tree) as it was after a step, kept so a later build that would
make the same restores it rather than running the steps again, as Docker's
build cache does ([building/layers.md](building/layers.md)).

### Lexical scope

The [scope](#scope) a [parameter](#parameter), a handler's
`${handler.…}`, a `FOR`'s name, a returned handle's name in the body
returning it, and a failure's `${error.…}` have, as in most programming languages: it belongs to the
block it's written in, and ends at that block's `END`
([wrapp/blocks-and-scope.md](wrapp/blocks-and-scope.md)).

### Lock

What makes a [store](#store) one user at a time, across builds and running
apps (`LOCK`, `--exclusive=`). It's named by a [store key](#store-key), so
every store locked with the same key, whatever app declares it, shares one
lock ([wrapp/stores.md § "How a lock is held"](wrapp/stores.md#how-a-lock-is-held)).

### Mirror

Another URL for the same download, given with `ADD --mirror` or a `fetch`
mount's `mirror=`, and tried in order after the main URL fails. It's
allowed only with a checksum, which is what makes another URL safe
([wrapp/instructions.md § "ADD"](wrapp/instructions/add.md)).

### Module

A `.wap` file imported by another with `USE`. What it defines (stages,
instructions, signals, stores, locks, values, kinds) is the importer's from
that line on, in its [namespace](#namespace): `wine::macfixes-11.23-build4`. It may declare
params, given on `USE` (`USE platform --account=alice`). Its top level
runs once in a build, without a tree, the first time the build reaches a
`USE` of it ([modules/overview.md](modules/overview.md)).

### Mount

Something placed in the [tree](#tree) for a while, a link to a store's
folder or a file of the Mac's: for one step, with `RUN --mount=…`, or until
its `UNMOUNT` or its stage's end, with `MOUNT`. A mount named with `AS` is a
[handle](#handle)
([wrapp/processes-and-mounts.md](wrapp/processes-and-mounts.md)).
Its type is wrappa's (`store`, `bind`, `fetch`) or a module's
[mount type](#mount-type).

### Mount type

A kind of [mount](#mount) a module adds, one of the
[extension points](#extension-point), registered with
`REGISTER MOUNT-TYPE` and written after `type=` (`type=wine::drive`). Its
[executable handler](#executable-handler) places and removes it. One
usable at launch has its target outside the app, and one may replace its
target, which wrappa sets aside while it's in place
([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](extensions/extension-points.md#register-mount-type)).

### Namespace

A module's name and `::`, written before each name it provides:
`wine::macfixes-11.23-build4`, `WINE::INSTALL`, `${wine::const.bin}`. Names nest
(`b::c::helper`) ([modules/overview.md](modules/overview.md)).

### Option

A `--name` or `--name=<value>` [word](#word) given in a statement, as a
Dockerfile's flags are (`ADD --checksum=…`, `RUN --mount=…`). An option of
kind `bool` given bare is `true`, and left out is its default, or `false`
without one; it may also be given a value (`--create=${param.create}`)
([wrapp/syntax.md](wrapp/syntax.md#options)).

### Parameter

A slot of a [signature](#signature), declared with
`PARAM <name> [--kind=…] [--option] [--default=…]` first in a
`REGISTER INSTRUCTION`, `REGISTER COMMAND-RUNNER` or `SIGNAL` block, or at a
module's top level, and read there as `${param.<name>}`. `PARAM` belongs to
the signature [context](#context), is reserved everywhere else, and has
[lexical scope](#lexical-scope). One of a handle's kind is a
[handle](#handle) in the body, under its name. A `PARAM` is reported where
it's given its value: at a use, at a module's `USE`, where a step arms its
signal, or among a command runner's statements where a `RUN` uses it.

### Path scheme

A kind of path, such as Windows' (`wine://C:\…`), what it means and how to
download one: one of the [extension points](#extension-point), registered
with `REGISTER PATH-SCHEME`. `stage://…`, `store://…`, `http` and `https`
are wrappa's own ([wrapp/paths.md](wrapp/paths.md),
[extensions/extension-points.md](extensions/extension-points.md)).

### Phase

What wrappa is doing: `lint` (checking), `plan` (working a target out),
`build` (running the plan's steps) or `launch` (the app running what the
build recorded). Planning and building are deterministic, as far as wrappa
can make them; a launch isn't. When a value is known is a property of the
value, not a phase
([execution-model.md](execution-model.md#the-phases)).

### Place

Where something is in a `.wap` file: its line and its column, both from 1.
A column counts Unicode scalar values (code points), so it means the same
thing whichever version of Unicode a reader has
([wrapp/syntax.md § "Places in a file"](wrapp/syntax.md#places-in-a-file)).

### Plan

A [target](#target) worked out before anything runs: the stages it needs,
in the [run order](#run-order), custom instructions' statements expanded, what's
[known when planned](#known-when-planned) filled in and `IF`s decided, with
what's left for a launch kept as structure. `wrappa plan` prints one, and
`plan` is the [phase](#phase) that makes it
([building/planning.md](building/planning.md)).

### Process

A program a `RUN` or `START` runs. A `RUN`'s lives only for its step; a
`START`ed one runs beside the lines after it until its `STOP`, its `WAIT`
or its stage's end, and when named with `AS` is a [handle](#handle), its
fields read as `${process.<name>.…}`
([wrapp/processes-and-mounts.md](wrapp/processes-and-mounts.md)).

### Record

An instruction whose statements record something into the app rather than build it:
`APP` (the app's settings) and `LAUNCH`. It isn't a step, and changes no
layer's key. For each `APP` value the last wins, but entitlements, which
add up, and the last `LAUNCH` wins ([wrapp/instructions.md](wrapp/instructions.md)).

### Registry layer

A `.reg` file in a [store](#store), laid over a Wine prefix's registry
for the keys it owns, by a `wine::registry` [mount](#mount): composed in
before Wine starts, and split back out after it stops, so a game's
settings or a sign-in outlive the [shadow](#shadow)
([modules/wine.md § "Registry layers"](modules/wine.md#registry-layers)).

### Run

One time a build reaches a [statement](#statement), in the
[run order](#run-order). A statement in a `FOR`'s body has a run for each
round, each with values of its own. Each run has an id, numbered in the run
order, which the plan's `run-order` and the builder's [events](#event) name
it by ([building/planning.md § "The run order"](building/planning.md#the-run-order)).

### Run key

A hash a [run](#run) of a statement worked out while planning has: of the
key of the last [step](#step) before it in its chain, and the planned forms
of the statements worked out since. A statement whose run key an earlier
build recorded, after steps that were all restored, is unchanged, and
`wrappa build`'s table mutes it
([building/layers.md § "A run key"](building/layers.md#a-run-key)).

### Run order

The order a build runs its [statements](#statement) in, which is fixed by the
[target](#target). The top level runs first when a target is given. A
stage's `FROM` stage runs before its body, and the top level's where its
`FROM` is written; a stage it adds from runs at the step that adds from it;
a stage needed twice runs at the first. So whatever a step reads is the
same in every build of that target
([execution-model.md](execution-model.md#the-phases)).

### Schema language

The one way [kinds](#kind) are written, for an `INPUT`, a `PARAM`, a
`FIELD`, a `RETURN`, a trigger's data, what a handler
is given and an executable handler's `signature` answer. In a `.wap` file it's
`--kind=` and its options; elsewhere it's JSON, a strict subset of JSON
Schema 2020-12, and the two map one to one
([wrapp/types.md](wrapp/types.md#the-json-form)).

### Scope

Where something declared can be used. Most declarations have
[inherited scope](#inherited-scope); a [parameter](#parameter),
`${handler.…}`, a `FOR`'s name, a returned handle's name in its body and
`${error.…}` have [lexical scope](#lexical-scope), as do a module's params.
Which apps share a store or lock is something else, its `--shared-by` and
[key](#store-key)
([wrapp/blocks-and-scope.md](wrapp/blocks-and-scope.md)).

### Session

What belongs to one build, or one [launch](#launch), and is removed when it
ends, however it ends: its session [stores](#store)
(`--retention=session`), and at launch its processes' output files. A
launch's is a folder named by a new UUID, which the app's next launch
removes if a crash left it
([wrapp/stores.md § "Where each lives"](wrapp/stores.md#where-each-lives)).

### Shadow

The file that takes every write to a Wine prefix's disk image at launch
(`hdiutil attach -shadow`), kept in the wine module's `prefix-data`
[store](#store), one for each image. It's the safety net for what no link
or [registry layer](#registry-layer) catches, and starts fresh when the
image changes
([modules/wine.md § "Shadows"](modules/wine.md#shadows)).

### Signal

Something happening, that an `ON` hears: a [watcher](#watcher), named
(`SIGNAL <name>`) or written in place after an `ON`, with any
[parameters](#parameter). It's one thing, [armed](#armed) or
[unarmed](#unarmed), and each time it happens is a [trigger](#trigger),
with its data. A caller follows a build through its signals
([wrapp/states-and-signals.md](wrapp/states-and-signals.md)).

### Signature

What a [keyword](#keyword)'s line takes: its arguments and options with
their [kinds](#kind), the words it expects between them (`FROM`,
`MATCHES`), and whether it takes `= <expression>` or `AS <name>`. It also
says whether it opens a body and of which [context](#context), whether the
rest of its line is raw, its closing lines, and the contexts it may be used
in (a code instruction's says `build` and/or `launch`). Every instruction
has one, core ones included; a custom instruction's comes from
its `PARAM`s and body, and a code instruction's from asking its program
([wrapp/syntax.md](wrapp/syntax.md#what-a-signature-tells-the-parser)).

### Source

Docker's meaning only: what `ADD` reads from, and a mount's `source=`. Its
[kind](#kind) is a [host-relative path](#host-relative-path).

### Stage

A named [tree](#tree) a `.wap` file can build, as in a multi-stage Dockerfile:
a `STAGE <name> [FROM <stage or path>]` block. A stage can be built on
(`FROM <stage>`), added from (`ADD stage://<stage>/<path>`), or built as the
[target](#target) ([wrapp/instructions.md](wrapp/instructions/stage.md)).

### Staging

Where a build puts the [app](#app), complete and signed, until it's
installed: a hidden folder beside the destination, when there is one, so
installing is a rename, or in the caches. A **staged app** is one there,
which a [caller](#caller) installs or discards
([swift-api.md § "Staging"](swift-api.md#staging)).

### State

A value that can change, declared with `STATE` and changed with `SET`: one
[handle](#handle), with one value along the [run order](#run-order), as a
variable in a script has. A step reads what the last `SET` the build ran
left it as, in whichever stage. Which stages can name it is scoped, as any
declaration is. In a build it's [known when planned](#known-when-planned);
at launch, read as it stands when it's reached
([wrapp/states-and-signals.md](wrapp/states-and-signals.md)).

### Statement

One use of an [instruction](#instruction), in any
[context](#context): its [keyword](#keyword), then its options and
arguments, and the [body](#body) it opens, if it opens one, up to its
closing words (`END`, `ELSE`, `ELSE IF`, `UNTIL`), which belong to it. A
`.wap` file is made up of statements, and so is a handler's answer. A build
reports each statement each time the [run order](#run-order) reaches it; the
statements of a definition (a `SIGNAL`'s body, a `REGISTER KIND`'s) are
reached only through what uses it. Some are [steps](#step)
([wrapp/syntax.md](wrapp/syntax.md)).

### Step

A [statement](#statement) that changes the [tree](#tree) when the build
runs it (an `ADD`, `RUN` or `EDIT`), as a Dockerfile instruction that makes
a layer does.
Every step is keyed, and a layer is kept after some
([building/layers.md](building/layers.md)).
Where there's no tree, as at the top level with a target, steps are skipped.

### Store

A named folder kept outside every app, which a launch reads by its path
(`${store.<name>}`, or `store://<store>/<path>`) and build steps mount, but
for a kept one, which a build never reaches: a game's saves, a cache, a shared sign-in. Like a Docker named volume, it's kept apart from what it's mounted
into and outlives it; unlike one, it's declared with a retention (`keep`,
`cache` or `session`) and who shares it, has a [key](#store-key), and can
have a [lock](#lock). What a store holds is in its folder's `contents/`
([wrapp/stores.md](wrapp/stores.md)).

### Store key

What names a [store](#store) or [lock](#lock) on disk (`--key=`,
`com.example.beneath-a-steel-sky.saves`), its name by default. With its
sharing it says which apps share it: shared by `app-bundle-id`, each app has
its own store with that key; shared by `key`, every app declaring the key
shares one. Not to be confused with a step's key in the [layer](#layer) cache
([wrapp/stores.md](wrapp/stores.md)).

### Target

What a build makes the app from: the stage `--target` names, or without one
the [top level](#top-level), the [default build](#default-build). Only the
stages it needs are built, and it fixes the [run order](#run-order).

### Tool

A command a module offers outside any build, one of the
[extension points](#extension-point), registered at its top level with
`REGISTER TOOL` and run with `wrappa module <module> <tool>`: the wine
module's `audit` and `shadows`. Its signature gives what it takes and the
value it returns, and it runs unsandboxed, as a launch does
([extensions/extension-points.md § "REGISTER TOOL"](extensions/extension-points.md#register-tool)).

### Top level

Everything outside every `STAGE` and `REGISTER` block. With a target, it
runs first, without a tree, so its declarations and `SET`s are in place
before any stage; without one, it's one stage, from an empty tree or from
what its `FROM` names, the [default build](#default-build)
([execution-model.md](execution-model.md#the-top-level-and-the-tree)).

### Tree

The files a stage builds: an app's folder, a relative path starting at its
`Contents/`. The target's tree becomes the app. What runs a process or
changes the tree needs one
([execution-model.md](execution-model.md#the-top-level-and-the-tree)).

### Trigger

Each time a [signal](#signal) happens: an armed signal's watcher finds
something, an `ON`'s own watcher does, or `TRIGGER` names it. It carries
data, read as `${signal.<name>.<field>}` in an `ON` listening to it. The
verb is *trigger* too. A build's triggers are what a [caller](#caller)
follows; those that follow the run order are replayed from a restored
layer, and those that follow a process aren't
([execution-model.md](execution-model.md#following-a-build)).

### Unarmed

Of a [signal](#signal): unable to be [triggered](#trigger). A signal with
parameters is unarmed until something arms it, and is **disarmed** when that
thing ends; it may be armed again later, with other arguments. See
[Armed](#armed).

### Unpacker

A way to unpack an archive of a format, chosen by its name or first bytes
where something is unpacked: one of the
[extension points](#extension-point), registered with `REGISTER UNPACKER`
([extensions/extension-points.md](extensions/extension-points.md)).

### Value

What a `${…}` reads, through its namespace (`input.`, `const.`, `state.`,
`param.`, `signal.`, `process.`, `store.`, `platform.`, …), and what an
[expression](#expression) works out. A value is JSON: text, a number,
`true` or `false`, `null`, a list or an object. Some text has a meaning (a
path in the app or one to read from). A [handle](#handle) isn't a value, though its fields are.
Each value is [known when planned](#known-when-planned) or
[known when reached](#known-when-reached)
([wrapp/types.md](wrapp/types.md#values),
[wrapp/value-expressions.md](wrapp/value-expressions.md)).

### `.wap` file

A text file of [statements](#statement), written in [Wrapp](#wrapp), saying how
to build an app, as a Dockerfile says how to build an image
([wrapp/overview.md](wrapp/overview.md)). A file that's alone is named
`app.wap` by convention; where there are several, each is named for what it is
(`game.wap`, `wine.wap`).

### Watchable

A kind of thing that can be watched (`LOG`, `FILE`, `PROCESS`,
`STATE CHANGE`, `MANUAL TRIGGER`), registered with
`REGISTER WATCHABLE <keyword>`, one of the
[extension points](#extension-point). Its handler is what wrappa runs to
make a [watcher](#watcher) work
([extensions/extension-points.md](extensions/extension-points.md)).

### Watcher

A [watchable](#watchable) written with its arguments
(`LOG "${param.installer.output}" MATCHES "…"`, `PROCESS installer --end`),
after an `ON` or a `SIGNAL`'s `ON`. Every [signal](#signal) has one, written
the same way after either `ON`
([wrapp/states-and-signals.md](wrapp/states-and-signals.md)).

### Wine feature

A capability a version of Wine lists in its `has`, by name (`color-depth`,
`view-layer`, `app-embedded`), so nothing guesses from a version number
what a build of Wine can do. The wine module's instructions check them
when planning, and `WineKit` acts on them
([modules/wine.md § "Versions and their features"](modules/wine.md#versions-and-their-features)).

### Wine session

Wine running for an app's prefix, from its opening to its close: a
started `wineserver`, or a Wine `RUN`'s own server when none is alive.
Opening it requires Rosetta, attaches the prefix's disk image at launch,
and makes its links; closing it shuts Wine down, splits the
[registry layers](#registry-layer), removes the links and, at launch,
detaches the image. Not a build's or launch's own [session](#session)

([modules/wine.md § "Sharing a Wine server"](modules/wine.md#sharing-a-wine-server)).

### Word

One item of a line, split on spaces: bare text, quoted text and `${…}`
values, touching. A word that's exactly one `${…}` keeps its value's kind;
one with `${…}` and anything else is text; and one with no `${…}`, given to
a slot whose kind isn't text, is read as JSON (`--port=8123` is a number)
([wrapp/syntax.md](wrapp/syntax.md#words-and-quoting)).

### Wrapp

The language a [`.wap` file](#wap-file) is written in: [statements](#statement),
one to a line, in the shape `keyword item* [= expression] [AS name] [body]`
([wrapp/overview.md](wrapp/overview.md)). wrappa is the tool and library
that reads it; Wrapp is what it reads.
