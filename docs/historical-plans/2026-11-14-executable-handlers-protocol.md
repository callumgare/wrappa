# Plan: a protocol for executable handlers

Date: 2026-11-14 to 2026-11-15. Status: **implemented in the spec
2026-11-15**: `docs/extensions/executable-handlers.md`,
`docs/extensions/extension-protocol.md` and
`docs/extensions/extension-points.md`, replacing `code-instructions.md` and
`instruction-protocol.md`. Frozen: the docs are the source of truth from
here. Its fourth version: each provider has its own actions, and a request
says which phase it's sent in. There's no generic `describe` or `run-job`.

## The model

- **A handler is what `REGISTER` adds to an extension point**: a block, or a
  program at a path: an **executable handler**. This draft is about the
  executable handler.
- **wrappa sends requests; the executable handler answers each with a response.**
  That's the whole conversation, after a handshake.
- **A request names a provider, an action and a phase.** The provider is the
  extension point (`instruction`, `unpacker`, `path-scheme`). The action is
  what's asked of it, and each provider has its own (`describe`, `execute`,
  `match`, `resolve`). The phase is when it's asked (`lint`, `plan`,
  `build`, `launch`). The rest of the request is the action's own properties.
- **Asking and doing are separate actions.** An asking action (`describe`,
  `match`, `resolve`) only answers: it runs read-only and its answer can be
  cached. `describe` answers with steps, and wrappa runs them. A step is an
  instruction (`ADD`, `RUN`, …) or an **execute step**: a call to the same
  provider's `execute` action, later, with an input and the needs that build
  its sandbox.
- **While it executes, an executable handler can ask wrappa for two things**: to call
  an instruction, or to download a path. It sends wrappa a request of its
  own, waits for the response, and carries on. That's the only time an
  executable handler sends a request, and each is one it declared when it was planned.
