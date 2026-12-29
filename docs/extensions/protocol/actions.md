# Protocol: what wrappa asks

What wrappa asks a [handler program](../executable-handlers.md) in the extension
protocol, `wrappa-extension/1`: each action, what it's sent and what it's
answered with. How the messages travel is in
[messages and processes](messages.md), and what a handler may ask wrappa for
in [what a handler asks for](needs.md).

## The actions

| Provider | Action | Phase | [Asked](../executable-handlers.md#when-its-asked) | Properties | Response |
| --- | --- | --- | --- | --- | --- |
| `instruction` | `signature` | `lint` | once for each implementation and name, before any use is checked, and again only when its executable changes | `name` | `signature` ([Signatures](#signatures)) |
| `instruction` | `describe` | `lint` or `plan` | for each use of the instruction | `instruction`, `options`, `arguments`, `context`, and `process` for a use run as a process | in `plan`: `statements`, and optionally `sets`, `returns` and `warnings`; in `lint`: [a check's answer](#the-lint-phase) |
| `instruction` | `execute` | `build` or `launch` | when one of its execute steps runs | `input`, `tree`, `temp`, `granted` | nothing, or `error` |
| `unpacker` | `match` | `plan`, or `build` for an archive only a build has | when an archive can be read, if it's registered without `--extension` or `--magic` | `file`, `name` | `matches`: `true` or `false` |
| `unpacker` | `describe` | the same as `match`'s | once it's chosen | `source`, `destination`, `context` | `statements` |
| `unpacker` | `execute` | `build` | when one of its execute steps runs | `input`, `tree`, `temp`, `granted` | nothing, or `error` |
| `path-scheme` | `resolve` | `lint` or `plan`, or `launch` for a path only a launch knows | for each path that might be its own, if it's registered without `--match` and `--to` | `path`, `use`, `context` | `path`: the path, or `null` for one that's not its own ([Resolving](#resolving)) |
| `path-scheme` | `download` | `build` or `launch` | when a path it resolved to its own scheme is read | `path`, `temp`, `granted` | `path`: the file or folder it wrote in `temp` |
| `editor` | `describe` | `lint` or `plan` | for each `EDIT` given its options | `target`, `options`, `create`, `context` | in `plan`: `statements`, and optionally `sets` and `warnings`; in `lint`: [a check's answer](#the-lint-phase) |
| `editor` | `execute` | `build` or `launch` | when one of its execute steps runs | `input`, `tree`, `temp`, `granted` | nothing, or `error` |
| `command-runner` | `resolve` | `lint` or `plan` | for each `RUN`'s command, if it's registered without `--match` or its `--match` matches | `command`, `context` | `command`: a rewritten one, or `null` for one that's not its own; or `handle: true` ([Running a command](#running-a-command)) |
| `command-runner` | `describe` | `lint` or `plan` | for a command it answered `handle: true` for | `command`, `options`, `context`, and `process` for a command run as a process | in `plan`: `statements`, and optionally `warnings`; in `lint`: [a check's answer](#the-lint-phase) |
| `command-runner` | `execute` | `build` or `launch` | when one of its execute steps runs | `input`, `tree`, `temp`, `granted`, and `time-left` for a build's `RUN` given `--timeout` ([Running a command](#running-a-command)) | nothing, or `error` |
| `command-runner` | `stop` | `build` or `launch` | when a process a `RUN --detach` started, whose step gave `stop`, is to be stopped | `input` (the step's `stop`), `pid` | nothing once it has ended, or `error` ([Stopping a started process](#stopping-a-started-process)) |
| `mount-type` | `signature` | `lint` | once for each implementation and name, as an instruction's is | `name` | `signature`: its `settings`, `used-in` and `replaces-target` ([Mount types](#mount-types)) |
| `mount-type` | `describe` | `lint` or `plan` | for each mount of the type, and again where a `MOUNT`'s is removed | `settings`, `context`, and `part: "remove"` for its removal ([Mount types](#mount-types)) | in `plan`: `place`, `remove` and `writes`, and optionally `warnings`; in `lint`: [a check's answer](#the-lint-phase) |
| `mount-type` | `execute` | `build` or `launch` | when one of its place or remove steps runs | `input`, `tree`, `temp`, `granted` | nothing, or `error` |
| `tool` | `signature` | `lint` | once for each implementation and name, as an instruction's is | `name` | `signature`: its `options`, `arguments` and `returns` ([Tools](#tools)) |
| `tool` | `run` | `tool` | when it's run, by `wrappa module` or the Swift API | `options`, `arguments`, `params`, `temp` | `value`, or `error` |
| `watchable` | `signature` | `lint` | once for each implementation and name, as an instruction's is | `name` | `signature`: its `arguments`, its `fields` and its `needs` ([Watching](#watching)) |
| `watchable` | `watch` | `build` or `launch` | each time a signal or an `ON` whose watcher it is is [armed](../../glossary.md#armed) | `arguments`, `context`, and `process` for one in a `WITH` | nothing, once wrappa has sent `unwatch`; or `error` |
| `watchable` | `unwatch` | `build` or `launch` | when that signal is disarmed | `watch`, the `watch` request's `id` | nothing |

- **`describe` turns a use into statements; `execute` does a step's work.** The
  pair is the same for every provider.
- **`signature`, `describe`, `match` and `resolve` only ask**: they run in
  [the planning sandbox](needs.md#the-planning-sandbox), and their answer depends on
  the request alone, so wrappa may cache it, keyed on the handler's hash and
  the request (`id` aside). `signature`'s request differs only in its
  `name`, so its answer is cached against the implementation's checksum,
  the provider and the `name` ([Signatures](#signatures)). `execute`
  and `download` do work, each in the sandbox its needs make in a build
  ([What it needs](needs.md#what-it-needs)); at launch nothing is sandboxed
  ([At launch](messages.md#at-launch)).
- **The phase is when a request is sent, not what it may do.** `resolve` in
  `launch` answers from the same request as in `plan`, but, as everything
  at launch, unsandboxed.
- **`context`** is the [request context](../../glossary.md#extension-request-context):
  what an asking action may depend on, about the place it's asked about:
  - **`used-in`**: where the statements it gives will run. It's `launch` where
    the [body context](../../glossary.md#body-context) is a launch's or a
    launch's `ON` body's, planned when the app is built, and `build` in any
    other. In a `REGISTER` block, it's from where that handler is used. A
    handler refuses a use it can't do there
    ([executable-handlers.md § "Where it can be used"](../executable-handlers.md#where-it-can-be-used)).
  - **`stage`**: the stage the use is planned in, by its name, or `null`
    at the top level and in a launch.
  - **`folder`**: the folder a relative path of the Mac's
    is in, that of the file the use is written in (the `.wap` file's, or a
    module's), whoever registered the handler. A relative path of the
    Mac's in the statements and calls it answers with is read from there too,
    as if written at the use. A relative path in the app needs nothing:
    it's from the tree's `Contents/`, as everywhere.
  - **`platform`**: the Mac's facts, as `${platform.…}` gives them.
  - **`vars`**: the variables as they stand at that step.
  - **`alive`**: a list of the processes started and alive at that step,
    and of the mounts in place, in the order they were started or mounted
    ([wrapp/processes-and-mounts.md](../../wrapp/processes-and-mounts.md)).
    Each process is its `as` (the name `AS` gave it, or `null`), its
    `command`, and `by-this-handler`, whether a use of this instruction
    started it. Each mount is its `as` and its `target`: its target as
    written in the app at build, and, for a module's type, its `target`
    setting, or `null` for a type with none. A runner uses `alive` to allow
    what a step needs to reach a process it runs.
- **`platform`, `vars` and `alive` are sent in a build's `plan` phase
  only**, as a launch's are known only when it's reached. These are the
  exceptions:
  - **A module's handler is sent `vars` in a launch's `plan` phase**: its own
    module's variables, at their values where the launch starts, the build's end.
    Only the module's own handlers set them, so they're known when planned
    ([wrapp/variables-and-signals.md § "Known when planning"](../../wrapp/variables-and-signals.md#known-when-planning)).
    So a module's launch use reads what its build use set, as
    `ROSETTA::REQUIRE` does. Its path scheme's `resolve` in the `launch` phase
    is sent the same.
  - **An unpacker chosen when built is sent all three** in the `build` phase,
    as the plan would have sent them.
  - **A command runner's `execute` in the `launch` phase is sent
    `context.alive`** as it is when the request is sent, its processes only,
    for `belongs-to` to name one by.
  - **An editor's or a mount type's `execute` in the `launch` phase is sent it
    the same way**, as each is told what's alive when its step runs. There,
    it's sent with the mounts of a module's type in place too.
- **A use's `options`** are in the order written, each a `name` and, if it
  was given one, a `value`. Order is kept, and repeats are separate entries,
  as an option's meaning can depend on both (`ADD`'s `--unpack`). The
  options wrappa handles itself, `--timeout`, `--detach` and `AS <name>`, aren't
  among them: a use run as a process is given **`process`** instead,
  `{ "started-by": "RUN" | "instruction" }`, with `"detached": true` and
  `"as"` (its name after `AS`, or `null`) for a `RUN --detach`
  ([`started`](needs.md#started-the-processs-program)). **`arguments`** are as
  written. `${…}` is already substituted in both.
- **`sets`**, from an instruction's or an editor's `describe` in `plan`, is the new values
  of variables, as if a `SET` for each were written after its statements: each a
  variable declared where it's used, by its name alone. A module's variable
  (`steam::mode`) is set only by its own module's handlers, as a `SET`
  can't change one
  ([wrapp/variables-and-signals.md § "Variables"](../../wrapp/variables-and-signals.md#variables)).
  Where there's no tree, a use with an execute step is skipped, and its
  `sets` with it
  ([execution-model.md § "The top level and the tree"](../../execution-model.md#the-top-level-and-the-tree)).
- **`warnings`**, from an instruction's `describe` in `plan`, is a list of
  strings, each shown in the plan's `warnings` at the use's line as
  `handler-warning`, failing nothing, as in [the `lint` phase](#the-lint-phase).
  The wine module, for one, warns of DXMT and DXVK on a version without
  `view-layer`. A skipped use's are dropped with its `sets`.
  A command runner's, an editor's and a mount type's `describe` may answer
  `warnings` too, shown at the `RUN`'s, `EDIT`'s or mount's line
  the same way. The wine module's runner, for one, warns of launch options
  whose helpers aren't built. A core module's warning may be
  `{"check": <id>, "message": <text>}` instead, shown with that check and
  message, as its refusal's `check` is: the wine module's
  `registry-edit-owned-at-launch`, for one. A third party's is always
  `handler-warning`.
- **`returns`**, from an instruction's `describe` in `plan`, is the
  statement whose [handle](../../glossary.md#handle) the use returns, by its
  position in `statements`, counting from 0: `"returns": 0`. It's given when,
  and only when, the instruction's signature says it returns one, and that
  statement must make
  a handle of the kind the signature gives; the line using it names the
  handle with `AS`
  ([extension-points.md § "REGISTER INSTRUCTION"](../extension-points.md#register-instruction)).
- **A variable is named as it is where the handler was registered**,
  in `context.vars` and `sets`: a module's handler names its own
  module's by their short names
  ([executable-handlers.md § "When the build is planned"](../executable-handlers.md#when-the-build-is-planned)).

- **What an editor's `describe` is sent**:
  - **`target`**: the path in the app as a plan writes one, from `Contents/`
    (a glob as written), once any path scheme has resolved it. It's the
    `EDIT`'s, or the editor's default. In a launch, one written `store://…` is
    sent as written, and a target known only when
    reached is `{ "unknown": "<its source text>" }`, which its execute steps'
    input may carry for the launcher to fill in
    ([At launch](messages.md#at-launch)).
  - **`options`**: each option as `{ "name", "value" }` (no `value` for one
    given bare), in the order written, a repeat a separate entry.
  - **`create`**: `true` or `false`, whether `--create` was given.
  - **`context`**, as above. An editor is registered under no name, so its
    requests carry no `name`.
- **An unpacker chosen when built is asked `describe` in the `build` phase**,
  its `context` as the plan would have sent it. It's chosen before its step
  starts where the archive can be had then: fetched while looking for a layer,
  downloaded into the download cache by its checksum, a file of the Mac's, or
  another stage's. An archive inside another, or one a registered scheme
  downloads, is read only as the step unpacks it. The unpacker may answer only
  execute steps, needing only `fs-access` and `network-access`, each checked as
  a plan checks it ([What it needs](needs.md#what-it-needs)). Anything else,
  `calls` included, fails the step.

### Example: an unpacker that recognises its own archives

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
    "granted": { "fs-access": [ { "program": "cabextract", "found": "/opt/homebrew/bin/cabextract" } ] } }
← { "type": "response", "id": "u3" }
```

## Statements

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
  `EDIT`, `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`, `TRIGGER`, `APP`), or
  a custom instruction in the handler's scope, so a use can make a process
  or a mount and return it
  ([executable-handlers.md § "What it may call"](../executable-handlers.md#what-it-may-call)).
  Its options' and arguments' values keep their JSON kinds, whatever the
  slot: the text `"123"` stays text, where a word `123` would be read as a
  number ([wrapp/types.md § "A value in a word"](../../wrapp/types.md#a-value-in-a-word)).
  The number `3` or the list `["a"]` stays a number or a list, so a
  slot of text given one fails the plan as it would in the `.wap` file.
  A statement has no `WITH`: a `RUN`'s mounts are its `mount` options, one
  each, an object of the mount's `type` and settings
  (`{ "name": "mount", "value": { "type": "store", "source": "work", "target": "w" } }`),
  as a command runner is given them. A `.wap` file can't write that option.
  A `RUN`'s command is run exactly as given, or the statement is
  refused (`refused`). It's refused when its command is one a `.wap` file
  line wouldn't hand on as it is
  ([wrapp/syntax.md § "A raw command"](../../wrapp/syntax.md#a-raw-command)).
  A line can't write a command that starts with what reads as an option
  (`--network=host …`), ends with what reads as a name (`… AS server`) or
  with a `\`, or starts or ends with a blank.
  One that uses the instruction it's a statement of, directly or through others,
  fails the plan, as a custom instruction that uses itself does
  ([execution-model.md § "What may be computed when"](../../execution-model.md#what-may-be-computed-when)).
- **An execute step** gives:
  - **`execute`**: the input wrappa will send the same provider's `execute`
    (any JSON). A step has no name: a handler with several kinds of work
    says which in its input.
  - **`label`**, optionally: what `wrappa plan` and the build's report call
    it.
  - **`needs`**: what its work will reach outside its tree
    ([What it needs](needs.md#what-it-needs)).
  - **`calls`**: the instructions it will ask wrappa to run, in order, each
    fully planned ([`call`](needs.md#call-running-an-instruction)).
  - **`process`**: `true` on the one step of a use given `process`, which is
    the process.
  - **`ready`**: `true`, for a `RUN --detach`, if its work will send
    [`ready`](needs.md#ready-the-process-is-ready). Without it, the process is ready
    once `started` is sent.
  - **`stop`**, for a `RUN --detach`: the input wrappa sends the same handler's
    `stop` when the process is to be stopped (any JSON). Without it, wrappa
    stops the process itself.
- **Each is a statement of the plan**, a step among them kept as a layer.
  Statements given for an unpacker are part of the step that unpacks.
- **Each is where the use is**: a relative path of the Mac's in it is
  read from the use's file's folder, `context.folder`. In a build's plan,
  it has `origin`, naming the use and the handler, and no `at`, and its
  runs are `in` the use's
  ([formats/plan.md § "Statements"](../../formats/plan.md#statements)).
  In a launch, its node's `at` is the use's line, its `via` gaining the
  instruction, as a block custom instruction's statements' does
  ([formats/plan.md § "A launch's nodes"](../../formats/plan.md#a-launchs-nodes)).

### Example: a code instruction

```wrapp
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
    "context": { "used-in": "build", "stage": "game", "folder": "/Users/me/windows-game",
                 "platform": { "arch": "arm64", "macos": "15.7" }, "vars": {}, "alive": [] } }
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
    "granted": { "fs-access": [ { "path": "/Library/Fonts/fonts.table", "checksum": "sha256:…" } ],
                 "downloads": [ { "path": "https://example.com/arial.zip", "checksum": "sha256:4c13…" },
                                { "path": "https://example.com/times.zip", "checksum": "sha256:9a1f…" } ] } }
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

## Signatures

A code instruction's [signature](../../glossary.md#signature) is asked of its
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
  [the planning sandbox](needs.md#the-planning-sandbox), and wrappa caches its
  answer against the implementation's checksum, the provider and the
  `name`, so it's asked again only when the program changes. The cache is
  in memory, for as long as the `Wrappa` that asked lives (one run of a
  CLI command), and kept in no file.
- **`options` and `arguments` are schemas** in the
  [schema language](../../wrapp/types.md)'s JSON form, a strict subset of
  JSON Schema 2020-12: each keyword means what JSON Schema says, and one
  wrappa doesn't support is an error, never ignored. wrappa's own additions
  are prefixed `wrappa:`: `wrappa:handle` for an option or argument that
  takes a [handle](../../glossary.md#handle) (`{ "wrappa:handle": "process" }`),
  and `format` values for text with a meaning (`"format": "wrappa:app-relative-path"`,
  `"format": "wrappa:host-relative-path"`). An option of kind `bool` may be given
  bare, as `--name`, for `true`; left out, it's its `"default"`, or `false`
  without one, and it may be given a value, `--name=${param.create}` or
  `--name=false`
  ([wrapp/types.md § "Booleans given bare"](../../wrapp/types.md#booleans-given-bare)).
- **`arguments` lists each argument's schema in `prefixItems`**, in order. The
  first `minItems` of them must be given, and the rest may be left out.
  `items` is the schema of every argument after them. For a use that takes
  none after them, `maxItems` is how many `prefixItems` there are:
  `{ "type": "array", "prefixItems": [ { "type": "string" } ], "minItems": 1, "maxItems": 1 }`.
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
  ([swift-handlers.md § "What it takes, and where it's used"](../swift-handlers.md#what-it-takes-and-where-its-used)).
  wrappa expands it to the [body contexts](../../glossary.md#body-context) the
  instruction may be written in: `build` to the top level, a stage, a
  handler and a build's end, `launch` to a launch and its `ON` bodies. A use
  anywhere else fails `lint`, naming the chain that reached it. Left out, it's `["build"]`; anything but a
  list of one or both makes the signature unreadable, as no answer does
  (below), never somewhere it may be used.
- **`returns`**, if it returns a handle, is that handle's kind, as a schema:
  `"returns": { "wrappa:handle": "process" }`. Each use's `describe` then
  answers which of its statements makes it ([The actions](#the-actions)).
- **`events`**, if its work has [events](../../wrapp/variables-and-signals.md#a-code-instructions-events)
  to report, is each one's name and its data's schema, an object with a
  property for each field, as a watchable's `fields` are
  ([Watching](#watching)): `"events": { "INSTALLED": { "type": "object",
  "properties": { "count": { "type": "integer" } } } }`. A name is a capital
  letter, then capital letters, digits and `-`, and never one an `ON` or
  `SIGNAL` of wrappa's own uses (`OUTPUT`, `EXIT`, `LOG`, `SIGNAL`, `VAR`
  and the like). Anything else makes the signature unreadable. Its work
  triggers one with [`trigger`](needs.md#trigger-an-instructions-event).
- **wrappa checks every use against it** before sending `describe`: each
  option's name, the number of arguments, each value known without
  planning against its schema. A use that fails that check isn't sent
  `describe`. `describe` checks the rest.
- **A code instruction takes no body of its own**: its signature has no field
  for one, nor for a raw rest of the line. So its use is one line of
  words, which a `WITH` may follow ([wrapp/syntax.md § "What a signature tells the parser"](../../wrapp/syntax.md#what-a-signature-tells-the-parser)).
- **With no answer** (the program is missing, or built for another kind of
  Mac, or answers with an `error`), `wrappa fmt` falls back to the file's
  indentation and says so. `lint` reports the uses as unchecked rather
  than wrong. The `REGISTER` line itself doesn't fail for it, and a plan
  reaching one of its uses fails there, with why. A path the build may
  not read fails the `REGISTER` line, as any path does.

## The `lint` phase

`wrappa lint` sends `describe` (an instruction's, a command runner's, an
editor's or a mount type's) and
`resolve` in the `lint` phase for every use it finds: in stages it can't
plan, and in `IF` branches a plan wouldn't take. It then plans the
target too, as `wrappa plan` does, asking each instruction, command
runner and editor, and a launch's mount types, in the `plan` phase, with the variables as they stand there, and each
path scheme in the `lint` phase. A build's `RUN` given an option
read from an input `lint` isn't given is asked in the `lint` phase instead,
as that value isn't known. So a mistake is found even where no plan
reaches, and one only the variables show is found where the target reaches
it.

```json
→ { "type": "request", "id": "k1", "provider": "instruction", "action": "describe", "phase": "lint",
    "name": "INSTALL", "instruction": "FONTS::INSTALL",
    "options": [ { "name": "fonts", "value": ["comic-sans"] } ],
    "arguments": [ { "unknown": "${input.disc}/Fonts" } ],
    "context": { "used-in": "build", "stage": "game", "folder": "/Users/me/windows-game" } }
← { "type": "response", "id": "k1", "error": "FONTS::INSTALL has no font \"comic-sans\"" }
```

- **What isn't known yet is marked, not left out.** An argument, option
  value or path that reads an input, a variable or anything else only a plan
  knows is `{ "unknown": "<its source text>" }`. One with a value known
  without planning (a `CONST`, literal text) is given as usual.
- **`context` has only what's known without planning**: `used-in`, `stage`
  and `folder`. No `vars`, and no `platform`, as `lint` checks for either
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
- **A handler should let unknowns pass**, checking only the values it's
  given. wrappa has already checked a code instruction's option names, its
  number of arguments and their kinds against its signature
  ([Signatures](#signatures)).
- **An unpacker has no `lint` phase**: there's nothing to check without the
  archive.

## Resolving

A path scheme's `resolve` is given a path in the scheme's full form
(`wine://C:\setup.exe`, written in either form) and its **`use`**:

- `app`: a path in the app, written to, read in place or started (`ADD`'s
  destination, `EDIT`'s file, a mount's target, the program `LAUNCH`
  starts);
- `source`: where something is read from, outside the step's tree (`ADD`'s
  source, a `bind` or `fetch` mount's source, `APP --icon`).

It answers with a **`path` as if written where the original was**, or
`"path": null`, not its own, for a short form another scheme may claim
([extension-points.md § "Which one is used"](../extension-points.md#which-one-is-used)).
What wrappa does with the path depends on its scheme:

- **None**: it's read as a path written there is. For `app`, a path in the
  app; for `source`, a file of the Mac's (from the request's
  `context.folder`, or absolute), held to the rules for one.
- **Another scheme's**: that scheme resolves it in turn (`gog://…` →
  `https://…`). A chain that comes back to a path it has already seen is an
  error, naming the chain (`handler-cycle`), and so is one that goes
  through more than 64 paths without ending, as a program answering a new
  path each time would.
- **Its own**: it's the scheme's to download, so only for `source`. The
  response also gives the download's **`needs`** and **`calls`**, as an
  execute step's are, so `lint` and the plan see them. Its `network-access`
  need is allowed as any request wrappa makes is, even when the path read
  is pinned by a checksum: the checksum pins the file, not where the
  handler goes for it. Its `calls` are planned,
  compared and run as an execute step's are, part of the step that reads
  the path, and in its key; they're made only when the handler is sent
  `download`, so not when the file is taken from the download cache
  instead. So a `TRIGGER` among them, or among a block scheme's download
  statements, fails the plan (`refused`), wherever it's nested (in a block
  command runner's statements for a `RUN` among them, too). The signal would
  be triggered by some builds and launches and not others, by what the
  download cache holds. Triggers
  aren't recorded with the cached file and replayed, as the cache is
  shared by every build and app, keyed by the file alone. A `mounts` need
  fails the plan (`refused`): a download is given no tree to mount into,
  only `temp`. Nor are its calls given one, so whether the file came from
  the download cache never changes the step's tree: in a build, each runs
  in a tree of its own, empty, which it must leave so. A call to an
  instruction that always writes the tree (`ADD`, `EDIT`, `APP`, `MOUNT`)
  fails the plan (`refused`); one that writes it anyway, as a `RUN` whose
  command does, fails the step. The handler's own process can't write the
  step's tree either, and a block's download statements run in a tree of
  their own as its calls do.
- **Its `download`** answers the **file or folder** it wrote in `temp`,
  which must be its own there, or the download fails. It must not be a
  link, nor a file with another name (a hard link), at its top or inside a
  folder, where a link is kept as a link, as `ADD` copies one. wrappa
  moves it out of the handler's reach before checking that, so nothing
  the handler left running can change it between the check and wrappa
  taking it. A file is then checked and kept as any download is; a folder
  is checked by its folder checksum, as `ADD` checks one, and isn't
  kept in the download cache, which holds files, so it's downloaded again
  each time a step reads it
  ([building/what-builds-keep.md § "The download cache"](../../building/what-builds-keep.md#the-download-cache)).

### Example: a path scheme that resolves from a variable

```wrapp
USE wine
STAGE game FROM wine::macfixes-11.23-build4
  WINE::PREFIX --create
  WINE::DRIVE d SharedSupport/patches
  ADD patch.exe D:\patch.exe
END
```

`WINE::DRIVE` links a drive to its folder, never copying it, and records it
in the module's `drives` variable, which the scheme's `resolve` reads, so
`D:\…` resolves from the next line. Both are the module's handlers, so both
name the variable `drives`, though the importer reads it as
`${wine::var.drives}`, as a stage built `FROM wine::macfixes-11.23-build4` inherits the
module stage's variables under the module's name
([wrapp/blocks-and-scope.md § "Finding a name"](../../wrapp/blocks-and-scope.md#finding-a-name)).

```json
→ { "type": "request", "id": "r1", "provider": "instruction", "action": "describe", "phase": "plan",
    "name": "DRIVE", "instruction": "WINE::DRIVE", "options": [], "arguments": ["d", "SharedSupport/patches"],
    "context": { "used-in": "build", "stage": "game",
                 "vars": { "drives": {} }, … } }
← { "type": "response", "id": "r1",
    "statements": [ { "execute": { "letter": "d", "folder": "SharedSupport/patches" }, "label": "record drive D:" } ],
    "sets": { "drives": { "d": "SharedSupport/patches" } } }

→ { "type": "request", "id": "r2", "provider": "path-scheme", "action": "resolve", "phase": "plan", "name": "wine",
    "path": "wine://D:\\patch.exe", "use": "app",
    "context": { "vars": { "drives": { "d": "SharedSupport/patches" } }, … } }
← { "type": "response", "id": "r2", "path": "SharedSupport/patches/patch.exe" }
```

A drive it doesn't have:

```json
→ { "type": "request", "id": "r5", "provider": "path-scheme", "action": "resolve", "phase": "plan", "name": "wine", "path": "wine://E:\\x", … }
← { "type": "response", "id": "r5", "error": "there's no drive E:; add one with WINE::DRIVE e <folder>" }
```

### Example: a path scheme that downloads

```wrapp
REGISTER PATH-SCHEME ftp tools/ftp
ADD --checksum=sha256:… ftp://files.example.com/openttd/patch.zip Resources/
```

```json
→ { "type": "request", "id": "p1", "provider": "path-scheme", "action": "resolve", "phase": "plan", "name": "ftp",
    "path": "ftp://files.example.com/openttd/patch.zip", "use": "source", "context": { … } }
← { "type": "response", "id": "p1", "path": "ftp://files.example.com/openttd/patch.zip",
    "needs": { "network-access": [ { "url": "ftp://files.example.com/openttd/" } ] } }

→ { "type": "request", "id": "p2", "provider": "path-scheme", "action": "download", "phase": "build", "name": "ftp",
    "path": "ftp://files.example.com/openttd/patch.zip",
    "temp": "/private/var/folders/x7/…/step-4/tmp",
    "granted": { "network-access": [ { "url": "ftp://files.example.com/openttd/" } ] } }
← { "type": "response", "id": "p2", "path": "/private/var/folders/x7/…/step-4/tmp/patch.zip" }
```

wrappa then checks the file against `--checksum`, keeps it in the download
cache, and adds it.

## Running a command

A command runner's `resolve` is given a `RUN`'s **`command`**, the whole of
it, as written, `${…}` substituted, and never split into words
([extension-points.md § "REGISTER COMMAND-RUNNER"](../extension-points.md#register-command-runner)).
It answers:

- **`"command": null`**: not its own, and the next runner is asked;
- **`command`**: a rewritten command, run by the same `RUN` with the same
  options, and asked about again from the newest runner;
- **`handle: true`**: its own. wrappa then sends `describe`, with the
  command, the `RUN`'s **`options`**, and `process` for one run
  as a process, and plans the statements it answers in its place. The
  options are `--uses`, `--network`, a `mount` for each `MOUNT` of its
  `WITH`, and those `RUN` doesn't have, which are the runner's own, each as
  a code instruction's options are.

In a `LAUNCH` block, a command that reads a value only the launch knows
is sent as a list of its parts, in order: text, and
`{ "unknown": "<its source text>" }` for each such value, as in
[the `lint` phase](#the-lint-phase)
(`["Resources/game/scummvm --config=", { "unknown": "${store.settings}/scummvm.ini" }]`).
A `command` answer may be such a list too, keeping each unknown as it was
given, and the launcher fills them in when it reaches the step. Every
other command, a build's all included, is text, so a runner that reads
only text sees a list only for a launch's command that reads such a
value, or, in [the `lint` phase](#the-lint-phase), one that reads what
`lint` doesn't know (an input, a variable). A runner's
`--match` is matched against the command with each unknown as its source
text.

A command a runner handles itself in a `LAUNCH` block is run by the app's
copy of the runner's program: `execute`, and a `RUN --detach`'s `stop`, are sent in
the `launch` phase.

**A build's `RUN` given `--timeout` keeps it wrappa's**: the runner isn't
given the option, and running out ends its work and fails the step, as
for any `RUN`. Each `execute` of its work is sent **`time-left`**, the
seconds the step has left as the request is sent, so a runner that waits
for what its command leaves running can wait no longer than that (the
wine module's leftover wait;
[modules/wine/running-programs.md § "Running programs"](../../modules/wine/running-programs.md#running-programs)).
A `RUN` with no `--timeout`, a `RUN --detach` and a launch's steps send none:
a detached process's time is counted from its start, and wrappa ends it.

`lint` asks the runners registered above a command in its file, and at the
top level of each module imported above it, newest first, as a plan would
in that file; a declarative runner's rewrite is followed, and a block
ends the asking. Which runner runs a command, and the options it takes, are
checked again when the target is planned.

### Example: a command runner

This module isn't wrappa's own wine module: its runner and `--until-window`
are made up, to show both of a runner's answers.

```wrapp
# Part of a module for Wine
REGISTER COMMAND-RUNNER --match=^wine\s tools/wine-runner
```

```wrapp
RUN wine "C:\setup.exe" /S
RUN --uses=osascript wine --until-window "C:\Program Files\PuTTY\putty.exe"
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
    "command": "wine --until-window \"C:\\Program Files\\PuTTY\\putty.exe\"", "context": { … } }
← { "type": "response", "id": "w2", "handle": true }

→ { "type": "request", "id": "w3", "provider": "command-runner", "action": "describe", "phase": "plan",
    "command": "wine --until-window \"C:\\Program Files\\PuTTY\\putty.exe\"",
    "options": [ { "name": "uses", "value": "osascript" } ], "context": { … } }
← { "type": "response", "id": "w3",
    "statements": [ { "execute": { "exe": "C:\\Program Files\\PuTTY\\putty.exe", "until": "window" },
                 "label": "run putty.exe until its window opens",
                 "needs": { "fs-access": [ { "program": "osascript" } ] } } ] }
```

## Stopping a started process

When a process a `RUN --detach` started is to be stopped (its `STOP`, the end of its stage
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
  ([Processes](messages.md#processes)): it must stop the process from its `input` and
  `pid` alone. At build, it runs in the sandbox of the `execute` that started
  the process, with one more allowance: it may signal processes outside that
  sandbox, as the process it stops is in another. What the `stop` itself starts
  is contained as a step's programs are, and ended once it has answered.
- **Its output is the `RUN --detach`'s**, as the process's is.

## Mount types

A mount type's signature is asked once, as an instruction's is; then each
mount of it is described, when it's linted and planned:

```json
→ { "type": "request", "id": "s1", "provider": "mount-type", "action": "signature", "phase": "lint", "name": "drive" }
← { "type": "response", "id": "s1", "signature": {
      "settings": { "type": "object",
        "properties": { "letter": { "type": "string" }, "cdrom": { "type": "boolean" },
                        "source": { "type": "array", "items": { "type": "string", "format": "wrappa:host-relative-path" } } },
        "required": ["letter"] },
      "used-in": ["build", "launch"], "replaces-target": false } }

→ { "type": "request", "id": "m1", "provider": "mount-type", "action": "describe", "phase": "plan", "name": "drive",
    "settings": { "letter": "d", "cdrom": true, "source": ["/Users/me/discs/disc-1"] },
    "context": { "used-in": "build", "alive": [], … } }
← { "type": "response", "id": "m1",
    "place": [ { "execute": { "place": "d" }, "label": "drive D:",
                 "needs": { "mounts": [ { "type": "bind", "source": "/Users/me/discs/disc-1", "target": "SharedSupport/.wine-drives/d-1" } ] } } ],
    "remove": [ { "execute": { "remove": "d" } } ],
    "writes": [ "SharedSupport/wine-prefix/dosdevices/d:", "SharedSupport/.wine-drives/d" ] }
```

- **`settings`** in its signature is a schema, an object with a field for
  each setting ([wrapp/types.md § "The JSON form"](../../wrapp/types.md#the-json-form)),
  which `lint` checks each mount's against. **`used-in`** is where it can
  be used, `build`, `launch` or both. **`replaces-target`** is `true` for a
  type whose target may exist, which it sets aside
  ([`set-aside`](needs.md#set-aside-moving-a-targets-contents-aside)).
- **`settings`** in `describe` are the mount's, `type` aside, each
  resolved by its kind (a path in full), a repeated one a list.
  `rebuild-on-contents-change` is wrappa's, and never among them. A
  setting whose schema is an `array` is a list however many times it's
  given, so one given once is a list of one (`"source": ["/Users/me/discs/disc-1"]`
  above). A `wrappa:host-relative-path` is absolute, a
  `wrappa:app-relative-path` a path in the app from `Contents/`, as a plan
  writes one, and one of kind `text` as written. In a launch, a setting
  known only when reached (`${store.saves}/config`) is
  `{ "unknown": "<its source text>" }`, as in [the `lint` phase](#the-lint-phase):
  its `place` and `remove` statements can't depend on it, but their input may
  carry it, filled in when the step runs ([At launch](messages.md#at-launch)).
  In a list, each item is known or unknown by itself: `["first", store.saves]`
  is `["first", { "unknown": "[\"first\", store.saves][1]" }]`. A
  [variable](../../glossary.md#variable) that is a whole list is refused
  (`wrong-kind`), as how many items it will hold isn't known.
- **wrappa checks each mount against the signature first**, as it does a
  code instruction's use: a setting the schema doesn't have, one of
  another kind, a required one left out. A mount that fails that check
  isn't sent `describe`.
- **`place`** and **`remove`** are statements, as a code instruction's are
  ([Statements](#statements)): `place`'s run where the mount is placed, before its
  step or at its `MOUNT`; `remove`'s where it's removed, after its step, at
  its `UNMOUNT`, or wherever wrappa removes what's in place, whatever
  happened. A `mounts` need of wrappa's own types is placed before the
  first `place` step and removed after the last `remove` step.
- **The plan shows each mount's statements** under the step or `MOUNT` that
  places it. A `MOUNT`'s `remove` statements are shown there too, and nothing
  under its `UNMOUNT`.
- **`writes`** is every path in the tree its steps change, for wrappa to
  refuse two mounts that collide; at launch, `[]`, as a launch's mount
  writes outside the app. A path that leaves the app, or any path at
  launch, fails the plan (`refused`).
- **It's asked again only when its request changes**, as any asking action
  is; what's alive is in its `context`, so a mount beside a running
  process is described for that process.
- **A `MOUNT`'s removal is described again where it's removed**, as what's
  alive there may differ from where it was placed: at its `UNMOUNT`, at the
  `STOP` or `WAIT` of the `RUN --detach` whose `WITH` it's in, or, for one still
  in place, at its stage's end. wrappa sends `describe` once more, with the same `settings`,
  `"part": "remove"`, and the `context` as it stands there: the variables
  then, and `alive` without the mount itself; at a stage's end, only what's
  older than the mount, as what's in place is stopped or removed newest
  first. The handler describes only the removal, answering `place: []`;
  an error fails the plan at the `UNMOUNT`, `STOP` or `WAIT`, or, at a
  stage's end, at the `MOUNT` or the `RUN --detach`. It's a check: the remove statements that run are those the
  first `describe` answered, so a type's remove statements shouldn't depend
  on the request's context. A mount in the `WITH` of a `RUN` without `--detach`
  is removed in its own step, beside what was alive as it was placed, so its one
  `describe` covers its removal too. In
  `lint`, and in a launch, whose `context` has no `alive`, it isn't asked:
  a launch's type checks what's alive as its remove step runs.
  (`wine::registry` and `wine::drive` refuse to be removed while a Wine
  process is alive: [modules/wine/registry.md § "Registry layers"](../../modules/wine/registry.md#registry-layers).)

## Tools

```json
→ { "type": "request", "id": "g1", "provider": "tool", "action": "signature", "phase": "lint", "name": "shadows" }
← { "type": "response", "id": "g1", "signature": {
      "options": { "type": "object", "properties": { "remove": { "type": "string" } } },
      "arguments": { "type": "array", "prefixItems": [ { "type": "string" } ], "minItems": 1, "maxItems": 1 },
      "returns": { "type": "array", "items": { "type": "object" } } } }

→ { "type": "request", "id": "t1", "provider": "tool", "action": "run", "phase": "tool", "name": "shadows",
    "options": [], "arguments": ["/Users/me/Applications/Notepad++.app"], "params": { … },
    "temp": "/private/var/folders/…/T/wrappa-tool-5d1e" }
← { "type": "response", "id": "t1", "value": [
      { "hash": "4c13…", "size": 81264640, "path": "/Users/me/Library/…/shadow/4c13….shadow",
        "in-app": true, "attached": false } ] }
```

- **Its signature** gives its `options` and `arguments`, as a code
  instruction's do ([Signatures](#signatures)), and `returns`, the schema
  of the value it gives back. A path among its arguments or options is
  absolute, as the CLI makes every path it's given: one at any depth, an
  item of a list or a field of an object, as its schema says.
- **`run`** is sent once, with what the person or caller gave, checked
  against the signature. Its `value` is checked against `returns`, and one
  that doesn't match is an error naming the tool.
- **`params`** are the module's params, an object with each by its name,
  as given before the tool's name or, left out, its default
  ([cli/module.md § "wrappa module"](../../cli/module.md)), so a tool works
  on what its module was given: a sign-out tool on the store of the
  account it names. `{}` for a module with none.
- **It's unsandboxed**, as a launch's steps are
  ([At launch](messages.md#at-launch)), and sends wrappa no requests: no `call` or
  `download`, as it's not a step of any build.

## Watching

A [watchable](../../glossary.md#watchable) registered with a program
(`REGISTER WATCHABLE PORT-OPEN tools/port-open`) is asked for its signature,
then, each time a signal it's the watcher of is
[armed](../../glossary.md#armed), to watch, until wrappa says it's disarmed:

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
  `${event.<field>}` read of its data, before anything runs; and the
  `needs` its watching has ([What it needs](needs.md#what-it-needs)), checked when
  the build is planned, as an execute step's are.
- **`watch` runs for as long as the signal is armed**, in a build in the
  sandbox its needs make, and at launch unsandboxed, as every handler is
  then ([At launch](messages.md#at-launch)). Each thing it finds it sends as a `trigger`, its `data` an
  object of its fields; wrappa answers each, and the signal is triggered
  with it. A `trigger` whose data doesn't match its `fields` is answered
  with an `error`, and fails the step that armed the signal, or, for one
  armed by its declaration, the build or launch.
- **In a build, its needs are granted as an execute step's are**, as its
  process starts. Its handler is checked against the checksum it was
  planned with, and each `fs-access` `path` with a `checksum` against it.
  Each `program` is found as a `RUN`'s `--uses` is, allowed in its sandbox
  and its folder on its `PATH`. One that fails is never
  started, and fails what armed the signal, as a watch that can't start
  does.
- **A watcher in a `WITH`** is told its statement's process
  as `process`: its `pid` and, once known, its `path`. It isn't the
  `process` a use run as a process is given ([The actions](#the-actions)).
- **What `watch` is sent**: `name`, `arguments`, `context` and `process`.
  `name` is the keyword as registered, in upper case, without the
  importer's namespace (`PORT-OPEN`). `arguments` are the watcher's,
  worked out as the signal is armed (a `${var.…}` as it stands then), so every one is known, at launch too, and none is
  `{ "unknown": … }`. `context` has `used-in`, `stage` and `folder` only.
  `process`, `{ "pid", "path" }`, is for a watcher in a `WITH`. The `watch`
  is sent once that process's pid is known, and its `path` is left out if
  its program isn't known yet then (a runner's process before its
  `started`). No later message sends the `path`.
- **Its standard output and error** while it watches go to the `handlers`
  log in a build, as while it's asked, and to the launch's log at launch,
  as it's no step's.
- **`unwatch` ends it**: wrappa sends it, a request of its own, when the
  signal is disarmed (its `WITH`'s process ended, or its scope did), to the process still handling the
  `watch`. It's the one request wrappa sends while another is unanswered
  ([Processes](messages.md#processes)). It's always sent after its `watch`, never
  before the `watch` is written, however soon the signal is disarmed. It's
  never sent once the `watch` has been answered or has failed, as no
  process is handling it then. The handler stops looking, answers
  the `unwatch`, then the `watch`. A `trigger` sent after `unwatch` is
  dropped: it's answered `{ "ok": true }`, so a handler waiting for its
  answer goes on to answer the `unwatch`, but the signal isn't triggered.
  One that doesn't answer within its time (a minute) is ended as a
  process wrappa stops is, with a warning in the log, failing nothing, as
  the signal is disarmed already. A signal is
  disarmed, and `unwatch` sent, however what armed it ends, a failure
  included: a `trigger` with bad data fails the step that armed it, and
  its `watch` is then sent `unwatch` as that step ends.
- **A `watch` that ends by itself**, with a response or an `error`, before
  `unwatch` fails what armed the signal: a watcher can't stop watching on
  its own, as a signal stays armed until what armed it ends.
- **What a failed watch fails**, in a build and at launch alike: a watch
  that fails (a `trigger` whose data doesn't fit, one that ends by itself,
  one that can't start) while the step that armed its signal is still
  running fails that step. The step is ended, as a
  `FAIL` in its `WITH` would end it, and fails naming why, which at launch a
  [`TRY`](../../wrapp/instructions/try.md) around it catches. Once that
  step has finished (a watcher in a `RUN --detach`'s `WITH`, after it started),
  or for a signal armed by its declaration, it fails the build or launch
  itself, naming no step: not the step running then, which didn't arm it,
  so no `TRY` around that step catches it.
