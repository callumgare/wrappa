# Protocol: messages and processes

wrappa talks to a [handler program](../executable-handlers.md) in the extension
protocol, `wrappa-extension/1`: JSON messages over a descriptor of their own.
This page is how they're sent, when the program is started and stopped, and
what differs at launch. [What wrappa asks](actions.md) holds each action and
its answer, and [what a handler asks for](needs.md) the requests a handler
makes of its own and what it needs to be allowed.
[`WrappaExtensionKit`](../swift-handlers.md) speaks the protocol for a handler
written in Swift.

A change to the protocol is a new version, offered in `hello`.

## Messages

JSON, one message a line, UTF-8, on a file descriptor of the protocol's
own, both ways: descriptor 3, a socket, its number also given in the
environment variable `WRAPPA_PROTOCOL_FD`. Standard output and standard
error are its log, kept with the step's output, and, for a use run as a
process, are the process's `stdout` and `stderr`, and so its `output`, as a
`RUN`'s output is. Standard input is empty.

- **While it works** (an execute step), each line it writes is one of the
  step's `output` events, its `stream` `stdout` or `stderr` as it wrote it
  ([formats/events.md § "The builder's events"](../../formats/events.md)).
  A failure shows among the step's last lines. At launch, it's the launch's
  log, as a `RUN`'s output is.

