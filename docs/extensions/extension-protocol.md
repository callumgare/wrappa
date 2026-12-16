# The extension protocol

How wrappa and an [executable handler](executable-handlers.md) talk: the
messages each sends, in what order, and how what a handler says it needs
becomes what its sandbox allows. It's the contract a handler's author
implements, in any language; `WrappaExtensionKit` implements it for Swift
([executable-handlers.md § "WrappaExtensionKit"](executable-handlers.md#wrappaextensionkit)).

The protocol is `wrappa-extension/1`: a change to it is a new version,
offered in `hello`.

## Messages

JSON, one message a line, UTF-8, on a file descriptor of the protocol's
own, both ways: descriptor 3, a socket, its number also given in the
environment variable `WRAPPA_PROTOCOL_FD`. Standard output and standard
error are its log, kept with the step's output, and, for a use run as a
process, are the process's `stdout` and `stderr`, and so its `output`, as a
`RUN`'s output is. Standard input is empty.

- **While it works** (an execute step), each line it writes is one of the
  step's `output` events, its `stream` `stdout` or `stderr` as it wrote it
  ([wrapp/states-and-signals.md § "The builder's events"](../wrapp/states-and-signals.md#the-builders-events)),
  and among the step's last lines a failure shows; at launch, it's the
  launch's log, as a `RUN`'s output is.

- **While it's only asked** (`signature`, `describe`, `match`, `resolve`),
  there's no step to keep its log with: what it writes goes to wrappa's
  log, in the `handlers` category
  ([swift-api.md § "Configuring"](../swift-api.md#configuring)), and a
  request it fails, or doesn't answer, is reported with the last 20 lines
  it wrote. A `hello` it doesn't answer counts as a request unanswered.
- **wrappa reads what it writes until it exits**: what's already written
  when it exits is read, and then wrappa stops, though a program it started
  may still hold the pipes open.

- **Why not standard output**: a program the handler starts inherits it, so
  a tool printing a line (`cabextract` naming each file) would reach wrappa
  as a message it doesn't understand, and fail the step. A child inherits
  descriptor 3 too, but a program doesn't write to it unless told to.
- **A handler should close it in what it starts**, as WrappaExtensionKit
  does, though wrappa doesn't rely on that: a script starts a program with
  `3>&-`, and a handler's end is its exit, not the descriptor closing,
  which a program it started may hold open.

Every message is an object with a `type`.

| `type` | From | Fields |
| --- | --- | --- |
| `hello` | wrappa, first | `protocols`: the versions wrappa speaks, best first |
| `hello` | the handler, in reply | `protocol`: the one it chose; optionally `revision` and `serves` |
| `request` | wrappa | `id`, `provider`, `action`, `phase`, `name` for a registration with one, then the action's own properties |
| `response` | the handler | `id`, then the action's own properties; or `error` |
| `request` | the handler, while it handles `execute`, `download` or `watch` | `id`, `action` (`call`, `download`, `started`, `ready`, or `trigger` while it watches or does a code instruction's work), then the action's own properties |
| `response` | wrappa | `id`, then the action's own properties; or `error` |

### The handshake

```json
→ { "type": "hello", "protocols": ["wrappa-extension/2", "wrappa-extension/1"] }
← { "type": "hello", "protocol": "wrappa-extension/1" }
```

- **wrappa offers every version it speaks, best first; the handler picks
  one.** A handler can support several versions and answer with the best it
  shares, so an older handler keeps working with a newer wrappa, and a newer
  one can still serve an older wrappa.
- **One it can't speak** is answered with `{ "type": "hello", "error": "…"
  }`, and the plan fails, showing it.
- **It comes once a process**, before its first request, and everything
  after it is in the chosen version.
- **`revision`**, optionally, is the handler's own revision of its code, any
  text (`"1.4.2"`, a commit, a hash of its sources). wrappa uses it only to
  match a caller's in-process types to the program
  ([swift-api.md § "In-process handlers"](../swift-api.md#in-process-handlers)),
  and a handler that never runs in-process leaves it out.
- **`serves`**, optionally, lists the WrappaExtensionKit types the program
  serves, each `{ "provider", "name"?, "type" }`: its provider, the name
  it answers (left out when it answers whatever name it's registered
  under, or its provider's registrations have none) and its identity, the
  type's fully qualified Swift name (`String(reflecting:)`, such as
  `FontKit.InstallFonts`). The kit fills it in, listing of two types with
  one name (in any case) only the first, the one that answers it; an
  entry whose `name` isn't text is ignored. A private or local type's
  name holds an address that differs between programs, so it never
  matches and such a type is never answered for in-process. wrappa uses it only for
  in-process types, alongside `revision`, so a program that leaves it out
  (one not built on the kit) is never answered for in-process (clarified
  2026-12-11).

  ```json
  ← { "type": "hello", "protocol": "wrappa-extension/1", "revision": "1.4.2",
      "serves": [{ "provider": "instruction", "name": "INSTALL-FONTS", "type": "FontKit.InstallFonts" },
                 { "provider": "command-runner", "type": "FontKit.FontRunner" }] }
  ```

### Requests and responses

```json
→ { "type": "request", "id": "r1", "provider": "path-scheme", "action": "resolve", "phase": "plan", "name": "wine",
    "path": "wine://D:\\patch.exe", "use": "app", "context": { … } }
← { "type": "response", "id": "r1", "path": "SharedSupport/patches/patch.exe" }
```

- **`provider`** is the extension point the request is for (`instruction`,
  `unpacker`, `path-scheme`, `editor`, `command-runner`, `mount-type`, `tool`, `watchable`), **`action`** what's asked of it, and
  **`phase`** when it's asked: `lint`, `plan`, `build`, `launch`, or `tool`
  for a tool run outside any build. Each
  provider has its own actions ([The actions](#the-actions)).
- **`name`** is the name the handler was registered under, in every
  request to a registration that has one: an instruction's and a
  watchable's keyword, in upper case and without the namespace an importer
  reads it through (`INSTALL-FONTS`, `DRIVE` for `WINE::DRIVE`,
  `PORT-OPEN`), and a path scheme's, mount type's and tool's name as its
  `REGISTER` writes it (`wine`, `drive`, `audit`). An unpacker, an editor
  and a command runner register no name
  ([extension-points.md § "Which one is used"](extension-points.md#which-one-is-used)),
  and their requests have none. So one program can serve several
  registrations, telling them apart by `provider` and `name`: the wine
  module's `./Handlers/` is two tools, an editor and mount types, among
  others (clarified 2026-12-11). A
  program asked for a name it doesn't serve answers with an `error`, and
  the registration fails where it's first asked.
- **An action's properties sit beside them**, at the top level: `type`,
  `id`, `provider`, `action`, `phase` and, for a registration with a name,
  `name` are the only reserved names. (An unpacker's `match` has a `name`
  of its own, the archive's, as an unpacker has none.)
- **`id`** pairs a response with its request. It's text, and each side
  picks the ids of its own requests; a response always answers the other
  side's.
- **`error`** in a response refuses or fails the request, its text shown at
  the `.wap` file's line: `{ "type": "response", "id": "r1", "error": "no
  drive E: is mounted" }`.
- **A handler ignores properties it doesn't know**, so wrappa can add some
  within a version. A provider, action or phase it doesn't support is
  answered with an `error`. **wrappa ignores a response's properties it
  doesn't know** in the same way, so a handler can carry its own.
- **A message wrappa doesn't understand**, or one at the wrong time, fails
  the step, naming it: a line that isn't JSON, a `type` it doesn't know, a
  response to no request of wrappa's, a request of the handler's own while
  it's only asked, or a line longer than 64 MiB. wrappa ends the process.

## The actions

| Provider | Action | Phase | Asked | Properties | Response |
| --- | --- | --- | --- | --- | --- |
| `instruction` | `signature` | `lint` | once for each implementation and name, before any use is checked, and again only when its executable changes | `name` | `signature` ([Signatures](#signatures)) |
| `instruction` | `describe` | `lint` or `plan` | for each use of the instruction | `instruction`, `options`, `arguments`, `context`, and `process` for a use run as a process | in `plan`: `statements`, and optionally `sets`, `returns`, `signals` and `warnings`; in `lint`: [a check's answer](#the-lint-phase) |
| `instruction` | `execute` | `build` or `launch` | when one of its execute steps runs | `input`, `tree`, `temp`, `granted` | nothing, or `error` |
| `unpacker` | `match` | `plan`, or `build` for an archive only a build has | when an archive can be read, if it's registered without `--extension` or `--magic` | `file`, `name` | `matches`: `true` or `false` |
| `unpacker` | `describe` | the same as `match`'s | once it's chosen | `source`, `destination`, `context` | `statements` |
| `unpacker` | `execute` | `build` | when one of its execute steps runs | `input`, `tree`, `temp`, `granted` | nothing, or `error` |
| `path-scheme` | `resolve` | `lint` or `plan`, or `launch` for a path only a launch knows | for each path that might be its own, if it's registered without `--match` and `--to` | `path`, `use`, `context` | `path`, or `null`: not its own ([Resolving](#resolving)) |
| `path-scheme` | `download` | `build` or `launch` | when a path it resolved to its own scheme is read | `path`, `temp`, `granted` | `path`: the file or folder it wrote in `temp` |
| `editor` | `describe` | `lint` or `plan` | for each `EDIT` given its options | `target`, `options`, `create`, `context` | in `plan`: `statements`; in `lint`: [a check's answer](#the-lint-phase) |
| `editor` | `execute` | `build` or `launch` | when one of its execute steps runs | `input`, `tree`, `temp`, `granted` | nothing, or `error` |
| `command-runner` | `resolve` | `lint` or `plan` | for each `RUN`'s command, if it's registered without `--match` or its `--match` matches | `command`, `context` | `command`, `handle: true`, or `null`: not its own ([Running a command](#running-a-command)) |
| `command-runner` | `describe` | `lint` or `plan` | for a command it answered `handle: true` for | `command`, `options`, `context`, and `process` for a command run as a process | in `plan`: `statements`, and optionally `warnings`; in `lint`: [a check's answer](#the-lint-phase) |
| `command-runner` | `execute` | `build` or `launch` | when one of its execute steps runs | `input`, `tree`, `temp`, `granted`, and `time-left` for a build's `RUN` given `--timeout` ([Running a command](#running-a-command)) | nothing, or `error` |
| `command-runner` | `stop` | `build` or `launch` | when a `START`ed process whose step gave `stop` is to be stopped | `input` (the step's `stop`), `pid` | nothing once it has ended, or `error` ([Stopping a started process](#stopping-a-started-process)) |
| `mount-type` | `signature` | `lint` | once for each implementation and name, as an instruction's is | `name` | `signature`: its `settings`, `used-in` and `replaces-target` ([Mount types](#mount-types)) |
| `mount-type` | `describe` | `lint` or `plan` | for each mount of the type, and again where a `MOUNT`'s is removed | `settings`, `context`, and `part: "remove"` for its removal ([Mount types](#mount-types)) | in `plan`: `place`, `remove` and `writes`; in `lint`: [a check's answer](#the-lint-phase) |
| `mount-type` | `execute` | `build` or `launch` | when one of its place or remove steps runs | `input`, `tree`, `temp`, `granted` | nothing, or `error` |
| `tool` | `signature` | `lint` | once for each implementation and name, as an instruction's is | `name` | `signature`: its `options`, `arguments` and `returns` ([Tools](#tools)) |
| `tool` | `run` | `tool` | when it's run, by `wrappa module` or the Swift API | `options`, `arguments`, `params`, `temp` | `value`, or `error` |
| `watchable` | `signature` | `lint` | once for each implementation and name, as an instruction's is | `name` | `signature`: its `arguments`, its `fields` and its `needs` ([Watching](#watching)) |
| `watchable` | `watch` | `build` or `launch` | each time a signal whose watcher it is is armed | `arguments`, `context`, and `process` for a signal given one | nothing, once wrappa has sent `unwatch`; or `error` |
| `watchable` | `unwatch` | `build` or `launch` | when that signal is disarmed | `watch`, the `watch` request's `id` | nothing |

- **`describe` turns a use into statements; `execute` does a step's work.** The
  pair is the same for every provider.
- **`signature`, `describe`, `match` and `resolve` only ask**: they run in
  [the planning sandbox](#the-planning-sandbox), and their answer depends on
  the request alone, so wrappa may cache it, keyed on the handler's hash and
  the request (`id` aside). `signature`'s request differs only in its
  `name`, so its answer is cached against the implementation's checksum,
  the provider and the `name` ([Signatures](#signatures)). `execute`
  and `download` do work, each in the sandbox its needs make in a build
  ([What it needs](#what-it-needs)); at launch nothing is sandboxed
  ([At launch](#at-launch)).
- **The phase is when a request is sent, not what it may do.** `resolve` in
  `launch` answers from the same request as in `plan`, but, as everything
  at launch, unsandboxed.
- **`context`** is what an asking action may depend on:
  - **`used-in`**: where the statements it gives will run, `build` or `launch`
    (in a `LAUNCH` block, planned when the app is built). A handler refuses
    a use it can't do there
    ([executable-handlers.md § "Where it can be used"](executable-handlers.md#where-it-can-be-used)).
  - **`stage`**: the stage the use is planned in, by its name, or `null`
    at the top level and in a launch.
  - **`folder`**: the folder a relative path of the Mac's
    is in, that of the file the use is written in (the `.wap` file's, or a
    module's), whoever registered the handler. A relative path of the
    Mac's in the statements and calls it answers with is read from there too,
    as if written at the use. A relative path in the app needs nothing:
    it's from the tree's `Contents/`, as everywhere.
  - **`platform`**: the Mac's facts, as `${platform.…}` gives them.
  - **`states`**: the states as they stand at that step.
  - **`alive`**: a list, in the order they were started or mounted, of
    the processes started and alive at that step, each its `as` (the name
    `AS` gave it, or `null`), its `command`, and `by-this-handler`, whether
    a use of this instruction started it, and of the mounts in place, each
    its `as` and its `target`
    ([wrapp/processes-and-mounts.md](../wrapp/processes-and-mounts.md)).
    `platform`, `states` and `alive` are sent in a build's `plan` phase
    only: a launch's are known only when it's reached. The exceptions are
    `states` in a launch's `plan` phase sent a module's handler, which has
    its own module's states, at their values where the launch starts, the
    build's end: only the module's own handlers set them, so they're known
    when planned
    ([wrapp/states-and-signals.md § "Known when planning"](../wrapp/states-and-signals.md#known-when-planning);
    clarified 2026-12-11: so a module's launch use reads what its build
    use set, as `ROSETTA::REQUIRE` does); and a
    command runner's `execute` in the `launch` phase, sent `context.alive`
    as it is when the request is sent, its processes only, for `belongs-to`
    to name one by (clarified 2026-12-11); and an editor's or a mount
    type's `execute` in the `launch` phase, sent it the same way, as each
    is told what's alive when its step runs: there, with the mounts of a
    module's type in place too (clarified 2026-12-11). A mount's `target`
    is its target as written in the app at build, and, for a module's type,
    its `target` setting, or `null` for a type with none.
    A runner uses it to allow what a step needs to reach a process it runs.
- **A use's `options`** are in the order written, each a `name` and, if it
  was given one, a `value`. Order is kept, and repeats are separate entries,
  as an option's meaning can depend on both (`ADD`'s `--unpack`). The
  options wrappa handles (`--monitor-process`, `--ready-when`,
  `--fail-when`, `--done-when`, `--timeout`, and `AS <name>`) aren't among them: a use
  run as a process is given **`process`** instead, `{ "started-by": "START"
  | "RUN" | "instruction", "as": <name, for a START named with AS> }`
  ([`started`](#started-the-processs-program)). **`arguments`** are as
  written. `${…}` is already substituted in both.
- **`sets`**, from an instruction's `describe` in `plan`, is the new values
  of states, as if a `SET` for each were written after its statements: each a
  state declared where it's used, by its name alone. A module's state
  (`steam::mode`) is set only by its own module's handlers, as a `SET`
  can't change one
  ([wrapp/states-and-signals.md § "States"](../wrapp/states-and-signals.md#states)).
  Where there's no tree, a use with an execute step is skipped, and its
  `sets` with it
  ([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree);
  clarified 2026-12-11).
- **`warnings`**, from an instruction's `describe` in `plan`, is a list of
  strings, each shown in the plan's `warnings` at the use's line as
  `handler-warning`, failing nothing, as in [the `lint` phase](#the-lint-phase)
  (clarified 2026-12-12: the wine module warns of DXMT and DXVK on a version
  without `view-layer`). A skipped use's are dropped with its `sets`.
  A command runner's `describe` may answer `warnings` too, shown at the
  `RUN`'s or `START`'s line the same way (clarified 2026-12-12: the wine
  module's runner warns of launch options whose helpers aren't built).
- **`returns`**, from an instruction's `describe` in `plan`, is the
  statement whose [handle](../glossary.md#handle) the use returns, by its
  position in `statements`, counting from 0: `"returns": 0`. It's given when,
  and only when, the instruction's signature says it returns one, and that
  statement must make
  a handle of the kind the signature gives; the line using it names the
  handle with `AS`
  ([extension-points.md § "REGISTER INSTRUCTION"](extension-points.md#register-instruction)).
- **`signals`**, from an instruction's `describe` in `plan`, is the signals
  its execute steps may trigger while they run, each its name and its
  data's schema, an object with a property for each field, as a watchable's
  `fields` are ([Watching](#watching)):
  `"signals": { "download": { "type": "object", "properties": { "received":
  { "type": "integer" }, "total": { "type": "integer" } } } }`. They're the
  use's own signals, triggered with
  [`trigger`](#trigger-a-code-instructions-signal)
  ([wrapp/states-and-signals.md § "A code instruction's signals"](../wrapp/states-and-signals.md#a-code-instructions-signals)).
- **A state or signal is named as it is where the handler was registered**,
  in `context.states`, `sets` and `signals`: a module's handler names its own module's
  states by their short names, whatever the importer called the module, and
  may set them, and its signals by theirs (`download`, which the importer
  reads as `steam::download`)
  ([executable-handlers.md § "When the build is planned"](executable-handlers.md#when-the-build-is-planned)).

### Statements

```json
{ "statements": [
    { "instruction": "ADD", "options": [ { "name": "checksum", "value": "sha256:4c13…" }, { "name": "unpack" } ],
      "arguments": ["https://example.com/arial.zip", "SharedSupport/fonts/"] },
    { "execute": { "fonts": ["arial"] }, "label": "rewrite font table",
      "needs": { "fs-access": [ { "path": "/Library/Fonts/fonts.table", "checksum": "sha256:…" } ] },
      "calls": [ { "instruction": "RUN", "options": [], "arguments": ["fc-cache -f SharedSupport/fonts"] } ] }
] }
```

- **An instruction statement** is planned by wrappa as if written in the
  `.wap` file. It may be any instruction that does work (`ADD`, `RUN`,
  `EDIT`, `START`, `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`, `TRIGGER`, `APP`), or
  a custom instruction in the handler's scope, so a use can make a process
  or a mount and return it
  ([executable-handlers.md § "What it may call"](executable-handlers.md#what-it-may-call)).
  Its options' and arguments' values keep their JSON kinds, whatever the
  slot: the text `"123"` stays text, where a word `123` would be read as a
  number ([wrapp/types.md § "A value in a word"](../wrapp/types.md#a-value-in-a-word)),
  and the number `3` or the list `["a"]` stays a number or a list, so a
  slot of text given one fails the plan as it would in the `.wap` file.
  A `RUN`'s or `START`'s command is run exactly as given, or the statement is
  refused (`refused`): one a `.wap` file line wouldn't hand on as it is
  ([wrapp/syntax.md § "A raw command"](../wrapp/syntax.md#a-raw-command)),
  as it starts with what reads as an option (`--network=host …`), ends with
  what reads as a name (`… AS server`) or with a `\`, or starts or ends with
  a blank, isn't one a line can write.
  One that uses the instruction it's a statement of, directly or through others,
  fails the plan, as a custom instruction that uses itself does
  ([execution-model.md § "What may be computed when"](../execution-model.md#what-may-be-computed-when)).
- **An execute step** gives:
  - **`execute`**: the input wrappa will send the same provider's `execute`
    (any JSON). A step has no name: a handler with several kinds of work
    says which in its input.
  - **`label`**, optionally: what `wrappa plan` and the build's report call
    it.
  - **`needs`**: what its work will reach outside its tree
    ([What it needs](#what-it-needs)).
  - **`calls`**: the instructions it will ask wrappa to run, in order, each
    fully planned ([`call`](#call-running-an-instruction)).
  - **`process`**: `true` on the one step of a use given `process`, which is
    the process.
  - **`ready`**: `true`, for a `START`, if its work will send
    [`ready`](#ready-the-process-is-ready). Without it, the process is ready
    once `started` is sent.
  - **`stop`**, for a `START`: the input wrappa sends the same handler's
    `stop` when the process is to be stopped (any JSON). Without it, wrappa
    stops the process itself.
- **Each is a statement of the plan**, a step among them kept as a layer.
  Statements given for an unpacker are part of the step that unpacks.
- **Each is where the use is**: its `at` in the plan is the use's line,
  its `via` gaining the instruction, as a block custom instruction's
  statements' does ([building/planning.md § "Its schema"](../building/planning.md#its-schema)),
  and a relative path of the Mac's in it is read from the use's file's
  folder, `context.folder`.

### Signatures

A code instruction's [signature](../glossary.md#signature) is asked of its
program, the one place it's written, before any of its uses is checked:

```json
→ { "type": "request", "id": "g1", "provider": "instruction", "action": "signature", "phase": "lint", "name": "INSTALL-FONTS" }
← { "type": "response", "id": "g1",
    "signature": {
      "options": { "type": "object",
                   "properties": { "fonts": { "type": "array", "items": { "type": "string" } },
                                   "catalogue": { "type": "string", "format": "wrappa:host-relative-path" } },
                   "required": ["fonts"], "additionalProperties": false },
      "arguments": { "type": "array", "maxItems": 0 },
      "used-in": ["build"] } }
```

- **It's given only its `name`** beyond the request's own fields, and
  answers the same however it's used: it runs in
  [the planning sandbox](#the-planning-sandbox), and wrappa caches its
  answer against the implementation's checksum, the provider and the
  `name`, so it's asked again only when the program changes. The cache is
  in memory, for as long as the `Wrappa` that asked lives (one run of a
  CLI command), and kept in no file.
- **`options` and `arguments` are schemas** in the
  [schema language](../wrapp/types.md)'s JSON form, a strict subset of
  JSON Schema 2020-12: each keyword means what JSON Schema says, and one
  wrappa doesn't support is an error, never ignored. wrappa's own additions
  are prefixed `wrappa:`: `wrappa:handle` for an option or argument that
  takes a [handle](../glossary.md#handle) (`{ "wrappa:handle": "process" }`),
  and `format` values for text with a meaning (`"format": "wrappa:app-relative-path"`,
  `"format": "wrappa:host-relative-path"`). An option of kind `bool` may be given
  bare, as `--name`, for `true`; left out, it's its `"default"`, or `false`
  without one, and it may be given a value, `--name=${param.create}` or
  `--name=false`
  ([wrapp/types.md § "Booleans given bare"](../wrapp/types.md#booleans-given-bare)).
- **An option that may be given more than once** is declared
  `"type": "array"` with `"wrappa:repeat": true`, its `items` the schema of
  each giving: `--ini=…` written three times is three entries in the use's
  `options`, in order ([The actions](#the-actions)), checked against the
  property's `items` one by one. Without `wrappa:repeat`, an option given
  twice is an error, and an `array` option is given once, as a list
  (`--fonts=["arial", "times"]`, or a comma form where its kind takes one).
- **`used-in`** says where it may be used, `build`, `launch` or both, as
  `context.used-in` says where a use is, and as WrappaExtensionKit's
  `usableIn` declares it
  ([executable-handlers.md § "WrappaExtensionKit"](executable-handlers.md#wrappaextensionkit)).
  wrappa expands it to the [contexts](../glossary.md#context) the
  instruction may be written in: `build` to the top level, a stage and a
  handler, `launch` to a launch. A use anywhere else fails `lint`, naming
  the chain that reached it. Left out, it's `["build"]`; anything but a
  list of one or both makes the signature unreadable, as no answer does
  (below), never somewhere it may be used.
- **`returns`**, if it returns a handle, is that handle's kind, as a schema:
  `"returns": { "wrappa:handle": "process" }`. Each use's `describe` then
  answers which of its statements makes it ([The actions](#the-actions)).
- **wrappa checks every use against it** before sending `describe`: each
  option's name, the number of arguments, each value known without
  planning against its schema. A use that fails that check isn't sent
  `describe`. `describe` checks the rest.
- **A code instruction takes no body** in v1: its signature has no field
  for one, nor for a raw rest of the line, so its use is one line of
  words ([wrapp/syntax.md § "What a signature tells the parser"](../wrapp/syntax.md#what-a-signature-tells-the-parser)).
- **With no answer** (the program is missing, or built for another kind of
  Mac, or answers with an `error`), `wrappa fmt` falls back to the file's
  indentation and says so, and `lint` reports the uses as unchecked rather
  than wrong; the `REGISTER` line itself doesn't fail for it, and a plan
  reaching one of its uses fails there, with why. A path the build may
  not read fails the `REGISTER` line, as any path does.

### The `lint` phase

`wrappa lint` sends `describe` (an instruction's, a command runner's, an
editor's or a mount type's; clarified 2026-12-11) and
`resolve` in the `lint` phase for every use it finds: in stages it can't
plan, and in `IF` branches a plan wouldn't take. When it has the inputs a
target reads, it then plans it too, in the `plan` phase. So a mistake is
found even where no plan reaches.

```json
→ { "type": "request", "id": "k1", "provider": "instruction", "action": "describe", "phase": "lint",
    "name": "INSTALL", "instruction": "FONTS::INSTALL",
    "options": [ { "name": "fnots", "value": "arial" } ],
    "arguments": [ { "unknown": "${input.disc}/Fonts" } ],
    "context": { "used-in": "build", "stage": "game", "folder": "/Users/me/drift" } }
← { "type": "response", "id": "k1", "error": "FONTS::INSTALL takes no option --fnots; did you mean --fonts?" }
```

- **What isn't known yet is marked, not left out.** An argument, option
  value or path that reads an input, a state or anything else only a plan
  knows is `{ "unknown": "<its source text>" }`. One with a value known
  without planning (a `CONST`, literal text) is given as usual.
- **`context` has only what's known without planning**: `used-in`, `stage`
  and `folder`. No `states`, and no `platform`, as `lint` checks for either
  kind of Mac.
- **The answer is a check's, not statements**:
  - nothing: it found nothing wrong;
  - `error`: what's wrong, shown at the use's line, failing `lint`;
  - `warnings`: a list of strings, shown at the use's line as
    `handler-warning`, not failing it;
  - `unchecked: true`: it can't check this use without planning, or doesn't
    support the phase. `lint` lists the uses that went unchecked, and
    doesn't fail.

  `resolve` in `lint` may also answer `path` or `null`, as in `plan`, when
  the path is known: wrappa then checks the result as it would a written
  path.
- **A handler should let unknowns pass**, checking only what it can: an
  option's name, the number of arguments, a literal value. A code
  instruction's signature has already been checked by wrappa
  ([Signatures](#signatures)).
- **An unpacker has no `lint` phase**: there's nothing to check without the
  archive.

### Resolving

A path scheme's `resolve` is given a path in the scheme's full form
(`wine://C:\setup.exe`, written in either form) and its **`use`**:

- `app`: a path in the app, written to, read in place or started (`ADD`'s
  destination, `EDIT`'s file, a mount's target, the program `LAUNCH`
  starts);
- `source`: where something is read from, outside the step's tree (`ADD`'s
  source, a `bind` or `fetch` mount's source, `APP --icon`).

It answers with a **`path` as if written where the original was**, or
`null`, not its own, for a short form another scheme may claim
([extension-points.md § "Which one is used"](extension-points.md#which-one-is-used)).
What wrappa does with the path depends on its scheme:

- **None**: it's read as a path written there is. For `app`, a path in the
  app; for `source`, a file of the Mac's (from the context's
  folder, or absolute), held to the rules for one.
- **Another scheme's**: that scheme resolves it in turn (`gog://…` →
  `https://…`). A chain that comes back to a path it has already seen is an
  error, naming the chain (`handler-cycle`), and so is one that goes
  through more than 64 paths without ending, as a program answering a new
  path each time would (clarified 2026-12-10).
- **Its own**: it's the scheme's to download, so only for `source`. The
  response also gives the download's **`needs`** and **`calls`**, as an
  execute step's are, so `lint` and the plan see them. Its `network-access`
  need is allowed as any request wrappa makes is, even when the path read
  is pinned by a checksum: the checksum pins the file, not where the
  handler goes for it (clarified 2026-12-10). Its `calls` are planned,
  compared and run as an execute step's are, part of the step that reads
  the path, and in its key; they're made only when the handler is sent
  `download`, so not when the file is taken from the download cache
  instead (clarified 2026-12-10). So a `TRIGGER` among them (or among a
  block scheme's download statements), wherever it's nested (in a block
  command runner's statements for a `RUN` among them, too), or a call of a code
  instruction whose execute step declares `signals`, as its work may send
  `trigger`, fails the plan (`refused`; clarified 2026-12-11): its signal
  would be triggered by some builds and launches and not others, by what
  the download cache holds; they aren't recorded with the cached file and
  replayed, as the cache is shared by every build and app, keyed by the
  file alone (clarified 2026-12-11). A `mounts` need fails the plan (`refused`): a
  download is given no tree to mount into, only `temp` (clarified
  2026-12-10). Nor are its calls given one, so whether the file came from
  the download cache never changes the step's tree: in a build, each runs
  in a tree of its own, empty, which it must leave so. A call to an
  instruction that always writes the tree (`ADD`, `EDIT`, `APP`, `MOUNT`)
  fails the plan (`refused`); one that writes it anyway, as a `RUN` whose
  command does, fails the step. The handler's own process can't write the
  step's tree either, and a block's download statements run in a tree of
  their own as its calls do (clarified 2026-12-11).
- **Its `download`** answers the **file or folder** it wrote in `temp`,
  which must be its own there, or the download fails: not a link, nor a
  file with another name (a hard link), at its top or inside a folder,
  where a link is kept as a link, as `ADD` copies one (clarified
  2026-12-10). wrappa moves it out of the handler's reach before checking
  that, so nothing the handler left running can change it between the check
  and wrappa taking it (clarified 2026-12-11). A file is then checked and kept as any download is; a
  folder is checked by its folder checksum, as `ADD` checks one, and isn't
  kept in the download cache, which holds files, so it's downloaded again
  each time a step reads it
  ([building/caching.md § "The download cache"](../building/caching.md#the-download-cache)).

### Running a command

A command runner's `resolve` is given a `RUN`'s **`command`**, the whole of
it, as written, `${…}` substituted, and never split into words
([extension-points.md § "REGISTER COMMAND-RUNNER"](extension-points.md#register-command-runner)).
It answers:

- **`null`**: not its own, and the next runner is asked;
- **`command`**: a rewritten command, run by the same `RUN` with the same
  options, and asked about again from the newest runner;
- **`handle: true`**: its own. wrappa then sends `describe`, with the
  command and the `RUN`'s or `START`'s **`options`** (`--uses`,
  `--network`, `--mount`, and those `RUN` doesn't have, which are the
  runner's own, each as a code instruction's options are), and
  `process` for one run as a process, and plans the statements it answers in
  its place.

In a `LAUNCH` block, a command that reads a value only the launch knows
is sent as a list of its parts, in order: text, and
`{ "unknown": "<its source text>" }` for each such value, as in
[the `lint` phase](#the-lint-phase)
(`["Resources/game/drift --config=", { "unknown": "${store.settings}/drift.ini" }]`).
A `command` answer may be such a list too, keeping each unknown as it was
given, and the launcher fills them in when it reaches the step. Every
other command, a build's all included, is text, so a runner that reads
only text sees a list only for a launch's command that reads such a
value, or, in [the `lint` phase](#the-lint-phase), one that reads what
`lint` doesn't know (an input, a state) (clarified 2026-12-10). A runner's
`--match` is matched against the command with each unknown as its source
text.

**A build's `RUN` given `--timeout` keeps it wrappa's**: the runner isn't
given the option, and running out ends its work and fails the step, as
for any `RUN`. Each `execute` of its work is sent **`time-left`**, the
seconds the step has left as the request is sent, so a runner that waits
for what its command leaves running can wait no longer than that (the
wine module's leftover wait;
[modules/wine.md § "Running programs"](../modules/wine.md#running-programs)).
A `RUN` with no `--timeout`, a `START` and a launch's steps send none
(clarified 2026-12-12).

`lint` asks the runners registered above a command in its file, and at the
top level of each module imported above it, newest first, as a plan would
in that file; a declarative runner's rewrite is followed, and a block
ends the asking. Which runner runs a command, and the options it takes, are
checked again when the target is planned.

### Stopping a started process

When a `START`ed process is to be stopped (its `STOP`, the end of its stage
or launch, a failed step or a cancelled build), wrappa sends a new request,
`stop`, to the handler, if the process's step gave a `stop` input, while its
`execute` is still running:

```json
→ { "type": "request", "id": "x1", "provider": "command-runner", "action": "stop", "phase": "build",
    "input": { "prefix": "SharedSupport/wine-prefix" }, "pid": 4182 }
← { "type": "response", "id": "x1" }
```

- **It answers once the process has ended**, and the `execute` then ends as
  the process did.
- **wrappa ends what's left if it fails**: an `error`, or no answer within
  its time (a minute), and then `SIGTERM` and `SIGKILL` as for a process it
  stops itself. It warns, but the build or launch goes on: the process is
  stopped either way.
- **It's sent to a process of its own**, as any request may be
  ([Processes](#processes)): it must stop the process from its `input` and
  `pid` alone. At build, it runs in the sandbox of the `execute` that started
  the process, which also lets it signal that process
  ([isolation.md § "Executable handlers' sandbox"](../isolation.md#executable-handlers-sandbox)).
- **Its output is the `START`'s**, as the process's is.

### Mount types

A mount type's signature is asked once, as an instruction's is; then each
mount of it is described, when it's linted and planned:

```json
→ { "type": "request", "id": "s1", "provider": "mount-type", "action": "signature", "phase": "lint", "name": "drive" }
← { "type": "response", "id": "s1", "signature": {
      "settings": { "type": "object",
        "properties": { "letter": { "type": "string" }, "cdrom": { "type": "boolean" },
                        "source": { "type": "array", "items": { "type": "string", "format": "wrappa:host-relative-path" } } },
        "required": ["letter", "source"] },
      "used-in": ["build"], "replaces-target": false } }

→ { "type": "request", "id": "m1", "provider": "mount-type", "action": "describe", "phase": "plan", "name": "drive",
    "settings": { "letter": "d", "cdrom": true, "source": ["/Users/me/discs/disc-1"] },
    "context": { "used-in": "build", "alive": { … }, … } }
← { "type": "response", "id": "m1",
    "place": [ { "execute": { "place": "d" }, "label": "drive D:",
                 "needs": { "mounts": [ { "type": "bind", "source": "/Users/me/discs/disc-1", "target": "SharedSupport/.wine-drives/d" } ] } } ],
    "remove": [ { "execute": { "remove": "d" } } ],
    "writes": [ "SharedSupport/wine-prefix/dosdevices/d:", "SharedSupport/wine-prefix/system.reg" ] }
```

- **`settings`** in its signature is a schema, an object with a field for
  each setting ([wrapp/types.md § "The JSON form"](../wrapp/types.md#the-json-form)),
  which `lint` checks each mount's against; **`used-in`** is where it can
  be used, `build`, `launch` or both; **`replaces-target`**, `true` for a
  type whose target may exist, which it sets aside
  ([`set-aside`](#set-aside-moving-a-targets-contents-aside)).
- **`settings`** in `describe` are the mount's, `type` aside, each
  resolved by its kind (a path in full), a repeated one a list.
  `rebuild-on-contents-change` is wrappa's, and never among them. A
  setting whose schema is an `array` is a list however many times it's
  given, so one given once is a list of one (`"source": ["/Users/me/discs/disc-1"]`
  above); a `wrappa:host-relative-path` is absolute, a
  `wrappa:app-relative-path` a path in the app from `Contents/`, as a plan
  writes one, and one of kind `text` as written. In a launch, a setting
  known only when reached (`${store.saves}/config`) is
  `{ "unknown": "<its source text>" }`, as in [the `lint` phase](#the-lint-phase):
  its `place` and `remove` statements can't depend on it, but their input may
  carry it, filled in when the step runs ([At launch](#at-launch)).
  (Clarified 2026-12-11.)
- **wrappa checks each mount against the signature first**, as it does a
  code instruction's use: a setting the schema doesn't have, one of
  another kind, a required one left out. A mount that fails that check
  isn't sent `describe` (clarified 2026-12-11).
- **`place`** and **`remove`** are statements, as a code instruction's are
  ([Statements](#statements)): `place`'s run where the mount is placed, before its
  step or at its `MOUNT`; `remove`'s where it's removed, after its step, at
  its `UNMOUNT`, or wherever wrappa removes what's in place, whatever
  happened. A `mounts` need of wrappa's own types is placed before the
  first `place` step and removed after the last `remove` step.
- **`writes`** is every path in the tree its steps change, for wrappa to
  refuse two mounts that collide; at launch, `[]`, as a launch's mount
  writes outside the app. A path that leaves the app, or any path at
  launch, fails the plan (`refused`; clarified 2026-12-11).
- **It's asked again only when its request changes**, as any asking action
  is; what's alive is in its `context`, so a mount beside a running
  process is described for that process.
- **A `MOUNT`'s removal is described again where it's removed**
  (clarified 2026-12-12), as what's alive there may differ from where it
  was placed: at its `UNMOUNT`, or, for one still in place, at its stage's
  end. wrappa sends `describe` once more, with the same `settings`,
  `"part": "remove"`, and the `context` as it stands there: the states
  then, and `alive` without the mount itself; at a stage's end, only what's
  older than the mount, as what's in place is stopped or removed newest
  first. The handler describes only the removal, answering `place: []`;
  an error fails the plan at the `UNMOUNT`, or, at a stage's end, at the
  `MOUNT`. It's a check: the remove statements that run are those the
  first `describe` answered, so a type's remove statements shouldn't depend
  on the context. A `RUN`'s `--mount` is removed in its own step, beside what was
  alive as it was placed, so its one `describe` covers its removal too. In
  `lint`, and in a launch, whose `context` has no `alive`, it isn't asked:
  a launch's type checks what's alive as its remove step runs.
  (`wine::registry` and `wine::drive` refuse to be removed while a Wine
  process is alive: [modules/wine.md § "Registry layers"](../modules/wine.md#registry-layers).)

### Tools

```json
→ { "type": "request", "id": "g1", "provider": "tool", "action": "signature", "phase": "lint", "name": "shadows" }
← { "type": "response", "id": "g1", "signature": {
      "options": { "type": "object", "properties": { "remove": { "type": "string" } } },
      "arguments": { "type": "array", "items": [ { "type": "string" } ], "minItems": 1, "maxItems": 1 },
      "returns": { "type": "array", "items": { "type": "object" } } } }

→ { "type": "request", "id": "t1", "provider": "tool", "action": "run", "phase": "tool", "name": "shadows",
    "options": [], "arguments": ["/Users/me/Applications/Drift.app"], "params": { … },
    "temp": "/private/var/folders/…/T/wrappa-tool-5d1e" }
← { "type": "response", "id": "t1", "value": [ { "image": "4c13…", "size": 81264640, "in-an-app": true } ] }
```

- **Its signature** gives its `options` and `arguments`, as a code
  instruction's do ([Signatures](#signatures)), and `returns`, the schema
  of the value it gives back. A path among its arguments or options is
  absolute, as the CLI makes every path it's given: one at any depth, an
  item of a list or a field of an object, as its schema says (clarified
  2026-12-11).
- **`run`** is sent once, with what the person or caller gave, checked
  against the signature. Its `value` is checked against `returns`, and one
  that doesn't match is an error naming the tool.
- **`params`** are the module's params, an object with each by its name,
  as given before the tool's name or, left out, its default
  ([cli.md § "wrappa module"](../cli.md#wrappa-module)), so a tool works
  on what its module was given: a sign-out tool on the store of the
  account it names. `{}` for a module with none.
- **It's unsandboxed**, as a launch's steps are
  ([At launch](#at-launch)), and sends wrappa no requests: no `call` or
  `download`, as it's not a step of any build.

### Watching

A [watchable](../glossary.md#watchable) registered with a program
(`REGISTER WATCHABLE PORT-OPEN tools/port-open`) is asked for its signature,
then, each time a signal it's the watcher of is
[armed](../glossary.md#armed), to watch, until wrappa says it's disarmed:

```json
→ { "type": "request", "id": "w0", "provider": "watchable", "action": "signature", "phase": "lint", "name": "PORT-OPEN" }
← { "type": "response", "id": "w0",
    "signature": {
      "arguments": { "type": "array", "prefixItems": [ { "type": "integer" } ], "minItems": 1, "maxItems": 1 },
      "fields": { "type": "object", "properties": { "port": { "type": "integer" } } },
      "needs": { "network-access": [ { "url": "http://localhost/" } ] } } }

→ { "type": "request", "id": "w1", "provider": "watchable", "action": "watch", "phase": "build", "name": "PORT-OPEN",
    "arguments": [8123], "context": { "used-in": "build", "stage": "game", … } }
← { "type": "request", "id": "t1", "action": "trigger", "watch": "w1", "data": { "port": 8123 } }
→ { "type": "response", "id": "t1", "ok": true }
→ { "type": "request", "id": "w2", "provider": "watchable", "action": "unwatch", "phase": "build", "name": "PORT-OPEN", "watch": "w1" }
← { "type": "response", "id": "w2" }
← { "type": "response", "id": "w1" }
```

- **`signature` gives its `arguments` and `fields`** in the schema
  language's JSON form, so `lint` checks a watcher's arguments, and each
  `${signal.<name>.<field>}` read of its data, before anything runs; and the
  `needs` its watching has ([What it needs](#what-it-needs)), checked when
  the build is planned, as an execute step's are.
- **`watch` runs for as long as the signal is armed**, in a build in the
  sandbox its needs make, and at launch unsandboxed, as every handler is
  then ([At launch](#at-launch)). Each thing it finds it sends as a `trigger`, its `data` an
  object of its fields; wrappa answers each, and the signal is triggered
  with it. A `trigger` whose data doesn't match its `fields` is answered
  with an `error`, and fails the step that armed the signal, or, for one
  armed by its declaration, the build or launch.
- **In a build, its needs are granted as an execute step's are**, as its
  process starts (clarified 2026-12-11): its handler is checked against the
  checksum it was planned with, each `fs-access` `path` with a `checksum`
  against it, and each `program` found as a `RUN`'s `--uses` is, allowed
  in its sandbox and its folder on its `PATH`. One that fails is never
  started, and fails what armed the signal, as a watch that can't start
  does.
- **A signal given a process** (`START --ready-when`, `--monitor-process`)
  sends it as `process`, as a use run as a process is given it
  ([Processes](#processes)), its `pid` and, once known, its `path`.
- **What `watch` is sent** (clarified 2026-12-11): `name`, the keyword as
  registered, in upper case, without the importer's namespace
  (`PORT-OPEN`); `arguments`, the watcher's, worked out as the signal is
  armed (a `${param.…}` there, a `${state.…}` as it stands then), so
  every one is known, at launch too, and none is `{ "unknown": … }`;
  `context`, with `used-in`, `stage` and `folder` only; and `process`,
  `{ "pid", "path" }`, for a signal given one, sent once its pid is known,
  `path` left out if its program isn't known yet then (a runner's process
  before its `started`), and never sent later.
- **Its standard output and error** while it watches go to the `handlers`
  log in a build, as while it's asked, and to the launch's log at launch,
  as it's no step's (clarified 2026-12-11).
- **`unwatch` ends it**: wrappa sends it, a request of its own, when the
  signal is disarmed (the process it was given ended, its first trigger for
  `--ready-when`, the end of its scope), to the process still handling the
  `watch`: the one request wrappa sends while another is unanswered
  ([Processes](#processes)), and always after its `watch`, never before
  it's written, however soon the signal is disarmed (clarified 2026-12-11),
  and never once the `watch` has been answered or has failed, as no
  process is handling it then (clarified 2026-12-11). The handler stops looking, answers
  the `unwatch`, then the `watch`. A `trigger` sent after `unwatch` is
  dropped: it's answered `{ "ok": true }`, so a handler waiting for its
  answer goes on to answer the `unwatch`, but the signal isn't triggered
  (clarified 2026-12-11). One that doesn't answer within its time (a minute) is ended as a
  process wrappa stops is, with a warning in the log, failing nothing, as
  the signal is disarmed already (clarified 2026-12-11). A signal is
  disarmed, and `unwatch` sent, however what armed it ends, a failure
  included: a `trigger` with bad data fails the step that armed it, and
  its `watch` is then sent `unwatch` as that step ends (clarified
  2026-12-11).
- **A `watch` that ends by itself**, with a response or an `error`, before
  `unwatch` fails what armed the signal: a watcher can't stop watching on
  its own, as a signal stays armed until what armed it ends.
- **What a failed watch fails**, in a build and at launch alike (clarified
  2026-12-11): a watch that fails (a `trigger` whose data doesn't fit, one
  that ends by itself, one that can't start) while the step that armed its
  signal is still running fails that step: it's ended, as its
  `--fail-when` would end it, and fails naming why, which at launch a
  [`TRY`](../wrapp/instructions.md#try) around it catches. Once that
  step has finished (a `START`'s `--monitor-process`, after it started),
  or for a signal armed by its declaration, it fails the build or launch
  itself, naming no step: not the step running then, which didn't arm it,
  so no `TRY` around that step catches it.

## The handler's requests

While it handles `execute`, `download` or `watch`, and only then, a handler
can send wrappa requests of its own, with no `provider` or `phase`: only an
`action`, `call`, `download`, `started`, `ready`, `belongs-to`,
`set-aside`, or `trigger` while it watches ([Watching](#watching)) or does
a code instruction's work
([`trigger`](#trigger-a-code-instructions-signal)).

- **Each `call` and `download` is one it declared** when it was planned: in its execute step's
  `calls` and `needs`, or, for a path scheme's `download`, in `resolve`'s
  answer. One it didn't declare is answered with an `error` and fails the
  step, showing what was asked and what was declared. The exception is a
  build step that declared `unlisted-downloads`, which may ask for downloads
  it couldn't list ([`download`](#download-getting-a-file)).
- **One at a time.** It sends one only once the last is answered, and wrappa
  sends it nothing else until it has answered its `execute`, `download` or
  `watch`, but a `watch`'s `unwatch` ([Watching](#watching)).
  A code instruction's `trigger` is the exception: it may be sent while
  another request waits for its answer, as progress goes on during a call.
  Any other sent while one waits is answered with an `error`, and fails the
  step.
- **It answers only once its own requests are answered.** One still
  waiting when it answers its `execute` (one whose response wrappa hadn't
  begun to write when it read the answer, however soon it's answered after;
  clarified 2026-12-10) fails the step, and is cancelled:
  a call's instruction is stopped as an interrupted build stops a step, and
  ended before the step is, so nothing it asked for runs after its step. A
  step that's cancelled (`wrappa build` interrupted, a launch quit) cancels
  its requests the same way.
- **Why they're declared**: so `wrappa plan` shows them, `lint` checks each
  as if written in the `.wap` file, the step's layer key covers them, and a
  launch, which isn't planned again, knows what it may be asked. Which ones
  it declares can't depend on the tree; only its own work can.

### `started`: the process's program

```json
← { "type": "request", "id": "s1", "action": "started",
    "path": "/private/var/folders/…/T/wrappa-build-7c2e/Contents/SharedSupport/wine/bin/wine", "pid": 4182 }
→ { "type": "response", "id": "s1", "ok": true }
```

- **Sent once, by an execute step marked `process`**, as soon as it has
  started the program: `path` is the program's on this Mac, and `pid` its
  process id. wrappa fills in the process's `path`, `dir` and `name` from
  it, and the signals given it can read them from then on.
- **It's not declared**, as which program starts is the work's own to
  know. Sent by a step not marked `process`, or twice, it's answered with an
  `error`; an execute step marked `process` that answers without sending it
  fails.
- **The pid must be a process its work started** (clarified 2026-12-11): in
  a build, one in its work's sandbox; at launch, one of its step's
  ([app-runtime.md § "The launch's processes"](../app-runtime.md#the-launchs-processes)).
  wrappa signals it later, so any other is answered with an `error`, and
  the step fails at once, its work ended without waiting for its answer.
  wrappa never signals a process that has taken the pid since.
- **Its exit status is its work's** (clarified 2026-12-11): the program
  isn't wrappa's child, so a `PROCESS … --end` watching it gets `0` once
  the program has ended and its work has answered, `1` once the work has
  failed
  ([wrapp/states-and-signals.md § "A trigger's data"](../wrapp/states-and-signals.md#a-triggers-data)).

### `ready`: the process is ready

```json
← { "type": "request", "id": "r1", "action": "ready" }
→ { "type": "response", "id": "r1", "ok": true }
```

- **Sent once, by a `START`'s execute step that declared `ready`**, after
  `started`, when the process is ready, so the `START` moves on. It's
  ignored when the `START` has `--ready-when`, which decides instead.
- **A process that ends before it's sent** fails the `START`. Sent by a step
  that didn't declare `ready`, or twice, it's answered with an `error`.

### `belongs-to`: a started process's programs

```json
← { "type": "request", "id": "b1", "action": "belongs-to", "pids": [4190, 4191], "process": 0 }
→ { "type": "response", "id": "b1", "ok": true }
```

- **Sent by a command runner's execute step for a `RUN`**, naming programs
  its command started that serve a started process rather than the step:
  Wine's own services, started by a Wine program but serving the server.
  `process` is that process's position among `context.alive`'s processes,
  and must be one this handler runs, named with `AS` or not. At launch,
  `context.alive` is what was alive when the `execute` was sent, whatever
  has ended since (clarified 2026-12-11).
- **wrappa hands them over**: the `RUN`'s clean-up leaves them
  ([wrapp/processes-and-mounts.md § "A `RUN`'s processes"](../wrapp/processes-and-mounts.md#a-runs-processes)),
  and they're stopped with that process. From then on they, and everything
  they start, before and after, belong to that process, at build and at
  launch alike: its `STOP`, the end of its stage, the build's end or the
  launch's quit end all of it (clarified 2026-12-11). Programs handed to
  two processes stay each one's: one's `STOP` never ends what was handed to
  the other (clarified 2026-12-11).
- **It's not declared**, as which programs start is the work's own to know.
  Naming a process the handler doesn't run, or one not alive, is answered
  with an `error`. So is a pid that isn't a program its command started (in
  a build, one in its work's sandbox; at launch, one of its step's), which
  also fails the step at once, its work ended, as wrappa would signal it
  later (clarified 2026-12-11).

### `set-aside`: moving a target's contents aside

```json
← { "type": "request", "id": "a1", "action": "set-aside",
    "path": "/Users/me/Library/Caches/wrappa/wine/com.example.drift/prefix/drive_c/users/wrappa/Documents" }
→ { "type": "response", "id": "a1", "ok": true }
```

- **Sent by a mount type's `place` step**, for a type whose signature has
  `replaces-target`, with the path its target resolved to, before it puts
  anything there.
- **wrappa moves what's at the path aside**, beside it on the same volume,
  and puts it back once the mount's last `remove` step has run, whatever
  happened. It's answered once the path is free.
- **At launch, a crash can't lose it** (clarified 2026-12-11). Before it's
  moved, wrappa records it in the `set-asides/` folder of the store it's
  in, beside the store's `contents/`
  ([wrapp/stores.md § "Where each lives"](../wrapp/stores.md#where-each-lives)):
  where it was, where it was moved, and the launch's session folder. The
  record is cleared once it's put back. A launch that ends without putting
  it back (the launcher killed, the Mac losing power) leaves the record,
  and the next launch of an app with the store, before its first step,
  puts back each one whose launch isn't still running (its session's
  `session.lock` isn't held): the record claimed, so no other launch acts
  on it at once
  ([wrapp/stores.md § "Where each lives"](../wrapp/stores.md#where-each-lives);
  clarified 2026-12-11), whatever is at the path removed, what was set
  aside renamed back, and the record cleared. A record naming a path
  outside the store's folder is left alone, and logged; one naming the
  folder itself, which an older launch may have set aside, is put back
  (clarified 2026-12-11). A build needs
  none, as its tree is thrown away when it ends.
- **Putting back never crosses onto another volume** (clarified
  2026-12-11), at build, at launch and after a crash alike. What's at the
  path is removed only if none of it is on another volume than the folder
  it's in: if it is a mount point, or holds one (a volume a crash left
  attached there), nothing is removed, what was set aside stays where it
  was moved, and the record is kept, with a warning in the log naming
  where it is and why. Recovery runs none of the type's `remove` statements
  ([extension-points.md § "REGISTER MOUNT-TYPE"](extension-points.md#register-mount-type)).
- **The path must be where the mount may write**: in the tree at build, in
  a path its `writes` names; at launch, a path outside the app that its
  needs reach, in a folder they let it write but never that folder
  itself (a store's `contents/`), whose sibling would be outside the
  store's folder (clarified 2026-12-11). Anything else is answered with an `error`, and so is one
  sent by a type whose signature doesn't have `replaces-target`, or by any
  other step; either fails the step, whatever the handler answers after
  (clarified 2026-12-11).

### `trigger`: a code instruction's signal

```json
← { "type": "request", "id": "t1", "action": "trigger", "signal": "download",
    "data": { "received": 52428800, "total": 81264640 } }
→ { "type": "response", "id": "t1", "ok": true }
```

- **Sent by a code instruction's execute step**, at any point while it
  runs, outside its calls' order, naming one of the `signals` its use's
  `describe` declared ([The actions](#the-actions)), and `data`, an object
  of its fields. wrappa answers it, and the signal is triggered with it, as
  a watcher's `trigger` is ([Watching](#watching)).
- **It's not declared** beyond its signal, as how many triggers come, and
  when, is the work's own to know.
- **A signal its use didn't declare, or data that doesn't match its
  schema,** is answered with an `error`, and fails the step. Sent by
  another provider's step, it's answered with an `error` too.
- **It's never replayed**: a step restored from a layer runs nothing, so it
  sends nothing
  ([wrapp/states-and-signals.md § "Its signals"](../wrapp/states-and-signals.md#its-signals)).

### `call`: running an instruction

```json
← { "type": "request", "id": "c1", "action": "call",
    "instruction": "RUN", "options": [], "arguments": ["fc-cache -f SharedSupport/fonts"] }
→ { "type": "response", "id": "c1", "ok": true }
```

- **Each call must be the next one declared**, compared with the call as
  its use's `describe` declared it, not as wrappa planned it: its
  `instruction`, its `options` in order and its `arguments`, equal as JSON
  (a key's order aside). So the handler sends the call as it wrote it in
  `calls`, a relative path still relative and a scheme's path unresolved.
  One that differs is answered with an `error` and fails the step,
  showing both. Declared calls it never made fail the step when it answers.
- **It's run as planned**: wrappa runs the call as it planned it from that
  declaration when the build was planned, its paths resolved and its
  checks made then, not from the request.
- **A call is run by wrappa**, held to its own instruction's rules: an `ADD`
  to `ADD`'s, a `RUN` in `RUN`'s sandbox, not the handler's. It's part of
  the handler's step, and shows under it in the build's report.
- **The response** is `ok: true`, or `ok: false` with the call's `error` and
  `log`: `error` the call's failure as a build reports a step's, and `log`
  a list of the last lines it wrote. The handler may carry on after a
  failure or fail itself.

### `download`: getting a file

```json
← { "type": "request", "id": "d1", "action": "download", "path": "ftp://files.example.com/fonts/times.zip" }
→ { "type": "response", "id": "d1", "path": "/private/var/folders/…/step-7/tmp/downloads/times.zip" }
```

- **The path is one of its declared `downloads`**, in any scheme that
  downloads: `https://…`, or a registered one's (`ftp://…`). wrappa resolves
  it, as anywhere else, and downloads it with that scheme's handler.
- **Or, for a build step that declared `unlisted-downloads`, any URL.** This
  is for work that only finds out what it needs as it goes, such as a
  script it runs that fetches its own files. A URL is an `http` or `https`
  one, or a registered scheme's; a file of the Mac's, or another stage's
  (`stage://…`), is only ever downloaded as declared, whatever checksum the
  request carries (clarified 2026-12-10, as a handler's own checksum would
  otherwise let it read any file):

  ```json
  ← { "type": "request", "id": "d2", "action": "download",
      "path": "https://github.com/FunkyFr3sh/cnc-ddraw/releases/download/v7.0.0.0/cnc-ddraw.zip",
      "checksum": "sha256:f9640f69…239d6" }
  ```

  - **It's checked when it's asked for**, against the same rules as a
    declared one, so one the build doesn't allow fails the step then
    (`step-failed`, naming the path), rather than the plan, and is never
    fetched.
  - **The request may carry a `checksum`**, which pins it, as a declared
    download's does: it's checked, it's kept in the download cache, and the
    pin allows the request.
  - **A download that doesn't match its checksum is answered with an
    `error` that never holds the hash found**, declared or not, so a
    handler can't learn a file's hash by asking for it with a wrong one;
    the step's failure, wrappa's own, still shows it (clarified
    2026-12-10). Nor does anything else a handler is answered: a call
    whose instruction failed a checksum (an `ADD --checksum`, or another
    code instruction's download) is answered an `error` without it, and
    its `log` is its commands' lines, never wrappa's own text
    (clarified 2026-12-10).
  - **The step's key doesn't cover it**, as it couldn't be known when the
    step was keyed. The step is cached on what it was planned with, as a
    `RUN` that downloads is cached on its text
    ([isolation.md § "Programs' own requests"](../isolation.md#programs-own-requests)),
    so a cached step isn't run again when what it would download changes
    upstream. Building with the layer cache cleared or off runs it again.
- **It's asked for when it's wanted, in any order, or not at all.** A
  declared download it never asks for is fine: skipping what it turns out
  not to need is the point. One asked for twice is downloaded once in a
  step.
- **wrappa handles it as an `ADD` of the path**: a `checksum` declared with
  it is checked, a pinned one is kept in the
  [download cache](../building/caching.md#the-download-cache), and the
  request must be one the build allows
  ([isolation.md § "Requests wrappa makes"](../isolation.md#requests-wrappa-makes)).
- **A declared download's `headers` are sent with it**, to its URL's own
  origin only; the request names the path alone, and an unlisted download
  has none (clarified 2026-12-12;
  [A download's headers](#a-downloads-headers)).
- **A path of the Mac's is a download too**, read as an `ADD` reads it,
  in a build only. The handler asks for it as it declared it (`data/table.txt`,
  relative to the use's folder, or written in full, as `granted` has it), and
  wrappa checks it again as it's read (allowed, or pinned by its checksum,
  which is checked), then answers with a copy of the file, or of the folder,
  in the handler's `temp`, as for another stage's file. The source itself
  stays out of the handler's sandbox, and the step's key covers it as an
  `ADD`'s covers its source.
- **The response** is the `path` of the file or folder, in the handler's
  `temp`, or an `error`: the download failed, or its checksum didn't match.
  A downloaded file is named as an `ADD` names a download, the last segment
  of its URL's path, percent-decoded, or `download` when that gives no name
  a file can have (none, `.`, `..`, or one holding `/`), so a URL never
  leads the file out of `temp`.

## What it needs

What an execute step's work, or a download, reaches beyond the step's tree,
said when it's planned. wrappa checks each need against the isolation rules
when the build is planned, fails the plan for one they don't allow, and
shows them all in `wrappa plan`. What's on the Mac's file system, it builds
the step's sandbox from, so the handler reads what it said and nothing
more. The network it can't divide that way, so there it's the handler's
word.

| Need | Is | Allowed when |
| --- | --- | --- |
| `fs-access` | Files of the Mac's, outside the app, to read and run. Either `{ "path", "checksum"? }`, a file or folder; or `{ "program" }`, a program by path or by name on the search path, for wrappa to find what it needs: the program, its interpreter, their installations and the libraries they load ([isolation.md § "Programs a step uses"](../isolation.md#programs-a-step-uses)) | A `path`: the [rules for a path outside the app](../isolation.md#paths-outside-the-app), an allowed path, inside an input's path, or pinned by its `checksum`. A `program`: always, as a `RUN`'s `--uses` is |
| `network-access` | A URL it will request itself: `{ "url", "checksum"? }` | The [rules for a request wrappa makes](../isolation.md#requests-wrappa-makes) allow it: an allowed request, or beneath an input's URL. A `checksum` doesn't allow it, as wrappa never sees what the handler fetches, so can't check it (clarified 2026-12-11) |
| `downloads` | A path it may ask wrappa to download: `{ "path", "checksum"?, "headers"? }`. `headers` is an object of header name to text, sent with each request wrappa makes for it (clarified 2026-12-12; [A download's headers](#a-downloads-headers)) | As for an `ADD` of the path. `headers` only on an `http` or `https` URL wrappa downloads itself |
| `unlisted-downloads` | `true`: it may also ask wrappa to download URLs it can't list when it's planned, each checked as it's asked for (never a file of the Mac's or another stage's) ([`download`](#download-getting-a-file)) | Only in a build. In a launch it fails the plan, as a launch has no layer cache to keep what it fetched, and may be offline |
| `mounts` | Mounts placed in its tree before it starts and removed after, as a `RUN`'s `--mount` are: `{ "type": "store" \| "bind" \| "fetch", … }` | As for a `RUN`'s mount: a store declared (in a build, a cache or session store), a `bind` source allowed, a `fetch` pinned. Never in a launch, as a `RUN --mount` there isn't (`mount-type-not-at-launch`): each places something in the signed app |
| `stores` | Stores its work reaches itself, by their folders, rather than mounted in its tree: `{ "path", "write"?, "rebuild-on-contents-change"? }`. `path` is a [`store://` path](../wrapp/paths.md#store); `write`, `true` to write it as well as read it; `rebuild-on-contents-change`, `false` for a store whose changes don't change what the step writes | In a build, a cache or session store, never a kept one ([stores.md](../wrapp/stores.md)). In a launch, any store, which the launcher makes, checks and locks before the launch's first step, as it does any store a launch names |

- **Each need is written as the table says, or the plan fails**
  (`refused`): each a list of objects (`unlisted-downloads` `true` or
  `false`), each object with its fields as text (a `program` or a `path`
  for `fs-access`, a `path` for `downloads` and `stores`, a `url` for
  `network-access`), no field the table doesn't give it (a mount's
  settings are a `RUN`'s mount's, each checked as there), and a `checksum`
  written as `ADD --checksum`'s is, `sha256:<hex>`. An `fs-access` item giving both a `program` and a `path`
  has both checked, and its `path` is a file of the Mac's: one with a
  scheme is a `downloads` or `network-access` need. A store a `mounts` or `stores`
  need names is found where the use is, as a `RUN`'s mount there would
  find it.
- **A `downloads` or `mounts` need is checked as its `ADD` or `RUN` mount
  would be**: a `stage://` path has its stage planned, and built before the
  step (a download of one is answered with a copy in the handler's `temp`;
  a launch has none to fetch, so it fails the plan there); a download of a
  path of the Mac's is checked as an `ADD` of it, allowed or pinned, and
  fails the plan in a launch, where `ADD` isn't taken; a `bind` of a
  path of the Mac's that isn't there fails the plan (`file-missing`); a
  mount's `target` is a path in the app and a `store://` source's path stays
  in its store, or the plan fails (`refused`). A `bind` source or a
  download with a registered scheme (`tools://convert`) is resolved as an
  `ADD`'s source is, and the need records what it resolved to: a bind's
  source as the path it resolved to (clarified 2026-12-10); a download its
  scheme makes as written, with the scheme's program in the step's
  `handled-by`. A bind source its scheme would download fails the plan
  (`wrong-kind`), as a mount needs it in place. One with a scheme no
  registration names fails the plan (`undeclared-name`): it's never read as
  a relative path of the Mac's.
- **`granted`**, in `execute` and `download`, is its needs as checked, which
  its sandbox allows: a program's path as found, a mount's folder, a
  store's folder. Each need is as the plan records it (a relative path made
  absolute), with what was found added: an `fs-access` `program`'s
  `found`, its path on this Mac; a mount's and a `stores` need's `folder`,
  the folder in the tree or the store the work reaches. `tree` and `temp`
  are absolute paths with no trailing `/`. At launch, with no sandbox and
  no program looked for, only a `stores` need's `folder` is added
  ([At launch](#at-launch)).
- **A store a `stores` need names is used as a mount of it is**: locked
  while the work runs, and in a build, its identity and a fingerprint of
  what it holds in the step's key, the fingerprint left out when
  `rebuild-on-contents-change` is `false`
  ([building/layers.md](../building/layers.md)). That's for a store whose
  changes don't change what the step writes (a plugin or font cache, a
  sign-in whose tokens are refreshed), so the key stays the same while it
  changes. A handler that says so of a store that does change what it
  writes gets stale layers restored.
- **A `checksum` is checked before the step starts**: a file's SHA-256 of its
  bytes, a folder's [folder checksum](../wrapp/instructions.md#add). One
  that doesn't match fails the step before the handler runs. As
  everywhere in isolation, this guards against accidents: a file changed
  after it's checked isn't caught.
- **Its process has the network only when it declares `network-access`**,
  as a `RUN` has it only with `--network=default`, and then all of it, as
  `sandbox-exec` can refuse the network but not tell one host from another
  ([isolation.md § "Network access"](../isolation.md#network-access)). So
  one URL declared lets it reach any: a request it didn't declare isn't
  stopped once it has the network. It should still declare each URL it will
  reach, so that wrappa can refuse one this build doesn't allow before
  anything runs, with a reason, rather than the handler finding out halfway. A request it makes itself is cached
  on the step's key, as a `RUN`'s download is; one it has wrappa make is
  kept in the download cache when pinned.
- **It can always**: read and write its tree and its temporary folder, read
  its own implementation (with its shebang's interpreter, its installation
  and libraries) and the Mac's system files, and start
  macOS's programs and those its `fs-access` allows, which run in its
  sandbox with it. Its `PATH` is a `RUN`'s
  ([isolation.md § "The search path"](../isolation.md#the-search-path)). It
  can never write outside the app, but to the stores it mounts and those
  its `stores` need lets it write.
- **Calls need no needs**: each is run by wrappa under its own
  instruction's rules, and its own needs are its own.
- **A core module's handlers**, run inside wrappa, declare their needs the
  same way, and wrappa holds them to them in its own code instead of a
  sandbox.

### A download's headers

A `downloads` need may carry **`headers`** (clarified 2026-12-12), for a
server that answers an anonymous download only with one, such as a
container registry's blob, which needs `Authorization: Bearer QQ==`:

```json
"downloads": [ { "path": "https://ghcr.io/v2/callumgare/wine-mac-builds/cabextract/blobs/sha256:6f1e…",
                 "checksum": "sha256:6f1e…",
                 "headers": { "Authorization": "Bearer QQ==" } } ]
```

- **It's an object of header name to text**, or the plan fails
  (`refused`): each name an HTTP token (letters, digits and
  ``!#$%&'*+-.^_`|~``), each value text with no line break.
- **Only on an `http` or `https` URL wrappa downloads itself.** On a file
  of the Mac's, another stage's (`stage://`), or a path a registered scheme
  takes (an `http` or `https` one a registered scheme replaces included),
  the plan fails (`refused`), as nothing there would send them.
- **They're sent with each request wrappa makes for the download**, a
  retry or a resume included, the work asking for it by its path alone, as
  for any declared download. A header wrappa sets itself (`User-Agent`,
  `Accept-Encoding`, `Range`, `If-Range`) stays wrappa's.
- **They go only to the URL's own origin**, its scheme, host and port: a
  redirect within it keeps them, and one to another origin is followed
  without them, so a credential never follows a download elsewhere, such
  as to the signed URL of a CDN a registry hands its blobs to, which would
  refuse it or learn it.
- **They aren't in the step's key**: they say how a file is fetched, not
  what it is, as an `ADD`'s mirrors do, and a `checksum` pins what's
  fetched. One that isn't pinned is cached on its path, as a `RUN` that
  downloads is cached on its text
  ([building/layers.md § "Build layers"](../building/layers.md#build-layers)).
- **Only a declared download has them**: one asked for under
  `unlisted-downloads` is sent none.
- **They're in the plan as declared**, and so, for a launch's download, in
  the app's `launch.json`: `headers` are for what a server asks of anyone,
  not for a secret.

### The planning sandbox

While it answers `signature`, `describe`, `match` or `resolve`, the
process may read its own implementation and its interpreter's installation, the Mac's system
files, and what the build may read: its allowed paths and the paths its
inputs give, and for `match`, the archive it's given. It has no network, as
its answers must depend on its requests alone, and writes nothing but its
own temporary folder, which is its `HOME` and `TMPDIR`, and its working
folder. It may run macOS's own programs (`/usr/bin/curl`, `/bin/sh`), as
reading and running them reaches nothing beyond what's above: without the
network, `curl` fails as any program would. A file it can only reach by
pinning is out of its reach until it's built, but for the archive a
`match` is given: that's read wherever it is (a file of the Mac's only its
checksum pins, a download in the step's temporary folder when built), and
one only a checksum pins is given only once wrappa has checked it, while
planning or before its step starts; one that doesn't match is left for its
step, which fails it (clarified 2026-12-10).

## Processes

**How many processes wrappa uses is its own choice, and may change.** It
may start one for every request, keep one for a whole build or launch, or
anything between, and it may end one and start another between any two
requests, as it finds faster. So a handler must be written for all of them
from the start:

- **Each answer, and each step, depends on its request alone.** Nothing
  carried from one request to the next may change what a later one does:
  not a value remembered, a file left in a temporary folder, or a working
  folder changed. A cache that only saves time (a catalogue read once and
  kept) is fine, as long as a fresh process would do the same with it
  empty.
- **wrappa sends one request at a time.** It sends a request only once the
  process has answered the last, so a process never has two in hand, but
  for `unwatch`, which is sent to the process still handling its `watch`
  ([Watching](#watching)). Requests while planning may come in any order.
- **An asking action has a time limit**: `hello`, `signature`,
  `describe`, `match` and `resolve` must each be answered within a minute.
  A program's first run takes part of that: macOS checks a new executable
  before it runs, which a busy Mac can take a while over, so a `hello` that
  isn't answered says so. One that isn't answered is ended, as below, and
  the lint or plan fails, naming the handler and the action. `execute`, `download`, `watch`
  and a tool's `run` have none, as they do work, which may take long, and
  end when the build or launch is interrupted; `stop` and `unwatch` have
  their own ([Stopping a started process](#stopping-a-started-process),
  [Watching](#watching)).
- **Steps may run in parallel, but never in one process.** wrappa may one
  day run steps side by side: in a multi-stage build, a stage's steps before
  an `ADD stage://…` while the stage it adds from is built, where the two
  share no state or signal
  ([execution-model.md](../execution-model.md)). Two uses of a
  handler may then run at once, each in a process of its own. Those
  processes may share a cache that only saves time, outside the tree and
  temporary folder, only as safely as any two programs can.
- **A process waits for its next request** once it's answered one, and
  exits when wrappa closes its end of descriptor 3. One that exits between
  requests fails nothing: wrappa starts another for the next, as it does
  when a request can't be sent because the process has just closed its
  end. One that exits with a request unanswered, or a declared call not
  made, fails its step.
- **A process's sandbox fits each request it's sent.** wrappa sends one to
  a running process only when that process's sandbox allows what the
  request needs (an asking action the planning sandbox's, a step its own),
  and starts another otherwise; the handler needn't care which.
- **wrappa ends a process** by closing its end of descriptor 3, then, if
  it hasn't exited two seconds later, `SIGTERM`, then `SIGKILL` ten seconds
  after that, when it has no more for it, when its step is cancelled
  (`wrappa build` interrupted), when it takes longer than its time limit,
  or when it breaks the protocol. The signals go to the process's session,
  so what it started ends with it: what's left of the session once the
  process has exited, even by itself, is sent `SIGTERM`, then `SIGKILL`
  once the same ten seconds have passed. A process that closes its end of
  descriptor 3 with a request unanswered, and hasn't exited two seconds
  later, fails it as if it had exited.

wrappa may, for now, start one process for each step and keep one for the
whole plan; nothing promises it stays that way.

## At launch

In a [`LAUNCH` block](../wrapp/instructions.md#the-block-form), the app's
launcher speaks the same protocol as a build, in the `launch` phase:

- **A use isn't planned again.** It was planned once, when the app was
  built, with `used-in` `launch`, on the Mac that built it. The launcher
  sends `execute` for each execute step, with what that planning gave: its
  input, needs and calls, unchanged. Only what's known at launch alone is
  filled in: `tree`, `temp`, and the values below.
- **A value only a launch knows is filled in.** When the use was planned,
  an option or argument reading a state, a store's folder, a trigger's
  data or a process was sent as `{ "unknown": "<its source text>" }`, as in
  [the `lint` phase](#the-lint-phase). Wherever the planned `input` holds
  one, the launcher replaces it with the value as it stands when the app
  reaches the step, so the handler's work sees `"Resources/game/settings/drift.ini"`
  where it planned with `{ "unknown": "${state.settings-file}" }`. Its
  statements, needs and calls were fixed when it was planned, and can't
  depend on it; an instruction statement or call holding an unknown fails
  the plan. Only a launch's use is sent unknowns: in a build every value is
  known, and an object of that shape in a statement is the handler's own data, kept as it is.
- **The plan records what each unknown reads**, as the launcher reads no
  `.wap` file: each execute step's `unknowns` pair the source text with its
  expression, in the plan's own form
  ([building/planning.md § "Its schema"](../building/planning.md#its-schema)).
  The launcher replaces every object in `input` that's exactly
  `{ "unknown": <text> }`, at any depth, with the value of the expression
  recorded for that text. Two with the same text are the same value, as
  the same text reads the same thing at one step.
- **A declared download is fetched as a launch's own**: it was checked
  against the build's rules when the use was planned, and isn't checked
  again. One pinned by a `checksum` is checked against it, and kept in the
  [download cache](../building/caching.md#the-download-cache) of the Mac
  opening the app, so it's fetched once; one that isn't is fetched each
  time it's asked for. It's downloaded by its scheme's handler, sent
  `download` in the `launch` phase, or by wrappa's own for `https://`,
  with its `headers`, as in a build (clarified 2026-12-12).
- **`tree` is the app's `Contents/`**, which the handler must not write to;
  it writes to a store through the store's folder, given in its input.
- **There's no sandbox** ([isolation.md § "At launch"](../isolation.md#at-launch)):
  `granted` is still what it declared when the app was built, as the plan
  recorded it, with what only the launch knows added as in a build: each
  `stores` need's `folder`, in the store as the launch opened it (made, for
  one it writes). The launcher still answers only declared calls and
  downloads (a launch can't declare `unlisted-downloads`).
- **A path scheme's `resolve`** is sent in `launch` only for a path only a
  launch knows, one read from a state a launch's `ON` sets. (In a build,
  every state is known when planned, as a build's `ON` only triggers
  signals.) The app's copy of its program is asked, as for `download`, a
  process of its own for the one request, with the `context` the plan
  would have sent there (`used-in` `launch`, its `folder`); the plan
  records the schemes visible where the path is written in the statement's
  `path-schemes`
  ([building/planning.md § "Its schema"](../building/planning.md#its-schema)),
  and the launcher resolves through them as the plan does: `--match` and
  `--to` itself, a chain in turn, an endless one an error. An answer that's
  the scheme's own fails the step, as a launch downloads only what its work
  declared
  ([wrapp/paths.md § "Where a path can have a scheme"](../wrapp/paths.md#where-a-path-can-have-a-scheme);
  clarified 2026-12-10).
- **A path scheme's `download`** is sent in `launch` for a download a
  launch's work declared in a scheme the scheme's program resolved to its
  own when the build was planned. The app holds that program too, and the
  plan names it in the execute step's `handled-by`; what it writes is then
  the launch's, checked and cached as any download is. The needs its
  `resolve` answered are granted as planned, as a build grants them: its
  declared calls are run, and its declared `downloads` fetched as a
  launch's own (clarified 2026-12-11).
- **A failed step fails the launch**: an `error` shows the error window with
  its text ([app-runtime.md § "The error window"](../app-runtime.md#the-error-window)),
  and the statements after it, the game included, don't run. It isn't a
  command's failure, so the launcher exits 1
  ([app-runtime.md § "When a launch ends"](../app-runtime.md#when-a-launch-ends)).
  What the handler writes to stderr while it works goes to the launch's
  log, line by line.

## Examples

### A code instruction

```dockerfile
REGISTER INSTRUCTION install-fonts tools/install-fonts

STAGE game FROM install
  INSTALL-FONTS --fonts=["arial", "times"]
END
```

When the build is planned:

```json
→ { "type": "hello", "protocols": ["wrappa-extension/1"] }
← { "type": "hello", "protocol": "wrappa-extension/1" }
→ { "type": "request", "id": "f1", "provider": "instruction", "action": "describe", "phase": "plan",
    "name": "INSTALL-FONTS", "instruction": "INSTALL-FONTS", "options": [ { "name": "fonts", "value": ["arial", "times"] } ], "arguments": [],
    "context": { "used-in": "build", "stage": "game", "folder": "/Users/me/drift",
                 "platform": { "arch": "arm64" }, "states": {} } }
← { "type": "response", "id": "f1",
    "statements": [ { "execute": { "fonts": ["arial", "times"] }, "label": "rewrite font table",
                 "needs": { "fs-access": [ { "path": "/Library/Fonts/fonts.table", "checksum": "sha256:…" } ],
                            "downloads": [ { "path": "https://example.com/arial.zip", "checksum": "sha256:4c13…" },
                                           { "path": "https://example.com/times.zip", "checksum": "sha256:9a1f…" } ] },
                 "calls": [ { "instruction": "RUN", "options": [], "arguments": ["fc-cache -f SharedSupport/fonts"] } ] } ] }
```

When it's built:

```json
→ { "type": "request", "id": "f2", "provider": "instruction", "action": "execute", "phase": "build",
    "name": "INSTALL-FONTS", "input": { "fonts": ["arial", "times"] },
    "tree": "/private/var/folders/x7/…/wrappa/build-91c2/game/Contents",
    "temp": "/private/var/folders/x7/…/wrappa/build-91c2/step-7/tmp",
    "granted": { "fs-access": [ { "path": "/Library/Fonts/fonts.table" } ] } }
← { "type": "request", "id": "d1", "action": "download", "path": "https://example.com/arial.zip" }
→ { "type": "response", "id": "d1", "path": "/private/var/folders/x7/…/step-7/tmp/downloads/arial.zip" }
← { "type": "request", "id": "d2", "action": "download", "path": "https://example.com/times.zip" }
→ { "type": "response", "id": "d2", "path": "/private/var/folders/x7/…/step-7/tmp/downloads/times.zip" }
      (it unpacks the fonts into the tree and rewrites its copy of fonts.table, then:)
← { "type": "request", "id": "c1", "action": "call",
    "instruction": "RUN", "options": [], "arguments": ["fc-cache -f SharedSupport/fonts"] }
→ { "type": "response", "id": "c1", "ok": true }
← { "type": "response", "id": "f2" }
```

A call it didn't declare, and a failure:

```json
← { "type": "request", "id": "c2", "action": "call", "instruction": "RUN", "options": [], "arguments": ["rm -rf SharedSupport/fonts/cache"] }
→ { "type": "response", "id": "c2", "error": "INSTALL-FONTS declared no call after RUN fc-cache -f SharedSupport/fonts" }

← { "type": "response", "id": "f2", "error": "fonts.table has no entry for \"times\"" }
```

Used where it can't be:

```json
→ { "type": "request", "id": "f3", "provider": "instruction", "action": "describe", "phase": "plan",
    "name": "INSTALL-FONTS", "instruction": "INSTALL-FONTS", …, "context": { "used-in": "launch", … } }
← { "type": "response", "id": "f3", "error": "INSTALL-FONTS can only be used in a build" }
```

### A path scheme that resolves from a state

```dockerfile
USE wine
STAGE game FROM wine::macfixes-11.23-build4
  WINE::PREFIX --create
  WINE::DRIVE d SharedSupport/patches
  ADD patch.exe D:\patch.exe
END
```

`WINE::DRIVE` links a drive to its folder, never copying it, and records it
in the module's `drives` state, which the scheme's `resolve` reads, so
`D:\…` resolves from the next line. Both are the module's handlers, so both
name the state `drives`, though the importer reads it as
`${wine::state.drives}`, as a stage built `FROM wine::macfixes-11.23-build4` inherits the
module stage's states under the module's name
([wrapp/blocks-and-scope.md § "Finding a name"](../wrapp/blocks-and-scope.md#finding-a-name)).

```json
→ { "type": "request", "id": "r1", "provider": "instruction", "action": "describe", "phase": "plan",
    "name": "DRIVE", "instruction": "WINE::DRIVE", "options": [], "arguments": ["d", "SharedSupport/patches"],
    "context": { "used-in": "build", "stage": "game",
                 "states": { "drives": {} }, … } }
← { "type": "response", "id": "r1",
    "statements": [ { "execute": { "letter": "d", "folder": "SharedSupport/patches" }, "label": "record drive D:" } ],
    "sets": { "drives": { "d": "SharedSupport/patches" } } }

→ { "type": "request", "id": "r2", "provider": "path-scheme", "action": "resolve", "phase": "plan", "name": "wine",
    "path": "wine://D:\\patch.exe", "use": "app",
    "context": { "states": { "drives": { "d": "SharedSupport/patches" } }, … } }
← { "type": "response", "id": "r2", "path": "SharedSupport/patches/patch.exe" }
```

A drive it doesn't have:

```json
→ { "type": "request", "id": "r5", "provider": "path-scheme", "action": "resolve", "phase": "plan", "name": "wine", "path": "wine://E:\\x", … }
← { "type": "response", "id": "r5", "error": "there's no drive E:; add one with WINE::DRIVE e <folder>" }
```

### A command runner

```dockerfile
# Part of a module for Wine
REGISTER COMMAND-RUNNER --match=^wine\s tools/wine-runner
```

```dockerfile
RUN wine "C:\setup.exe" /S
RUN --uses=osascript wine --until-window "C:\Drift\drift.exe"
```

The first is rewritten. The runner reads the command its own way, keeping
the `\`, and quotes it for the shell:

```json
→ { "type": "request", "id": "w1", "provider": "command-runner", "action": "resolve", "phase": "plan",
    "command": "wine \"C:\\setup.exe\" /S", "context": { "used-in": "build", … } }
← { "type": "response", "id": "w1",
    "command": "SharedSupport/wine/bin/wine 'C:\\setup.exe' /S" }
```

The second it handles itself, as running a program until its window opens
is work of its own:

```json
→ { "type": "request", "id": "w2", "provider": "command-runner", "action": "resolve", "phase": "plan",
    "command": "wine --until-window \"C:\\Drift\\drift.exe\"", "context": { … } }
← { "type": "response", "id": "w2", "handle": true }

→ { "type": "request", "id": "w3", "provider": "command-runner", "action": "describe", "phase": "plan",
    "command": "wine --until-window \"C:\\Drift\\drift.exe\"",
    "options": [ { "name": "uses", "value": "osascript" } ], "context": { … } }
← { "type": "response", "id": "w3",
    "statements": [ { "execute": { "exe": "C:\\Drift\\drift.exe", "until": "window" },
                 "label": "run drift.exe until its window opens",
                 "needs": { "fs-access": [ { "program": "osascript" } ] } } ] }
```

### A path scheme that downloads

```dockerfile
REGISTER PATH-SCHEME ftp tools/ftp
ADD --checksum=sha256:… ftp://files.example.com/drift/patch.zip Resources/
```

```json
→ { "type": "request", "id": "p1", "provider": "path-scheme", "action": "resolve", "phase": "plan", "name": "ftp",
    "path": "ftp://files.example.com/drift/patch.zip", "use": "source", "context": { … } }
← { "type": "response", "id": "p1", "path": "ftp://files.example.com/drift/patch.zip",
    "needs": { "network-access": [ { "url": "ftp://files.example.com/drift/" } ] } }

→ { "type": "request", "id": "p2", "provider": "path-scheme", "action": "download", "phase": "build", "name": "ftp",
    "path": "ftp://files.example.com/drift/patch.zip",
    "temp": "/private/var/folders/x7/…/step-4/tmp",
    "granted": { "network-access": [ { "url": "ftp://files.example.com/drift/" } ] } }
← { "type": "response", "id": "p2", "path": "/private/var/folders/x7/…/step-4/tmp/patch.zip" }
```

wrappa then checks the file against `--checksum`, keeps it in the download
cache, and adds it.

### An unpacker that recognises its own archives

The archive is only there once the build has downloaded it, so `match` and
`describe` are sent in the `build` phase:

```json
→ { "type": "request", "id": "u1", "provider": "unpacker", "action": "match", "phase": "build",
    "file": "/private/var/folders/x7/…/step-6/tmp/data.cab", "name": "data.cab" }
← { "type": "response", "id": "u1", "matches": true }

→ { "type": "request", "id": "u2", "provider": "unpacker", "action": "describe", "phase": "build",
    "source": "/private/var/folders/x7/…/step-6/tmp/data.cab", "destination": "Resources/data/", "context": { … } }
← { "type": "response", "id": "u2",
    "statements": [ { "execute": { "cab": "/private/var/folders/x7/…/step-6/tmp/data.cab", "to": "Resources/data/" },
                 "needs": { "fs-access": [ { "program": "cabextract" } ] } } ] }

→ { "type": "request", "id": "u3", "provider": "unpacker", "action": "execute", "phase": "build",
    "input": { "cab": "/private/var/folders/x7/…/step-6/tmp/data.cab", "to": "Resources/data/" },
    "tree": "…/game/Contents", "temp": "…/step-6/tmp",
    "granted": { "fs-access": [ { "program": "/opt/homebrew/bin/cabextract" } ] } }
← { "type": "response", "id": "u3" }
```

### A launch-only instruction

A launch-only instruction that fits the game's resolution to the display
the app is opened on:

```dockerfile
STORE settings
REGISTER INSTRUCTION fit-resolution tools/fit-resolution

LAUNCH
  FIT-RESOLUTION --file="${store.settings}/drift.ini"
  RUN Resources/game/drift --config="${store.settings}/drift.ini"
END
```

When the app is built, it's planned for a launch:

```json
→ { "type": "request", "id": "p1", "provider": "instruction", "action": "describe", "phase": "plan",
    "name": "FIT-RESOLUTION", "instruction": "FIT-RESOLUTION",
    "options": [ { "name": "file", "value": { "unknown": "${store.settings}/drift.ini" } } ],
    "arguments": [], "context": { "used-in": "launch", … } }
← { "type": "response", "id": "p1",
    "statements": [ { "execute": { "file": { "unknown": "${store.settings}/drift.ini" } },
                 "label": "fit resolution" } ] }
```

Each time the app is opened, the launcher runs its step:

```json
→ { "type": "hello", "protocols": ["wrappa-extension/1"] }
← { "type": "hello", "protocol": "wrappa-extension/1" }
→ { "type": "request", "id": "l1", "provider": "instruction", "action": "execute", "phase": "launch",
    "name": "FIT-RESOLUTION", "input": { "file": "/Users/me/Library/Application Support/com.example.drift/stores/settings/contents/drift.ini" },
    "tree": "/Applications/Drift.app/Contents",
    "temp": "/private/var/folders/…/T/wrappa-launch-4f1c/l1",
    "granted": {} }
← { "type": "response", "id": "l1" }
```

`tree` is where the app is, which it reads but doesn't write. The launcher
filled in the store's folder, which the handler planned without, and it
writes the settings there.