- **Nothing static is asked for.** What a generic `describe` used to say is
  either in the `REGISTER` line already (an unpacker's `--extension` and
  `--magic`, a scheme's `--short`) or found out by asking: an instruction
  given an option it doesn't take, or used in a phase it doesn't support,
  answers `describe` with an `error`. `lint` asks too, in the `lint` phase,
  without the inputs and states a plan needs
  ([The `lint` phase](#the-lint-phase)).
- **The executable handler is stateless.** Each response depends only on its request.
  wrappa may send a process many requests, one at a time, or start a fresh
  one for each; closing its input means it's no longer needed, and it
  exits.

## Messages

JSON, one message a line, UTF-8, on the executable handler's standard input (from
wrappa) and standard output (to wrappa). Standard error is its log, kept with
the step's output. Every message is an object with a `type`.

| `type` | From | Fields |
| --- | --- | --- |
| `hello` | wrappa, first | `protocols`: the versions wrappa speaks, best first |
| `hello` | executable handler, in reply | `protocol`: the one it chose |
| `request` | wrappa | `id`, `provider`, `action`, `phase`, then the action's own properties |
| `response` | executable handler | `id`, then the action's own properties; or `error` |
| `request` | executable handler, during `execute` or `download` | `id`, `action` (`call` or `download`), then the action's own properties |
| `response` | wrappa | `id`, then the action's own properties; or `error` |

### The handshake

```json
→ { "type": "hello", "protocols": ["wrappa-extension/2", "wrappa-extension/1"] }
← { "type": "hello", "protocol": "wrappa-extension/1" }
```

- **wrappa offers every version it speaks, best first; the executable handler picks
  one.** An executable handler can support several versions and answer with the best it
  shares, so an older executable handler keeps working with a newer wrappa, and a newer
  one can still serve an older wrappa.
- **One it can't speak** is answered with `{ "type": "hello", "error": "…"
  }`, and the plan fails, showing it.
- **Everything after the handshake is in the chosen version.**

### Requests and responses

```json
→ { "type": "request", "id": "r1", "provider": "path-scheme", "action": "resolve", "phase": "plan",
    "path": "D:\\patch.exe", "use": "destination", "context": { … } }
← { "type": "response", "id": "r1", "path": "SharedSupport/prefix/drive_d/patch.exe" }
```

- **`id`** pairs a response with its request. wrappa sends one request at a
  time, so it's a check, not a way to interleave. Each side picks the ids
  of its own requests; a response always answers the other side's.
- **`provider`, `action` and `phase`** say which of the executable handler's providers
  is asked what, and when. Their properties sit beside them, at the top
  level: `type`, `id`, `provider`, `action` and `phase` are the only reserved
  names.
- **`error`** in a response refuses or fails the request, its text shown at
  the Wrappfile's line: `{ "type": "response", "id": "r1", "error": "no
  drive E: is mounted" }`.
- **An executable handler ignores properties it doesn't know**, so wrappa can add some
  within a version. A provider, action or phase it doesn't support is an
  `error`.

## The actions

| Provider | Action | Phase | Asked | Properties | Response |
| --- | --- | --- | --- | --- | --- |
| `instruction` | `describe` | `lint` or `plan` | for each use of the instruction | `instruction`, `options`, `arguments`, `context` | in `plan`: `steps`, and optionally `sets`; in `lint`: [a check's answer](#the-lint-phase) |
| `instruction` | `execute` | `build` or `launch` | when one of its execute steps runs | `input`, `tree`, `temp`, `granted` | nothing, or `error` |
| `unpacker` | `match` | `plan`, or `build` for an archive only a build has | when the archive can be read, if it's registered without `--extension` or `--magic` | `file`, `name` | `matches`: `true` or `false` |
| `unpacker` | `describe` | the same as `match`'s | once it's chosen | `source`, `destination`, `context` | `steps` |
| `unpacker` | `execute` | `build` or `launch` | when one of its execute steps runs | `input`, `tree`, `temp`, `granted` | nothing, or `error` |
| `path-scheme` | `resolve` | `lint` or `plan`, or `launch` for a path only a launch knows | for each path it might own | `path`, `use`, `context` | `path`: a path as if written there, maybe in another scheme or its own (then `needs` too); or `null`: not mine |
| `path-scheme` | `download` | `build` or `launch` | for a source path `resolve` gave in its own scheme | `path`, `temp`, `granted` | `path`: the file or folder it wrote in `temp` |
| `path-scheme` | `describe` | `lint` or `plan` | for a `RUN` or `LAUNCH` of one of its paths | `path`, `resolved-path`, `arguments`, `context` | in `plan`: `steps`; in `lint`: [a check's answer](#the-lint-phase) |
| `path-scheme` | `execute` | `build` or `launch` | when one of its execute steps runs | `input`, `tree`, `temp`, `granted` | nothing, or `error` |

- **`describe` turns a use into steps; `execute` does a step's work.** The
  same pair for every provider, so an executable handler that has one has the other's
  shape.
- **The phase is when a request is sent, not what it may do.** `resolve` in
  `launch` runs in the same read-only sandbox as in `plan`; `execute` in
  `build` and in `launch` each run in the sandbox their step's needs make.
- **`context`** is what an asking action may depend on: `used-in` (whether
  the steps it gives will run in a `build` or a `launch`), the stage, the
  Wrappfile's folder, `platform`, and the `states` as they stand at that
  step.
- **Asking actions run in the planning sandbox**: no network, no writes,
  reading only what the build may read and the file it's given. Their
  response depends on the request alone, so wrappa may cache it, keyed on
  the executable handler's hash and the request (`id` aside).
- **`execute` gets** its step's `input`, the app's folder as it's being
  built or run (`tree`), a temporary folder of its own (`temp`), and what its
  needs were granted (`granted`: a program's found path, for one). Before
  answering, it may make its step's declared calls and downloads
  ([Asking wrappa](#asking-wrappa)).

### The `lint` phase

`wrappa lint` sends `describe` (an instruction's or a path scheme's) and
`resolve` in the `lint` phase for every use it finds: in stages it can't
plan, and in `IF` branches a plan wouldn't take. When it has the inputs a
target reads, it then plans it too, in the `plan` phase, as now. So a
mistake is found even where no plan reaches.

```json
→ { "type": "request", "id": "k1", "provider": "instruction", "action": "describe", "phase": "lint",
    "instruction": "FONTS::INSTALL",
    "options": [ { "name": "fnots", "value": "arial" } ],
    "arguments": [ { "unknown": "${input.disc}/Fonts" } ],
    "context": { "used-in": "build", "stage": "game" } }
← { "type": "response", "id": "k1", "error": "FONTS::INSTALL takes no option --fnots; did you mean --fonts?" }
```

- **What isn't known yet is marked, not left out.** An argument, option
  value or path that reads an input, a state or anything else only a plan
  knows is `{ "unknown": "<its source text>" }`. One with a value known
  without planning (a `CONST`, an option's literal text) is given as usual.
- **`context` has only what's known without planning**: `used-in`, the
  stage and the Wrappfile's folder. No `states`, and no `platform`, as
  `lint` checks for either kind of Mac.
- **The answer is a check's, not steps**:
  - nothing: it found nothing wrong;
  - `error`: what's wrong, shown at the use's line, failing `lint`;
  - `warnings`: a list of strings, shown, not failing it;
  - `unchecked: true`: it can't check this without planning (or doesn't
    support the phase). `lint` says which uses went unchecked, and doesn't
    fail.

  `resolve` in `lint` may also answer `path` or `null`, as in `plan`, when
  the path is known: wrappa then checks the result as it would a written
  path.
- **An executable handler should let unknowns pass**, checking only what it
  can: an option's name, the number of arguments, a literal value. A
  `WrappaExtensionKit` handler gets options parsed with unknowns marked, so it
  needn't handle them itself.
- **It's an asking action**: the planning sandbox, and cached as `plan`'s
  are.
- **An unpacker has no `lint` phase**: there's nothing to check without the
  archive.

### Asking wrappa

While it handles `execute` or `download`, and only then, an executable handler can send
wrappa requests of its own. They have no `provider` or `phase`: only an
`action`, `call` or `download`.

- **Each is one it declared** when it was planned: in an execute step's
  `calls` and `needs`, or, for a path scheme's `download`, in `resolve`'s
  answer. One it didn't declare is answered with an `error` and fails the
  step, showing what was asked and what was declared.
- **One request at a time.** wrappa sends nothing else to the process until
  it has answered `execute` or `download`.
- **Why they're declared**: so `wrappa plan` shows them, `lint` checks each
  as if written in the Wrappfile, the step's layer key covers them, and a
  launch, which isn't planned again, knows what it may be asked. As now,
  which ones it declares can't depend on the tree; only its own work can.

#### `call`: running an instruction

```json
← { "type": "request", "id": "c1", "action": "call",
    "instruction": "RUN", "options": [], "arguments": ["fc-cache -f SharedSupport/fonts"] }
→ { "type": "response", "id": "c1", "ok": true }
```

- **Each call must be the next one declared**, compared in its planned
  form. One that differs is answered with an `error` and fails the step,
  showing both. Declared calls it never made fail the step when it answers.
- **A call is run by wrappa**, held to its own instruction's rules: an `ADD`
  to `ADD`'s, a `RUN` in `RUN`'s sandbox, not the executable handler's. It's part of
  the executable handler's step, not a step of its own, and shows under it in the
  build's report (`FONTS::INSTALL › RUN fc-cache …`).
- **The response** is `ok: true`, or `ok: false` with the call's `error` and
  `log`. The executable handler may carry on after a failure or fail itself.

#### `download`: getting a file

```json
← { "type": "request", "id": "d1", "action": "download", "path": "ftp://files.example.com/fonts/times.zip" }
→ { "type": "response", "id": "d1", "path": "…/step-7/tmp/downloads/times.zip" }
```

- **The path is one of its declared `downloads`**, in any scheme that
  downloads (`https://…`, or a registered one's, `ftp://…`). wrappa resolves
  it, as anywhere else, and downloads it with that scheme's `download`.
- **It's asked for when it's wanted, in any order, or not at all.** A
  declared download it never asks for is fine: skipping what it turns out
  not to need is the point. One asked for twice is downloaded once in a
  step.
- **wrappa handles it as an `ADD` of the path**: a `checksum` declared with
  it is checked, a pinned one is kept in the download cache, and the request
  must be one the build allows
  ([isolation.md § "Requests wrappa makes"](../isolation.md#requests-wrappa-makes)).
- **The response** is the `path` of the file or folder, in the executable handler's
  `temp`, or an `error` (the download failed, or its checksum didn't match).

### Steps

```json
{ "steps": [
    { "instruction": "ADD", "options": [ { "name": "checksum", "value": "sha256:4c13…" }, { "name": "unpack" } ],
      "arguments": ["https://example.com/arial.zip", "SharedSupport/fonts/"] },
    { "execute": { "fonts": ["arial"] },
      "needs": { "fs-access": [ { "path": "/Library/Fonts/fonts.table", "checksum": "sha256:…" } ] },
      "calls": [ { "instruction": "RUN", "arguments": ["fc-cache -f SharedSupport/fonts"] } ] }
] }
```

- **An instruction step** is planned by wrappa as if written in the
  Wrappfile.
- **An execute step** gives the input wrappa will send the same provider's
  `execute` (any JSON), and its `needs`: `fs-access`, `network-access`,
  `mounts`, and `downloads` (paths it may ask wrappa to download, each
  `{ "path", "checksum"? }`). It has no name: an executable handler with several kinds of work says which in
  its input. It may also list `calls`: the instructions its `execute` will
  ask wrappa to run, in order, each fully planned.
- **A call or an instruction step?** An instruction step is its own step,
  with its own layer, before or after the executable handler's work. A call happens in
  the middle of it, when the executable handler's work needs an instruction's result to
  carry on, and is part of its step.
- **Each is a step**, shown in the plan and kept as a layer.

## Transcripts

### Resolving a Windows path

```dockerfile
USE wine
STAGE game FROM wine::prefix
  WINE::MOUNT-DRIVE d ${input.disc}
  ADD patch.exe D:\patch.exe
  RUN C:\setup.exe /S
END
```

```json
→ { "type": "hello", "protocols": ["wrappa-extension/1"] }
← { "type": "hello", "protocol": "wrappa-extension/1" }

→ { "type": "request", "id": "r1", "provider": "instruction", "action": "describe", "phase": "plan",
    "instruction": "WINE::MOUNT-DRIVE", "options": [], "arguments": ["d", "/Volumes/Drift"],
    "context": { "used-in": "build", "stage": "game",
                 "states": { "drives": { "c": "SharedSupport/prefix/drive_c" } } } }
← { "type": "response", "id": "r1",
    "steps": [ { "instruction": "ADD", "arguments": ["/Volumes/Drift", "SharedSupport/prefix/drive_d/"] } ],
    "sets": { "drives": { "c": "SharedSupport/prefix/drive_c", "d": "SharedSupport/prefix/drive_d" } } }

→ { "type": "request", "id": "r2", "provider": "path-scheme", "action": "resolve", "phase": "plan",
    "path": "D:\\patch.exe", "use": "destination",
    "context": { "used-in": "build", "stage": "game",
                 "states": { "drives": { "c": "SharedSupport/prefix/drive_c", "d": "SharedSupport/prefix/drive_d" } } } }
← { "type": "response", "id": "r2", "path": "SharedSupport/prefix/drive_d/patch.exe" }

→ { "type": "request", "id": "r3", "provider": "path-scheme", "action": "resolve", "phase": "plan",
    "path": "C:\\setup.exe", "use": "program", "context": { … } }
← { "type": "response", "id": "r3", "path": "SharedSupport/prefix/drive_c/setup.exe" }

→ { "type": "request", "id": "r4", "provider": "path-scheme", "action": "describe", "phase": "plan",
    "path": "C:\\setup.exe", "resolved-path": "SharedSupport/prefix/drive_c/setup.exe",
    "arguments": "/S", "context": { … } }
← { "type": "response", "id": "r4",
    "steps": [ { "instruction": "RUN",
                 "arguments": ["SharedSupport/wine/bin/wine SharedSupport/prefix/drive_c/setup.exe /S"] } ] }
```

A path that isn't its own, and one it refuses:

```json
→ { "type": "request", "id": "r5", "provider": "path-scheme", "action": "resolve", "phase": "plan", "path": "Resources/game", … }
← { "type": "response", "id": "r5", "path": null }

→ { "type": "request", "id": "r6", "provider": "path-scheme", "action": "resolve", "phase": "plan", "path": "E:\\x", … }
← { "type": "response", "id": "r6", "error": "no drive E: is mounted; mount one with WINE::MOUNT-DRIVE e <folder>" }
```

A path only a launch knows (a state an `ON` sets while the app runs):

```json
→ { "type": "request", "id": "l1", "provider": "path-scheme", "action": "resolve", "phase": "launch",
    "path": "C:\\saves\\slot2.sav", "use": "source", "context": { "used-in": "launch", … } }
← { "type": "response", "id": "l1", "path": "SharedSupport/prefix/drive_c/saves/slot2.sav" }
```

### An instruction that does its own work

```json
→ { "type": "request", "id": "f1", "provider": "instruction", "action": "describe", "phase": "plan",
    "instruction": "FONTS::INSTALL", "options": [ { "name": "fonts", "value": "arial,times" } ], "arguments": [],
    "context": { "used-in": "build", … } }
← { "type": "response", "id": "f1",
    "steps": [ { "execute": { "fonts": ["arial", "times"] },
                 "needs": { "fs-access": [ { "path": "/Library/Fonts/fonts.table" } ] },
                 "calls": [ { "instruction": "RUN", "arguments": ["fc-cache -f SharedSupport/fonts"] } ] } ] }

→ { "type": "request", "id": "f2", "provider": "instruction", "action": "execute", "phase": "build",
    "input": { "fonts": ["arial", "times"] },
    "tree": "/private/var/folders/x7/…/wrappa/build-91c2/game/Contents",
    "temp": "/private/var/folders/x7/…/wrappa/build-91c2/step-7/tmp",
    "granted": { "fs-access": [ { "path": "/Library/Fonts/fonts.table" } ] } }
      (it copies the fonts in and rewrites fonts.table, then:)
← { "type": "request", "id": "c1", "action": "call",
    "instruction": "RUN", "options": [], "arguments": ["fc-cache -f SharedSupport/fonts"] }
→ { "type": "response", "id": "c1", "ok": true }
← { "type": "response", "id": "f2" }
```

A call it didn't declare:

```json
← { "type": "request", "id": "c2", "action": "call", "instruction": "RUN", "arguments": ["rm -rf SharedSupport/fonts/cache"] }
→ { "type": "response", "id": "c2", "error": "FONTS::INSTALL didn't declare this call; it declared none after RUN fc-cache -f SharedSupport/fonts" }
```

Failing:

```json
← { "type": "response", "id": "f2", "error": "fonts.table has no entry for \"times\"" }
```

Used where it can't be:

```json
→ { "type": "request", "id": "f3", "provider": "instruction", "action": "describe", "phase": "plan",
    "instruction": "FONTS::INSTALL", …, "context": { "used-in": "launch", … } }
← { "type": "response", "id": "f3", "error": "FONTS::INSTALL can't be used in a LAUNCH" }
```

### Unpacking a downloaded archive

The archive is only there once the build has fetched it, so `match` and
`describe` are asked in the `build` phase:

```json
→ { "type": "request", "id": "u1", "provider": "unpacker", "action": "match", "phase": "build",
    "file": "/private/var/…/step-6/tmp/data.bin", "name": "data.bin" }
← { "type": "response", "id": "u1", "matches": true }

→ { "type": "request", "id": "u2", "provider": "unpacker", "action": "describe", "phase": "build",
    "source": "tmp/data.bin", "destination": "Resources/data/", "context": { … } }
← { "type": "response", "id": "u2",
    "steps": [ { "execute": { "source": "tmp/data.bin", "destination": "Resources/data/" },
                 "needs": { "fs-access": [ { "program": "zstd" } ] } } ] }

→ { "type": "request", "id": "u3", "provider": "unpacker", "action": "execute", "phase": "build",
    "input": { "source": "tmp/data.bin", "destination": "Resources/data/" },
    "tree": "…/Contents", "temp": "…/tmp",
    "granted": { "fs-access": [ { "program": "/opt/homebrew/bin/zstd" } ] } }
← { "type": "response", "id": "u3" }
```

## Path schemes

Decided 2026-11-14 (Callum), and specced in
`docs/extensions/extension-points.md`: the extension point is `PATH-SCHEME`,
its provider `path-scheme`. A scheme has a global name and a URL-style full
form (`wine://C:\…`), with an optional short form (`C:\…`); `stage://` is
wrappa's own. `resolve` requests would carry the `scheme` and the scheme's
own path.

### Resolving and downloading

Proposed 2026-11-14 (Callum), replacing the idea of a separate `FETCHER`
extension point: downloading is a path scheme's too, so every scheme name is one
thing, and `http` and `https` become wrappa's own schemes, which a
registration may replace.

- **`resolve` answers with a path as if written where the original was**, or
  `null`. What happens next depends on its scheme:
  - **No scheme**: done. It's read as any path written there is: in the app,
    or the Mac's if it's a source (from the Wrappfile's folder, or absolute,
    and allowed). So a `file://` scheme isn't needed.
  - **Another scheme**: that scheme resolves it in turn
    (`gog://…` → `https://…`, `steam://…` → `wine://C:\…` → a path in the
    app). A chain that comes back to a path it has already seen is an error,
    naming the chain.
  - **Its own scheme**: it's the scheme's to download. The answer gives the
    download's `needs` too (the network it will reach, a mount it reads), and
    the `calls` it will make, so
    `lint` checks them against what the build allows and the plan shows them.
- **`download`** is asked in the `build` or `launch` phase, when the path is
  read. It writes the file or folder into `temp` and answers with its path.
  From there it's wrappa's, as for an `https://` URL now: checked against
  `--checksum` (which a downloaded source needs), kept in the download cache by
  it, and unpacked if asked.
- **A path that must be downloaded can only be a source.** One resolved for a
  destination, a program to run or a `LAUNCH`, is an error.
- **A block handler** downloads when `${handler.action}` is `download`, writing to
  `${handler.destination}`; a declarative one (`--to`) never downloads itself,
  but can resolve to another scheme's path:

  ```dockerfile
  REGISTER PATH-SCHEME gog --match=^(\d+)/(.*)$ --to=https://cdn.gog.example/$1/$2
  ADD --checksum=sha256:… gog://1207658924/setup.exe tmp/
  ```

- **Replacing `http` or `https`** is allowed: the newest registration is
  used, as for unpackers, and the plan names which handler downloaded each path
  (`ftp:3`, `wrappa`).

```json
→ { "type": "request", "id": "p1", "provider": "path-scheme", "action": "resolve", "phase": "plan",
    "path": "ftp://files.example.com/drift/patch.zip", "use": "source", "context": { … } }
← { "type": "response", "id": "p1", "path": "ftp://files.example.com/drift/patch.zip",
    "needs": { "network-access": [ "ftp://files.example.com/drift/" ] } }

→ { "type": "request", "id": "p2", "provider": "path-scheme", "action": "download", "phase": "build",
    "path": "ftp://files.example.com/drift/patch.zip", "temp": "…/step-4/tmp",
    "granted": { "network-access": [ "ftp://files.example.com/drift/" ] } }
← { "type": "response", "id": "p2", "path": "…/step-4/tmp/patch.zip" }
```

## Decided

Callum, 2026-11-14:

- **`launch` is a phase of its own** (`plan`, `build`, `launch`). A request's
  `phase` is when it's sent; `context.used-in` is where the steps it gives
  will be used.
- **One path per `resolve` request.**
- **A registration may replace wrappa's own `http` and `https`.**
- **A `lint` phase** (2026-11-15): `describe` and `resolve` are asked in it
  for every use, without inputs or states, unknown values marked
  `{ "unknown": "<source>" }`, answered with nothing, `error`, `warnings`
  or `unchecked`.
- **A path scheme's second action is `download`**, and it can make calls,
  declared in `resolve`'s answer beside its `needs`.
- **An executable handler asks wrappa to `download` a path on request**, while it
  executes, rather than wrappa downloading everything first. The path is one
  it declared in `downloads`, in any scheme that downloads.
- **Every provider's `execute` can make calls**: an unpacker's and a path
  scheme's as well as an instruction's.
- **Names**: the extension docs live in `docs/extensions/` (moved there
  2026-11-15 with their current names). When this draft is written in,
  `code-instructions.md` becomes `executable-handlers.md` and
  `instruction-protocol.md` becomes `extension-protocol.md`; the protocol is
  `wrappa-extension/1`, and the Swift kit `WrappaExtensionKit`.

Decided by Claude, 2026-11-15, at Callum's request ("you decide"):

- **An unpacker chosen during a build shows in the plan as decided when
  built.** `wrappa plan` shows the `ADD` with `unpacked by: decided when
  built`, naming the unpackers that could match, newest first
  (`zstd:2, wrappa`). The plan as JSON gives `"unpacker": null` and the
  candidates. The build's events name the one chosen and show its steps under
  the `ADD`, as a code instruction's calls are. Why: what can't be known
  before the archive is fetched is said, not guessed, and the candidates
  still tell the reader where to look.
- **An instruction's `describe` may answer `sets`** in the `plan` phase: the
  new values of states, as if a `SET` for each were written after its steps.
  Each must be a state declared where the instruction is used, and, as for
  any `SET` in a build, its value is known when planning. In the `lint`
  phase there's no `sets`, and states it would set are unknown to what
  follows. Why: a path scheme's `resolve` reads states (Wine's drives), and
  an instruction that adds a drive has to be able to say so; a written `SET`
  can't, since only the handler knows the value.
- **Calls stay declared**, in order, as now. One not declared, or out of
  order, fails the step; a declared one never made fails it when it ends.
  Why: the plan shows them, `lint` checks them, the layer key covers them,
  and a launch, which isn't planned again, answers only what was declared.
  Undeclared calls would give up all four for flexibility nothing has needed
  yet. Downloads differ (skipping one is allowed) because skipping one
  changes nothing in the app.