- **While it's only asked** (`signature`, `describe`, `match`, `resolve`),
  there's no step to keep its log with: what it writes goes to wrappa's
  log, in the `handlers` category
  ([swift-api.md § "Configuring"](../../swift-api.md#configuring)), and a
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
| `request` | the handler, while it handles `execute`, `download` or `watch` | `id`, `action` (`call`, `download`, `started`, `ready`, `belongs-to`, `set-aside`, or `trigger` while it watches or does a code instruction's work: [The handler's requests](needs.md#the-handlers-requests)), then the action's own properties |
| `response` | wrappa | `id`, then the action's own properties; or `error` |

One process, from its start to its end:

```mermaid
sequenceDiagram
  participant W as wrappa
  participant H as The handler
  W->>H: start it, with descriptor 3
  W->>H: hello, the versions wrappa speaks
  H-->>W: hello, the version it chose
  loop each request, one at a time
    W->>H: request, such as execute
    opt while it handles execute, download or watch
      H->>W: request, such as call
      W-->>H: response
    end
    H-->>W: response
  end
  W->>H: close descriptor 3
  H-->>W: exit
```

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
  ([swift-api.md § "In-process handlers"](../../swift-api.md#in-process-handlers)),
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
  (one not built on the kit) is never answered for in-process.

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
  provider has its own actions ([The actions](actions.md#the-actions)).
- **`name`** is the name the handler was registered under, in every
  request to a registration that has one. An instruction's and a
  watchable's is its keyword, in upper case and without the namespace an
  importer reads it through (`INSTALL-FONTS`, `DRIVE` for `WINE::DRIVE`,
  `PORT-OPEN`). A path scheme's, mount type's and tool's is its name as its
  `REGISTER` writes it (`wine`, `drive`, `audit`). An unpacker, an editor
  and a command runner register no name
  ([extension-points.md § "Which one is used"](../extension-points.md#which-one-is-used)),
  and their requests have none. A program that serves several registrations
  tells them apart by `provider` and `name`
  ([executable-handlers.md § "Registering one"](../executable-handlers.md#registering-one)).
  A program asked for a name it doesn't serve answers with an `error`, and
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
  the step, naming it. Such a message is a line that isn't JSON, a `type`
  it doesn't know, a response to no request of wrappa's, a request of the
  handler's own while it's only asked, or a line longer than 64 MiB. wrappa ends the process.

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
  ([Watching](actions.md#watching)). Requests while planning may come in any order.
- **An asking action has a time limit**: `hello`, `signature`,
  `describe`, `match` and `resolve` must each be answered within a minute.
  A program's first run takes part of that: macOS checks a new executable
  before it runs, which a busy Mac can take a while over, so a `hello` that
  isn't answered says so. One that isn't answered is ended, as below, and
  the lint or plan fails, naming the handler and the action. `execute`, `download`, `watch`
  and a tool's `run` have none, as they do work, which may take long, and
  end when the build or launch is interrupted; `stop` and `unwatch` have
  their own ([Stopping a started process](actions.md#stopping-a-started-process),
  [Watching](actions.md#watching)).
- **Steps may run in parallel, but never in one process.** wrappa may one
  day run steps side by side: in a multi-stage build, a stage's steps before
  an `ADD stage://…` while the stage it adds from is built, where the two
  share no variable or signal
  ([execution-model.md](../../execution-model.md)). Two uses of a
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
- **wrappa ends a process** when it has no more for it, when its step is
  cancelled (`wrappa build` interrupted), when it takes longer than its
  time limit, or when it breaks the protocol. It closes its end of
  descriptor 3, then, if the process hasn't exited two seconds later,
  sends `SIGTERM`, then `SIGKILL` ten seconds after that. The signals go to the process's session,
  so what it started ends with it: what's left of the session once the
  process has exited, even by itself, is sent `SIGTERM`, then `SIGKILL`
  once the same ten seconds have passed. A process that closes its end of
  descriptor 3 with a request unanswered, and hasn't exited two seconds
  later, fails it as if it had exited.

## At launch

In a [`LAUNCH` block](../../wrapp/instructions/launch.md#the-block-form), the app's
launcher speaks the same protocol as a build, in the `launch` phase:

- **A use isn't planned again.** It was planned once, when the app was
  built, with `used-in` `launch`, on the Mac that built it. The launcher
  sends `execute` for each execute step, with what that planning gave: its
  input, needs and calls, unchanged. Only what's known at launch alone is
  filled in: `tree`, `temp`, and the values below.
- **A value only a launch knows is filled in.** When the use was planned,
  an option or argument reading a variable, a store's folder, a trigger's
  data or a process was sent as `{ "unknown": "<its source text>" }`, as in
  [the `lint` phase](actions.md#the-lint-phase). Wherever the planned `input` holds
  one, the launcher replaces it with the value as it stands when the app
  reaches the step, so the handler's work sees `"Resources/game/settings/scummvm.ini"`
  where it planned with `{ "unknown": "${var.settings-file}" }`. Its
  statements, needs and calls were fixed when it was planned, and can't
  depend on it; an instruction statement or call holding an unknown fails
  the plan. Only a launch's use is sent unknowns: in a build every value is
  known, and an object of that shape in a statement is the handler's own data, kept as it is.
- **The plan records what each unknown reads**, as the launcher reads no
  `.wap` file: each execute step's `unknowns` pair the source text with its
  expression, in the plan's own form
  ([formats/plan.md § "A launch's nodes"](../../formats/plan.md#a-launchs-nodes)).
  The launcher replaces every object in `input` that's exactly
  `{ "unknown": <text> }`, at any depth, with the value of the expression
  recorded for that text. Two with the same text are the same value, as
  the same text reads the same thing at one step.
- **A declared download is fetched as a launch's own**: it was checked
  against the build's rules when the use was planned, and isn't checked
  again. One pinned by a `checksum` is checked against it, and kept in the
  [download cache](../../building/what-builds-keep.md#the-download-cache) of the Mac
  opening the app, so it's fetched once; one that isn't is fetched each
  time it's asked for. It's downloaded by its scheme's handler, sent
  `download` in the `launch` phase, or by wrappa's own for `https://`,
  with its `headers`, as in a build.
- **`tree` is the app's `Contents/`**, which the handler must not write to;
  it writes to a store through the store's folder, given in its input.
- **There's no sandbox** ([isolation.md § "At launch"](../../isolation.md#at-launch)):
  `granted` is still what it declared when the app was built, as the plan
  recorded it. What only the launch knows is added as in a build: each
  `stores` need's `folder`, in the store as the launch opened it (made, for
  one it writes). The launcher still answers only declared calls and
  downloads (a launch can't declare `unlisted-downloads`), and triggers of the
  events its signature lists.
- **A path scheme's `resolve`** is sent in `launch` only for a path only a
  launch knows, one read from a variable a launch's `ON` sets. (In a build,
  every variable is known when planned, as a build's `ON` only triggers
  signals.) The app's copy of its program is asked, as for `download`, a
  process of its own for the one request, with the `context` the plan
  would have sent there (`used-in` `launch`, its `folder`). The plan
  records the schemes visible where the path is written in the statement's
  `path-schemes`
  ([formats/plan.md § "A launch's nodes"](../../formats/plan.md#a-launchs-nodes)).
  The launcher resolves through them as the plan does: `--match` and
  `--to` itself, a chain in turn, an endless one an error. An answer that's
  the scheme's own fails the step, as a launch downloads only what its work
  declared
  ([wrapp/paths.md § "Where a path can have a scheme"](../../wrapp/paths.md#where-a-path-can-have-a-scheme)).
- **A path scheme's `download`** is sent in `launch` for a download a
  launch's work declared in a scheme the scheme's program resolved to its
  own when the build was planned. The app holds that program too, and the
  plan names it in the execute step's `handled-by`; what it writes is then
  the launch's, checked and cached as any download is. The needs its
  `resolve` answered are granted as planned, as a build grants them: its
  declared calls are run, and its declared `downloads` fetched as a
  launch's own.
- **A failed step fails the launch**: an `error` shows the error window with
  its text ([app-runtime.md § "The error window"](../../app-runtime.md#the-error-window)),
  and the statements after it, the game included, don't run. It isn't a
  command's failure, so the launcher exits 1
  ([app-runtime.md § "When a launch ends"](../../app-runtime.md#when-a-launch-ends)).
  What the handler writes to stderr while it works goes to the launch's
  log, line by line.

### Example: a launch-only instruction

A launch-only instruction that fits the game's resolution to the display
the app is opened on:

```wrapp
STORE settings
REGISTER INSTRUCTION fit-resolution tools/fit-resolution

LAUNCH
  FIT-RESOLUTION --file="${store.settings}/scummvm.ini"
  RUN Resources/game/scummvm --config="${store.settings}/scummvm.ini"
END
```

When the app is built, it's planned for a launch:

```json
→ { "type": "request", "id": "p1", "provider": "instruction", "action": "describe", "phase": "plan",
    "name": "FIT-RESOLUTION", "instruction": "FIT-RESOLUTION",
    "options": [ { "name": "file", "value": { "unknown": "${store.settings}/scummvm.ini" } } ],
    "arguments": [], "context": { "used-in": "launch", … } }
← { "type": "response", "id": "p1",
    "statements": [ { "execute": { "file": { "unknown": "${store.settings}/scummvm.ini" } },
                 "label": "fit resolution" } ] }
```

Each time the app is opened, the launcher runs its step:

```json
→ { "type": "hello", "protocols": ["wrappa-extension/1"] }
← { "type": "hello", "protocol": "wrappa-extension/1" }
→ { "type": "request", "id": "l1", "provider": "instruction", "action": "execute", "phase": "launch",
    "name": "FIT-RESOLUTION", "input": { "file": "/Users/me/Library/Application Support/com.example.scummvm/stores/settings/contents/scummvm.ini" },
    "tree": "/Applications/ScummVM.app/Contents",
    "temp": "/private/var/folders/…/T/wrappa-launch-4f1c/l1",
    "granted": {} }
← { "type": "response", "id": "l1" }
```

`tree` is where the app is, which it reads but doesn't write. The launcher
filled in the store's folder, which the handler planned without, and it
writes the settings there.
