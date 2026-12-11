# Extension points

An **extension point** is a place where wrappa looks something up while
planning. A Wrappfile or a module can add to it with `REGISTER`. There are
eight extension points:

| Extension point | What's registered | Looked up by | Its handler is given |
| --- | --- | --- | --- |
| [`INSTRUCTION`](#register-instruction) | A custom instruction, used by its name | Its name, where an instruction is used | `${param.…}`, the `PARAM`s it declares |
| [`UNPACKER`](#register-unpacker) | A way to unpack archives of a format | An archive's name or first bytes, where something is unpacked | `${handler.source}`, `${handler.destination}` |
| [`PATH-SCHEME`](#register-path-scheme) | A kind of path, such as Windows', written `wine://C:\…` or in a short form (`C:\…`), what it means, and how to download one | Its name, or a short form's pattern, where a path is given | `${handler.action}`, `${handler.path}`, `${handler.url}`, `${handler.destination}` |
| [`EDITOR`](#register-editor) | A kind of change `EDIT` makes, by the options it takes | The options an `EDIT` is given | Its target, and its options (an executable handler only) |
| [`COMMAND-RUNNER`](#register-command-runner) | A way to run a command, rewriting it or running it itself | A pattern, or its handler's answer, for each `RUN`'s command | `${handler.command}`, `${handler.rest}`, and `${param.…}`, the options it declares |
| [`TOOL`](#register-tool) | A command a module offers outside any build, run as `wrappa module <module> <tool>` | Its name, where a module's tool is run | Its arguments and options (an executable handler only) |
| [`MOUNT-TYPE`](#register-mount-type) | A kind of [mount](../glossary.md#mount), placed for some steps by `RUN --mount` or `MOUNT` (a Wine drive) | Its name, after `type=`, where a mount is given | Its settings, and what's alive (an executable handler only) |
| [`WATCHABLE`](#register-watchable) | A kind of thing that can be watched (`LOG`, `PROCESS`, `NET::PORT-OPEN`), written with its arguments as a [watcher](../glossary.md#watcher) | Its keyword, where a watcher is written | A program only, for now ([extension-protocol.md § "Watching"](extension-protocol.md#watching)) |

wrappa's own support is registered the same way, before anything in a
Wrappfile:

- its instructions (`ADD`, `RUN`, …) for `INSTRUCTION`;
- the formats macOS unpacks itself for `UNPACKER`
  ([ADD](../wrappfile/instructions.md#add));
- `http` and `https` for `PATH-SCHEME`, which download a URL, and which
  registrations stack on ([Downloading](#downloading));
- `--ini` and `--plist` for `EDITOR`
  ([EDIT](../wrappfile/instructions.md#edit));
- nothing for `COMMAND-RUNNER`: without a runner, the shell runs a command
  as written;
- nothing for `TOOL`: wrappa's own commands are its CLI's;
- `store`, `bind` and `fetch` for `MOUNT-TYPE`
  ([RUN](../wrappfile/instructions.md#run));
- `LOG`, `FILE`, `GROWS`, `STALLED`, `PROCESS`, `SIGNAL`, `QUIET`,
  `STATE CHANGE`, `CONDITION` and `MANUAL TRIGGER` for `WATCHABLE`
  ([REGISTER WATCHABLE](#register-watchable)).

wrappa has two more path schemes of its own, which can't be replaced:
[`stage://`](../wrappfile/paths.md#stage), for a file in another stage, and
[`store://`](../wrappfile/paths.md#store), for one in a store.

```dockerfile
# modules/zstd.wrappfile
REGISTER UNPACKER --extension=.zst --extension=.tar.zst --magic=28b52ffd
  RUN --uses=zstd mkdir -p "${handler.destination}" && \
      zstd -dc "${handler.source}" | tar -x -C "${handler.destination}"
END
```

```dockerfile
# Wrappfile
USE ./modules/zstd.wrappfile

ADD --checksum=sha256:… --unpack https://example.com/data.tar.zst Resources/data/
```

> **Status: draft spec, nothing implemented yet.** Second Chance's path
> types (`wine:C:/…`), part of its set-aside module features
> ([second-chance-modules.md](../second-chance-modules.md)), come back here
> in a narrower form.

## REGISTER

```dockerfile
REGISTER <extension point> [<options>]… [--checksum=sha256:<hash>] <path>

REGISTER <extension point> [<options>]…
  <instructions>
END
```

- **`<extension point>` is a keyword**: `INSTRUCTION`, `UNPACKER`,
  `PATH-SCHEME`, `EDITOR`, `COMMAND-RUNNER`, `MOUNT-TYPE`, `TOOL` or `WATCHABLE`. It decides
  what the rest of the line means, as `CMD` does in Docker's
  `HEALTHCHECK CMD`. The set is wrappa's: a module can register for
  an extension point, but can't add one. `REGISTER KIND` registers no
  handler: it declares a kind
  ([wrappfile/types.md § "REGISTER KIND"](../wrappfile/types.md#register-kind)).
- **Its options are the extension point's own**: an instruction's name, an
  unpacker's matchers, a path scheme's name and patterns, an editor's
  options and default target, a command runner's pattern, a mount type's
  name, a tool's name, a watchable's keyword.
- **The handler is written in one of two ways**:
  - **a block**: the instructions in its body, planned where the handler is
    used, as if they were written there;
  - **a path, on one line**: a program, an
    [executable handler](executable-handlers.md), with `--checksum` pinning
    it. A handler of one instruction is a block of one line.
- **A path the build may not read fails the `REGISTER`'s line**, as any
  path outside the app that isn't allowed, pinned or in an input's path
  does ([executable-handlers.md § "Registering one"](executable-handlers.md#registering-one)).
  Its uses aren't reported again: they're listed as unchecked, as a
  handler that can't be asked leaves them.
- **Whether a `REGISTER` is one line or opens a block** is decided by its
  line alone: one that ends with a path is one line, and so is a
  `REGISTER PATH-SCHEME` or `REGISTER COMMAND-RUNNER` with `--to`, which is
  complete without a handler ([Resolving](#resolving)). Any other opens a
  block, which `END` closes. So a block never takes `--to`, and a scheme or
  runner that works declaratively has no handler. A one-line `REGISTER INSTRUCTION` or `REGISTER UNPACKER` always
  takes a path, and a `REGISTER EDITOR`, `REGISTER MOUNT-TYPE` or `REGISTER TOOL`
  is always one line.
- **A block's body takes what a stage's does**, except `STAGE`. A
  declaration in it keeps its own scope: one with inherited scope is made in
  the stage the handler is used in
  ([wrappfile/blocks-and-scope.md § "In a `REGISTER` block"](../wrappfile/blocks-and-scope.md#in-a-register-block)).
- **What the handler is given has lexical scope.** `${handler.…}` is
  available only in the body of an `UNPACKER`, `PATH-SCHEME` or
  `COMMAND-RUNNER` block, and
  `PARAM`s only in an `INSTRUCTION` or `COMMAND-RUNNER` block
  ([wrappfile/blocks-and-scope.md § "Lexical scope"](../wrappfile/blocks-and-scope.md#lexical-scope)).
  An executable handler gets the same values in its requests
  ([extension-protocol.md § "The actions"](extension-protocol.md#the-actions)).
- **Where a handler can be used** is build, launch or both: for a block,
  from what its body uses; for an executable handler, what it says when it's
  asked ([executable-handlers.md § "Where it can be used"](executable-handlers.md#where-it-can-be-used)).

### Which one is used

`REGISTER` has inherited scope, as almost every declaration does
([wrappfile/blocks-and-scope.md § "Inherited scope"](../wrappfile/blocks-and-scope.md#inherited-scope)):
it's made in the stage being built when it's reached, and inherited by every
stage built `FROM` that one. A top-level one is inherited by every stage.

- **An `INSTRUCTION`, `PATH-SCHEME`, `MOUNT-TYPE`, `TOOL` or `WATCHABLE`
  registers a name**, which lines use: `PATCH`, `wine://`,
  `type=wine::drive`, `wrappa module wine audit`, `NET::PORT-OPEN`, and an `EDITOR`
  the names of its options (`--registry`). So it's declared once in what a stage has. Registering
  a name the stage already has is an error, as declaring a `CONST` twice is.
  The exception is `http` and `https`, wrappa's own: registrations of them
  stack, as unpackers do, and the newest whose handler takes a URL is used,
  falling through to wrappa's own ([Downloading](#downloading)).
- **An `UNPACKER` or `COMMAND-RUNNER`, or a path scheme's short form,
  registers no name.**
  Nothing refers to it, so registering one with the same matchers as another
  is fine. They're
  tried **newest first**, and the first that matches is used:
  1. the stage's own, above the step, from the nearest up;
  2. then those of each stage up its `FROM` chain;
  3. then the top level's, the last written first, so of two modules
     `USE`d, the one written second wins;
  4. then wrappa's own.
- **Which registrations a step can use is decided while planning**: those
  above it, in the order above. One registered below a step never applies
  to it, even later in the same stage.
- **Which of those handles a step is decided when what it matches can be
  read.** A path is always known while planning. An archive is read while
  planning too when it's a file of the Mac's, an input's or another stage's,
  or a download already in the
  [download cache](../building/caching.md#the-download-cache). Otherwise
  it's read when the build fetches it, and the handler is chosen then. A
  file of the Mac's that only its checksum pins is read while planning
  (its first bytes, or by `match`) only once the checksum verifies; one
  that doesn't is left to the build, which fails it (clarified 2026-12-11).
- **The plan shows which handler handles each step**, or, where that's
  decided while building, `decided when built` and the candidates, newest
  first (`zstd:2, wrappa`). The build's output
  says which was used: `ADD … # unpacked by zstd:2`,
  `ADD … ftp://… # downloaded by ftp:3`, naming the file and line that
  registered it: a module's by the module's name and the line
  (`zstd:2`, for `modules/zstd.wrappfile`'s line 2), the Wrappfile's own by
  its file as the plan's `at` names it and the line (`Wrappfile:4`), and
  wrappa's own as `wrappa`. The plan's JSON names them the same way.
- **A handler's checks run when it's chosen.** One that needs a program the
  Mac doesn't have (`zstd`) fails the build only if it's the one chosen, not
  for being a candidate.
- **Chosen when built, an unpacker is chosen before its step starts**
  where the archive can be had then (fetched while looking for a layer,
  downloaded into the download cache by its checksum, a file of the Mac's,
  or another stage's), so `step-started` names it. An archive inside
  another, or one a registered scheme downloads, is read only as the step
  unpacks it, so the one chosen for it then isn't named there, but in `step-finished` (clarified 2026-12-11). A program
  chosen then is asked `describe` in the `build` phase, its `context` as the plan would have sent it, and may answer only
  execute steps, needing only `fs-access` and `network-access`, each
  checked as a plan checks it (a path allowed or pinned, a URL allowed as a
  request wrappa makes or pinned); anything else fails the step.
  (Clarified 2026-12-10.)

## REGISTER INSTRUCTION

```dockerfile
REGISTER INSTRUCTION <name>
  [PARAM <name> [--option] [--kind=<kind>] [--default=<value>]]…
  <instructions>
  [RETURN [--kind=<kind>] <handle, or a node that makes one>]
END

REGISTER INSTRUCTION [--checksum=sha256:<hash>] <name> <path>
```

Defines a custom instruction, used by its name like any other: made of the
instructions in its body, or implemented by an executable handler, a code
instruction. Its rules are with the other instructions
([wrappfile/instructions.md § "REGISTER INSTRUCTION"](../wrappfile/instructions.md#register-instruction))
and, for an executable handler, in
[executable-handlers.md § "Code instructions"](executable-handlers.md#code-instructions).

- **Its [signature](../glossary.md#signature)** (its options and
  arguments, their kinds, where it may be used, and what it returns; a code
  instruction says `build` and/or `launch`) is known without running the Wrappfile: a block's from its `PARAM`s
  and body, a code instruction's from its program's answer to `signature`
  ([executable-handlers.md § "Its signature"](executable-handlers.md#its-signature)).
  `lint`, `fmt`, the plan and generated reference pages read it.
- **It may return a handle**, which the line using it names with `AS`
  (`WINE::BUSY-SIGNAL --idle-after=10s AS installer-busy`): a block with its
  last node, `RETURN`, and a code instruction with its plan's answer
  ([extension-protocol.md § "The actions"](extension-protocol.md#the-actions)).

## REGISTER UNPACKER

```dockerfile
REGISTER UNPACKER [--extension=<suffix>]… [--magic=<hex>]…
  <instructions>
END

REGISTER UNPACKER [--extension=<suffix>]… [--magic=<hex>]… [--checksum=sha256:<hash>] <path>
```

A way to unpack archives that macOS can't, used wherever wrappa unpacks:
`ADD --unpack` ([ADD](../wrappfile/instructions.md#add)) and a `fetch` mount's
`unpack=true` ([RUN](../wrappfile/instructions.md#run)).

- **`--extension=<suffix>`** matches an archive whose file name ends with
  it, ignoring case: `.tar.zst`. The name is the one the source is written
  with, even when that's a link to a file named otherwise (clarified
  2026-12-11).
- **`--magic=<hex>`** matches an archive whose first bytes are these:
  `28b52ffd`.
- **A block needs at least one**, and matches an archive if any of them
  does. Each may be given more than once. An executable handler without
  either is asked whether each archive is its own
  ([executable-handlers.md § "Unpackers"](executable-handlers.md#unpackers)).
- **`${handler.source}`** is the archive, and **`${handler.destination}`**
  the folder to unpack all of it into. Both are paths in the tree, or in the
  step's temporary folder, so a block's `RUN` can use them as they are.
- **It always unpacks the whole archive.** For `--unpack=<path in archive>`,
  wrappa unpacks it into a temporary folder and takes the one file from
  there. An archive inside it is left as it is, for a further `--unpack`.
- **Unpacking nothing, or failing, fails the step**, naming the handler.
- **A `fetch` mount's archive** is unpacked into the step's temporary
  folder, and the mount placed from there. Its unpacker is chosen while
  planning, by the archive's name, or by its first bytes when it's in the
  download cache; in v1, one only the build could read is unpacked by
  wrappa's own (v1.x: chosen when built, as an `ADD`'s is). (Clarified
  2026-12-10.)
- **A block's steps are part of the step that unpacks**, not steps of their
  own: they share its temporary folder and what it's allowed to reach (an
  `ADD`'s source, a `fetch` mount's download), each `RUN` in them is held to
  its own options (`--uses`, `--network`), and no layer is kept between or
  after them. A failure among them fails that step.

## REGISTER PATH-SCHEME

```dockerfile
REGISTER PATH-SCHEME <name> [--short=<pattern>] --match=<pattern> --to=<path> [--separator=<character>]

REGISTER PATH-SCHEME <name> [--short=<pattern>]
  <instructions>
END

REGISTER PATH-SCHEME <name> [--short=<pattern>] [--checksum=sha256:<hash>] <path>
```

A kind of path that isn't wrappa's, such as Windows', written in full as
`<name>://<path>`, as a URL is, and optionally in a short form of its own.
A module for Wine registers one:

```dockerfile
# Part of a module for Wine
REGISTER PATH-SCHEME wine --short=^[A-Za-z]:[\\/] \
    --match=^[Cc]:\\ --to=SharedSupport/wine-prefix/drive_c/ --separator="\"
```

```dockerfile
ADD setup.exe "wine://C:\Program Files\Drift\setup.exe"   # the full form
ADD setup.exe "C:\Program Files\Drift\setup.exe"          # the short form: the same path
```

Each is planned as `SharedSupport/wine-prefix/drive_c/Program Files/Drift/setup.exe`,
and the plan shows the full form it came from.

Only `C:` resolves: a prefix's other drives aren't in the tree. `Z:` is the
Mac's `/`, which a path in the app must never reach. A module that adds
drives as it goes resolves with an executable handler instead, reading
which drives there are from a state
([extension-protocol.md § "A path scheme that resolves from a state"](extension-protocol.md#a-path-scheme-that-resolves-from-a-state)).

A scheme does up to two things with a path: **resolves** it, to what it
means, and **downloads** it, when it's read as a source. Each is below. It
doesn't run a program at one: a `RUN`'s command is a
[command runner's](#register-command-runner).

### Its name and forms

- **`<name>`** is letters, digits and `-`, at least two characters, so a
  drive letter (`C:`) is never read as one. `stage` and `store` are
  wrappa's, and can't be registered; `http` and `https` are wrappa's too, and registrations of
  them stack on wrappa's ([Downloading](#downloading)).
- **The full form is `<name>://` and the scheme's own path**, written as that
  kind of path is: `wine://C:\Program Files\Drift`. Unlike a URL's, it's
  never percent-encoded, and its separator is the scheme's own. A path with a
  space in it is quoted, as any word with a space is.
- **`--short=<pattern>`** is a regular expression, matched from the start:
  a path matching it, written with no scheme, is that scheme's short form.
  `C:\Program Files\Drift` is `wine://C:\Program Files\Drift`. A scheme with
  no `--short` is only written in full.
- **A scheme's name is global**, as a URL scheme is, not under the module's
  name: `USE wine` gives the importer `wine://`, not `wine::wine://`.
  `REGISTER PATH-SCHEME` declares that name, with inherited scope, so two
  registrations of one name in what a stage has are an error, whether a
  module's or the file's own.
- **Short forms declare no name.** Several schemes may claim the same short
  form, and the newest that matches wins
  ([Which one is used](#which-one-is-used)). An executable handler that
  resolves may answer that a path isn't its own, and the next is tried. The
  full form always says which is meant.

### Resolving

A path is resolved to **a path as if written where it was**, while planning,
so the plan shows what it means. That can be a path in the app, a file of
the Mac's, another scheme's path, which is resolved in turn, or the scheme's
own, to download. A chain of schemes that comes back to a path it has
already seen is an error, naming the chain.

**Declaratively**, with `--match` and `--to`:

- **`--match=<pattern>`** is a regular expression the scheme's path must
  match from its start. One that doesn't fails the plan, naming the scheme.
- **`--to=<path>`** replaces what it matched. `$1` to `$9` in what it
  reaches are what the pattern's groups captured, so one registration can
  map several roots:
  `--match=^([A-Z]):\\ --to=Resources/dosbox/drives/$$1/ --separator="\"`
  makes `dosbox://D:\GAME` `Resources/dosbox/drives/D/GAME`. A `$` and digit
  naming no group is an error when the `REGISTER` is checked.
  - **The Wrappfile's own `$` rules come first**, as on any line
    ([wrappfile/syntax.md](../wrappfile/syntax.md)): `${…}` is substituted
    and `$$` becomes `$`, so a capture is written `$$1`, and a regular
    expression's `$` (its end) `$$`. A `$` followed by anything but `{` or
    `$` is an error, as it is everywhere outside a raw command.
- **`--separator=<character>`** is the path's own separator, replaced by `/`
  in what follows the match. Without it, the path's separator is `/`. A
  regular expression can't capture each segment of a path to rejoin them, as
  a repeated group keeps only its last match, so the separator is given
  instead. It's not only Windows': a classic Mac OS path
  (`Drift HD:Games:drift`) is `--separator=":"`.
- **`--to` decides where the scheme can be written.** One that gives a path
  with no scheme gives a path in the app, so the scheme is taken where a
  path in the app is; one that gives another scheme's path is taken where
  that scheme is:

  ```dockerfile
  REGISTER PATH-SCHEME gog --match=^(\d+)/(.*)$$ --to=https://cdn.gog.example/$$1/$$2
  ADD --checksum=sha256:… gog://1207658924/setup.exe tmp/   # downloaded by wrappa's https
  ```

- **A path in the app it resolves to is checked as any is**: one reaching
  outside the app, through `..` or a symbolic link, is an error.

**By an executable handler**, when the scheme has no `--match` and `--to`:
it's asked to resolve each path, told how it's used, and can read the
states as they stand
([executable-handlers.md § "Path schemes"](executable-handlers.md#path-schemes)).
A block can't resolve, so a scheme with a block handler resolves each path
to itself, and only downloads.

### Where a path can have a scheme

Where a scheme's full and short forms may be written is with the rest of
what a Wrappfile's paths mean, in
[wrappfile/paths.md § "Where a path can have a scheme"](../wrappfile/paths.md#where-a-path-can-have-a-scheme).

### Downloading

A path that resolves to its own scheme is the scheme's to download. It's
only read, never written, so it's only taken where something is read from.

```dockerfile
REGISTER PATH-SCHEME ftp
  RUN --uses=curl --network=default curl -fsS -o "${handler.destination}" "${handler.url}"
END

ADD --checksum=sha256:… ftp://files.example.com/drift/patch.zip Resources/
```

- **A block handler downloads every path in its scheme**, given
  `${handler.action}` `download`, `${handler.path}` (the scheme's own path,
  `files.example.com/drift/patch.zip`), `${handler.url}` (the path in full,
  `ftp://files.example.com/drift/patch.zip`), and `${handler.destination}`,
  a path in the step's temporary folder to write the file or folder to. Its
  steps are part of the step that reads the path, as an unpacker's are
  ([REGISTER UNPACKER](#register-unpacker)): they share its temporary folder
  and grants, and keep no layer. Unlike an unpacker's, they're given no
  tree, as no download is: they run in a tree of their own, empty, and a
  step that leaves something there fails the step, so whether the file came
  from the download cache never changes the step's tree (clarified
  2026-12-11;
  [extension-protocol.md § "Resolving"](extension-protocol.md#resolving)).
- **An executable handler downloads the paths it resolves to its own
  scheme**, saying when it resolves them what it will reach and call
  ([executable-handlers.md § "Path schemes"](executable-handlers.md#path-schemes)).
- **What's downloaded is then wrappa's**, as for an `https://` URL: checked
  against `ADD`'s `--checksum` or a `fetch` mount's `sha256=`, kept in the
  [download cache](../building/caching.md#the-download-cache) when it's
  pinned, and unpacked if asked. It's named by its path's last segment, as
  a URL's download is (`patch.zip`). A folder is checked by its folder
  checksum, as `ADD` checks one, and never kept in the download cache,
  which holds files: it's downloaded again each time (clarified
  2026-12-10).
- **A handler that fails to download, or writes a file that doesn't match
  the checksum, fails the download as a server would**: `download-failed`,
  with the scheme's path as the failure's `url` and the handler's error as
  its `reason` ([swift-api.md § "Errors"](../swift-api.md#errors)). A
  `--mirror` is tried after it, as for a URL, each mirror by the
  registration that takes it. (Clarified 2026-12-10.)
- **One no checksum pins is got only as its step runs**, by its handler, so
  its step's [layer key](../glossary.md#layer-key) isn't known before: no
  layer is restored for it or the steps after it in its stage, and none kept
  (clarified 2026-12-10;
  [building/layers.md § "What a source adds to a key"](../building/layers.md#what-a-source-adds-to-a-key)).
- **A code instruction's declared download** in a scheme is downloaded by
  the scheme's program, at build or launch; one only a block scheme
  downloads is an error when planned (`wrong-kind`), as a block's steps
  can't run as part of a handler's work (clarified 2026-12-10).
- **`http` and `https` are wrappa's own**, and registrations of them stack
  on wrappa's: the newest is asked first, as for unpackers, and an
  executable handler may answer that a URL isn't its own, passing it to the
  next, down to wrappa's ([Which one is used](#which-one-is-used)). One
  registers for a download that needs signing in, say, to one site. The
  plan names the registration that downloads a path (`https:4`); one
  wrappa's own downloads names none.
- **Where the request goes is held to the isolation rules**: a download is
  a request wrappa makes, and must be allowed or pinned
  ([isolation.md § "Requests wrappa makes"](../isolation.md#requests-wrappa-makes)).

## The `stage` and `store` schemes

`stage://<stage>/<path>`, a file or folder in another stage's tree, and
`store://<store>/<path>`, one in a store, are wrappa's own, and can't be
registered or replaced. They're specified with wrappa's other schemes, in
[wrappfile/paths.md § "`stage://`"](../wrappfile/paths.md#stage) and
[§ "`store://`"](../wrappfile/paths.md#store).

## REGISTER EDITOR

```dockerfile
REGISTER EDITOR --option=<name>… [--default-target=<path>] [--checksum=sha256:<hash>] <path>
```

A kind of change [`EDIT`](../wrappfile/instructions.md#edit) makes to a
file or folder, beside wrappa's own `--ini` and `--plist`. A module that
knows a format registers one, so a Wrappfile changes it with `EDIT` rather
than an instruction of the module's own:

```dockerfile
# Part of the wine module
REGISTER EDITOR --option=registry --option=registry-remove --option=registry-import \
    --default-target=${const.prefix} ./Handlers/
```

```dockerfile
EDIT --registry="HKCU\Software\Wine\AppDefaults\Game.exe\DllOverrides\comdlg32=native,builtin"
```

- **`--option=<name>`**, as many as it takes, are the options it's
  chosen by: an `EDIT` given `--registry` is the wine editor's. Each
  name is registered, as an instruction's is
  ([Which one is used](#which-one-is-used)), so one another editor in the
  stage already has, or one of `EDIT`'s own (`--create`), is an error. An
  `EDIT` given options of two editors is an error, as `--ini` and `--plist`
  together are (`two-editors`).
  Its names aren't namespaced through a module, as a command runner's
  options aren't, so a module's editor and the importing file's registering
  one name collide too. Each is `declared-twice`, at the registration that
  comes second; `EDIT`'s own and wrappa's editors' (`--create`, `--ini`,
  `--keys-must-exist`, `--plist`) are registered before anything. An
  `EDIT` of an option no editor in the stage takes, one registered below
  it included, is `unknown-option` (clarified 2026-12-11).
- **What follows an option's `=` is the editor's to read**, in its own
  syntax, so a format whose names hold a `.` or `=` isn't held to
  `--ini`'s rules. An option may be given more than once; the editor gets
  them in the order written.
- **`--default-target=<path>`** is what an `EDIT` with no target changes:
  a path in the app, read where the editor is registered (`${const.…}`
  there is the module's). Without it, an `EDIT` of its options must name a
  target, or the plan fails (`wrong-argument-count`, as for `--ini`). The
  plan shows a default target as the `EDIT`'s argument, as if it had been
  written (clarified 2026-12-11).
- **In a `LAUNCH` block**, an `EDIT` of a registered editor keeps
  `EDIT`'s rules for a target it names: one known when planned fails the
  plan, and one known only when reached must be in one of the launch's
  stores, checked before its editor's work is sent
  ([wrappfile/instructions.md § "EDIT"](../wrappfile/instructions.md#edit)).
  One with no target is given the editor's default target all the same, a
  path in the app as registered, which `launch-writes-app` doesn't apply
  to: the editor, told the use is in a launch, places the change outside
  the app where its module says (a Wine prefix in the image the launch
  attached), or refuses the use (clarified 2026-12-11).
- **It's an executable handler**, asked for the steps that make the change
  as an unpacker is, given the target, its options, whether `--create` was
  given, and what's alive beside the step, so it can make the change
  through a process that holds the target
  ([executable-handlers.md § "Editors"](executable-handlers.md#editors)).
  Its steps are part of the `EDIT`'s step, as an unpacker's are of the step
  that unpacks.

Not decided yet: a block form, which would need a `PARAM` that can be given
more than once.

## REGISTER COMMAND-RUNNER

```dockerfile
REGISTER COMMAND-RUNNER --match=<pattern> --to=<command>

REGISTER COMMAND-RUNNER --match=<pattern>
  [PARAM <name> --option [--kind=<kind>] [--default=<value>]]…
  <instructions>
END

REGISTER COMMAND-RUNNER [--match=<pattern>] [--checksum=sha256:<hash>] <path>
```

A way to run a command the shell can't run as written. A module that
bundles a program registers one, so a Wrappfile writes the program's name
and the module says where it is:

```dockerfile
# Part of a module for a bundled Python
REGISTER COMMAND-RUNNER --match=^python3\b --to=Resources/python/bin/python3
```

```dockerfile
RUN python3 tools/convert.py data.ini   # runs Resources/python/bin/python3 tools/convert.py data.ini
```

- **Every `RUN`'s command is asked about**, the whole of it, after `${…}`
  is substituted: in a stage, in a `LAUNCH` block, in a handler's block, a
  call an executable handler makes, and a `START`'s. wrappa
  never splits a command into words to ask. `LAUNCH <program>` isn't
  asked: a program a runner should start is started by a `LAUNCH` block's
  `RUN`.
- **Runners are asked newest first**, as unpackers are
  ([Which one is used](#which-one-is-used)), and the first that takes the
  command is used. With none, the shell runs it as written.
- **A runner answers in one of three ways**: the command isn't its own, and
  the next is asked; a **rewritten command**, run instead by the same `RUN`
  with the same options, and asked about again from the newest runner; or
  that it **handles the command itself**, and its steps take the `RUN`'s
  place. A chain of rewrites that comes back to a command it has already
  seen is an error, naming the chain.
- **It's asked while planning**, so the plan shows what runs:
  `RUN python3 … # rewritten by python:3`, `RUN wine … # run by wine:2`,
  naming the file and line that registered it. In a `LAUNCH` block, a
  command reading a value only the launch knows is asked about with that
  value as written (`${state.exe}`), and a rewrite keeps it so, filled in
  when the app reaches the step.
- **The program wrappa allows** is the first word of the command that runs,
  after any rewrite ([isolation.md § "Programs a step uses"](../isolation.md#programs-a-step-uses)).

### Its forms

- **Declaratively, with `--match` and `--to`**: `--match` is a regular
  expression the command must match from its start, and `--to` replaces
  what it matched, the rest of the command kept as written. `$1` to `$9`
  in what `--to` reaches are the groups `--match` captured, and the
  Wrappfile's own `$` rules come first, as for a path scheme's `--to`
  ([Resolving](#resolving)): `$$` is a literal `$`, wherever a word is read,
  so a capture is written `$$1`, and a regular expression's `$` (its end)
  `$$`, in `--match` as in `--to`.
  A command that doesn't match isn't its own. In a `LAUNCH` block, a
  `--match` that reaches into a value only the launch knows can't say what
  it matches, and fails the plan (`known-when-reached`); one that matches
  only the text before it rewrites that text, the value kept.
- **A block, with `--match`**, handles the commands its `--match` matches
  itself. It's given **`${handler.command}`**, the whole command, and
  **`${handler.rest}`**, what follows the match. Its steps take the
  `RUN`'s place, as a custom instruction's body does, each planned as if
  written there, under the `RUN`'s node, and run in turn as part of the
  `RUN`'s step, so they're kept and restored as one layer (clarified
  2026-12-10). The `RUN`'s options apply to them: its mounts are in place
  for all of them, and its `--uses` and `--network` are added to each
  `RUN`'s and `START`'s own (a `--network` only where it gives none). What
  they reach is the `RUN`'s step's: a stage one adds or mounts from is
  built before it, and a store one reaches is reached by the step, as an
  executable runner's steps' and their calls' are (clarified 2026-12-11).
  A block can't run a `START`'s command, or one run as a process, as only an
  executable handler says which program it started: it fails the plan
  (`not-one-process-step`).
- **An executable handler** with `--match` is asked only about the commands
  it matches; without one, about every command. It answers in any of the
  three ways, and, for a command it handles itself, is then asked for its
  steps, as a code instruction is, and given the `RUN`'s options, its own
  among them
  ([executable-handlers.md § "Command runners"](executable-handlers.md#command-runners)).
  Its steps run as part of the `RUN`'s step, one layer, as a block's do,
  with the `RUN`'s mounts in place for all of them; what they may reach is
  what they say they need, not the `RUN`'s `--uses` or `--network`, which
  it's given to read (clarified 2026-12-11).
- **A Windows program is an executable handler's to run.** A shell reads
  `\` in a command, so `RUN wine C:\setup.exe` reaches Wine as
  `C:setup.exe`; a runner for `wine` reads the command its own way and
  quotes what it hands on.
- **A `START`'s command, or that of a `RUN` given a signal that takes its
  process (`--monitor-process`, `--fail-when`, `--done-when`), a runner
  handles itself** is a process its handler runs, which says which program it
  started, and, for a `START`, can say when it's ready and how to stop it
  ([executable-handlers.md § "As a process"](executable-handlers.md#as-a-process)).

### Its options

A runner that runs a command itself can take options of its own, given on
the `RUN` or `START` beside `RUN`'s own, not namespaced, as a custom
instruction's are:

```dockerfile
# Part of the wine module: its program declares --display-mode and the rest
REGISTER COMMAND-RUNNER ./Handlers/

# A block runner declares its own
REGISTER COMMAND-RUNNER --match=^dosbox\b
  PARAM machine --option --default=svga_s3
  …
END
```

```dockerfile
USE wine
RUN --display-mode=640x480 --network=default wine C:\setup\setup.exe /s
```

- **A block declares them with `PARAM … --option`**, read as
  `${param.<name>}` ([wrappfile/instructions.md § "PARAM"](../wrappfile/instructions.md#param)).
  Every one is an option: the command is its only argument. An executable
  handler is given them with the `RUN`'s own and checks them, as a code
  instruction checks its options
  ([executable-handlers.md § "Command runners"](executable-handlers.md#command-runners)).
- **They go to the runner that runs the command itself.** A runner that
  rewrites the command passes them on with it, and a declarative runner
  (`--match` and `--to`) only rewrites, so it has none.
- **An option neither `RUN` nor that runner takes fails the plan**, and
  `lint`, naming the runner. So does one given to a command no runner runs
  itself. Which runner runs a command is decided while planning, so this
  is always checked before anything runs.
- **Each is one word before the command**, `--<name>` or
  `--<name>=<value>`, never a value as the next word, so wrappa can tell
  where the command starts before it knows which runner takes it.
- **A runner can't declare an option `RUN` or `START` has**
  (`--network`, `--uses`, `--mount`, `--monitor-process`, `--ready-when`,
  `--fail-when`, `--done-when`, `--timeout`),
  and registering one that does is an error. So an option `RUN` gains in a
  later wrappa makes a runner declaring it an error until its module
  renames it, rather than meaning one thing on one line and another on the
  next. An executable handler is given `RUN`'s own options and may read
  them, but can't refuse or redefine one.

## REGISTER MOUNT-TYPE

```dockerfile
REGISTER MOUNT-TYPE <name> [--checksum=sha256:<hash>] <path>
```

A kind of [mount](../glossary.md#mount), beside wrappa's own `store`,
`bind` and `fetch`: something a module places for some steps, given by a
`RUN`'s `--mount` or a `MOUNT` as any mount is, so it has a mount's
lifetime, handle, place in the plan and in each step's key, with nothing
written for it:

```dockerfile
# Part of the wine module
REGISTER MOUNT-TYPE drive ./Handlers/
```

```dockerfile
USE wine
RUN --mount=type=wine::drive,letter=d,cdrom,source=${input.disc-1} \
    wine "D:\setup.exe" /s
```

- **`<name>` registers a name**, as an `INSTRUCTION` does
  ([Which one is used](#which-one-is-used)), written after `type=`
  through the module's namespace (`type=wine::drive`). wrappa's own types
  are registered before anything, and can't be replaced.
  A file's own type, and a module's within the module, is written bare
  (`type=drive`). Registering `store`, `bind` or `fetch`, or a name the
  stage has already, is `declared-twice`; a `type=` naming no type
  registered where the mount is written is `wrong-kind`, as a type that's
  no mount type is (clarified 2026-12-11).
- **Its settings are its own**, given by its handler's signature, a schema
  for each, as a code instruction's options are, so `lint` checks a
  mount's settings before anything runs. `type=` is wrappa's. Written as a
  word, a setting given more than once is a list, and one given bare is
  `true`; written as an object, each is a field
  ([wrappfile/instructions.md § "RUN"](../wrappfile/instructions.md#run)).
  `rebuild-on-contents-change` is wrappa's too, and can't be one of a
  type's settings: given on a mount of a type whose source is a store, it
  says whether the store's contents are in the step's key, as on a `store`
  mount
  ([wrappfile/stores.md](../wrappfile/stores.md)).
  (Clarified 2026-12-11.) A setting the signature doesn't have is
  `unknown-option`, one of another kind `wrong-kind`, and a required one
  left out `missing-option`, each naming the type; a setting whose schema
  is a list is one even when given once. A signature declaring `type` or
  `rebuild-on-contents-change` as a setting fails the `REGISTER` line
  (`reserved-option`), as a runner declaring one of `RUN`'s options does.
  `rebuild-on-contents-change` applies to each setting whose value is a
  `store://` path; on a mount with none it's `rebuild-without-store`.
  A setting of a path's kind is resolved as any path is (a
  `host-relative-path` for something read, `store://` included); one of
  kind `text` is handed over as written, for a path the type reads its own
  way (a Windows path, which the wine module's types resolve against the
  prefix when the mount is placed).
- **It's an executable handler**, asked for its signature, then, for each
  mount of it, for the steps that place it and those that remove it, what
  they need, and where they write
  ([executable-handlers.md § "Mount types"](executable-handlers.md#mount-types)).
  Its remove steps run whatever happens, as any mount's removal does.
- **wrappa's rules hold on what it does**: what it reads outside the tree
  is its needs, allowed by the rules a `bind` mount's source is
  ([isolation.md § "Paths outside the app"](../isolation.md#paths-outside-the-app)),
  and a kept store only at launch
  ([wrappfile/stores.md](../wrappfile/stores.md)). Two mounts writing the
  same path collide, which fails the plan: a type says where it writes,
  its `target=` or what it writes instead (a drive's link, and its entry
  in the registry).
  (Clarified 2026-12-11.) Two mounts collide when both are in place at
  once (two `--mount`s of one `RUN`, a `MOUNT` in place beside a `RUN`'s
  `--mount` or another `MOUNT`) and a path one writes is the same as one
  the other writes, or inside it. What a type writes is its `writes`;
  what wrappa's own write is their `target`. It's `mounts-collide`, at
  the line that places the second; two mounts one after the other never
  collide.
- **A setting named `target`, if a type has one, is its target**: at
  build, one that already exists fails the step, naming it, as any
  mount's does, unless the type replaces its target (below). wrappa knows
  no other setting's meaning (clarified 2026-12-11).
- **A type may replace its target**, saying so in its signature. Its
  target may then exist, unlike any other mount's: as the mount is placed,
  the handler asks wrappa to set the target aside, and wrappa puts it back
  when the mount is removed, whatever happens: at launch, a crash included,
  as what's set aside is recorded in its store first, and the next launch
  puts back what a launch that crashed left
  ([extension-protocol.md § "`set-aside`: moving a target's contents aside"](extension-protocol.md#set-aside-moving-a-targets-contents-aside);
  clarified 2026-12-11). Putting back after a crash runs none of the
  type's `remove` steps, as the handling that placed the mount ended with
  the crash: what is in place of the target is removed (never crossing
  onto another volume) and what was set aside renamed back, so anything
  those steps would have saved from the crashed launch (changes written
  through the mount, copied back to where they're kept) is lost
  (clarified 2026-12-11). It's the one exception to "a
  mount never hides a file"
  ([wrappfile/instructions.md § "RUN"](../wrappfile/instructions.md#run)),
  for a type that replaces a folder (a link to a store in place of the
  folder a program writes to).
- **It's told what's alive**, when it's planned and when it's placed, as
  an editor is, so a type that changes what a running process holds (Wine's
  registry) can refuse, or make the change through that process.
- **Where it can be used** is its handler's to say
  ([executable-handlers.md § "Where it can be used"](executable-handlers.md#where-it-can-be-used)),
  its signature's `used-in`: a mount of it anywhere else fails `lint` and
  the plan (`wrong-context`), naming the chain that reached it (clarified
  2026-12-11).
  A type used in a launch has its target outside the app, as a launch never
  changes the signed app: in a disk image the launch attached, say
  ([wrappfile/instructions.md § "The block form"](../wrappfile/instructions.md#the-block-form)).
  A `target` setting that's a path in the app by its kind
  (`wrappa:wrapp-relative-path`) fails the plan (`launch-writes-app`);
  one that resolves inside the app bundle when the launch reaches it, as
  an absolute path, fails its step before its place steps run. A target
  that isn't an absolute path (a `store://` path, or text the type reads
  its own way) isn't checked (clarified 2026-12-11).

Not decided yet: a block form, with one body that places a mount and one
that removes it.

## REGISTER TOOL

```dockerfile
REGISTER TOOL <name> [--checksum=sha256:<hash>] <path>
```

A command a module offers outside any build, which a person runs with
`wrappa module <module> <name>` ([cli.md § "wrappa module"](../cli.md#wrappa-module)),
and a caller from the [Swift API](../swift-api.md#modules-tools): a
module's own way to look at, or tidy, what its apps leave on a Mac.

```dockerfile
# Part of the wine module
REGISTER TOOL audit ./Handlers/
REGISTER TOOL shadows ./Handlers/
```

```text
wrappa module wine audit ~/Applications/Drift.app
wrappa module ./modules/platform.wrappfile --account=alice sign-out
```

- **It's registered at a file's top level**, as a tool belongs to the
  module, not to a stage or a build: a module's, or a Wrappfile's own, as
  any file can be given to `wrappa module`. One registered anywhere else
  (a stage, a block) fails `lint`. Listing a module's tools needs none of its params; running one
  is given them before the tool's name, as `USE` gives them. `<name>` is registered as an instruction's is, in any case (`audit` and `AUDIT` are one tool, and `wrappa module wine AUDIT` finds it; clarified 2026-12-11), but read only
  after `wrappa module` and the module, so it can never clash with a
  command of wrappa's, or another module's tool.
- **It has a signature**, asked of its handler as a code instruction's
  is: the arguments and options it takes and the value it returns, each a
  schema ([wrappfile/types.md](../wrappfile/types.md)). So the CLI parses
  its command line from it, refusing what doesn't match before the tool
  runs, and prints the value it returns
  ([extension-protocol.md § "Tools"](extension-protocol.md#tools)).
- **It's an executable handler only**, as it runs outside any build, with
  no tree for a block's instructions.
- **It runs unsandboxed, as a launch does**
  ([isolation.md § "Tools"](../isolation.md#tools)): it's run by a person,
  or a caller, on purpose. It finds an app's stores as the launcher does
  ([wrappfile/stores.md § "Where each lives"](../wrappfile/stores.md#where-each-lives)),
  and takes a store's lock itself before it changes the store, as anything
  that uses a store must
  ([wrappfile/stores.md § "How a lock is held"](../wrappfile/stores.md#how-a-lock-is-held)).

## REGISTER WATCHABLE

```dockerfile
REGISTER WATCHABLE <keyword> [--checksum=sha256:<hash>] <path>
```

A [watchable](../glossary.md#watchable): a kind of thing that can be
watched, beside wrappa's own. Written with its
arguments, it's a [watcher](../glossary.md#watcher): after an `ON`, or as a
`SIGNAL`'s one line `ON`, so the same watcher is written the same way after
either
([wrappfile/states-and-signals.md](../wrappfile/states-and-signals.md)).
Its handler is what wrappa runs to make a watcher work: while its signal is
[armed](../glossary.md#armed), it looks, and each thing it finds is a
[trigger](../glossary.md#trigger).

```dockerfile
# Part of a module for networking
REGISTER WATCHABLE PORT-OPEN tools/port-open

# Wrappfile
USE ./modules/net.wrappfile
SIGNAL server-up ON NET::PORT-OPEN 8123
START --ready-when=server-up Resources/server/run --port=8123 AS server
```

- **`<keyword>` registers a name**, as an `INSTRUCTION` does
  ([Which one is used](#which-one-is-used)): declared once in what a stage
  has, a module's read through its name (`NET::PORT-OPEN`). It's written in
  upper case by convention, and case means nothing.
- **wrappa's own watchables are registered before anything** in a
  Wrappfile, as its instructions are, and can't be replaced: `LOG`, `FILE`,
  `GROWS` and `STALLED` (something written, appearing, growing, or not
  growing), `PROCESS` (a process starting, ending, or opening a window),
  `SIGNAL` (a named signal's triggers), `QUIET` (none of several named
  signals triggering for a while,
  [wrappfile/states-and-signals.md § "`QUIET`: nothing for a while"](../wrappfile/states-and-signals.md#quiet-nothing-for-a-while)),
  `STATE CHANGE` (a state changing),
  `CONDITION` (an expression becoming true) and `MANUAL TRIGGER` (a signal
  only `TRIGGER` triggers). `BUILD` is reserved too, for
  [`ON BUILD END`](../wrappfile/instructions.md#on-build-end), which isn't
  a watcher.
- **A watcher's arguments and fields** are its watchable's to give, in the
  [schema language](../wrappfile/types.md), so `lint` checks a watcher's
  arguments and every `${signal.<name>.<field>}` read of its data before
  anything runs.
  (Clarified 2026-12-11.) A registered watcher takes arguments only, as its
  signature gives no options: an option on it other than `ON`'s own
  (`--when`, `--latest`) is `unknown-option`, too few or too many arguments
  `wrong-argument-count`, and one of another kind `wrong-kind`. Its data's
  fields are its signature's `fields`, so a read of any other is
  `unknown-field`, and the plan's `signals` give them as the signal's
  `schema`. A file's own watchable is written bare (`ON PORT-OPEN 8123`),
  and a keyword naming none in the stage is `unknown-instruction`.
  Registering one of wrappa's own keywords (`BUILD` included), or one the
  stage has already, is `declared-twice`.
- **What its watching needs**, its signature's `needs`
  ([extension-protocol.md § "What it needs"](extension-protocol.md#what-it-needs)),
  is checked when the build is planned, at each watcher of it the plan
  reaches (its `SIGNAL`'s or `ON`'s line), as an execute step's are: a
  path the build may not read is `path-not-allowed`, a URL it may not
  request `request-not-allowed`. In a build, its `watch` runs in the
  sandbox those needs make, and nothing else (clarified 2026-12-11).

- **Its handler is a program**, asked for its signature, then to watch for
  as long as a signal it's the watcher of is armed, sending a trigger for
  each thing it finds
  ([extension-protocol.md § "Watching"](extension-protocol.md#watching)).

Not decided yet: whether its handler may also be a block, a watchable made
of other watchers.
