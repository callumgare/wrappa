# The builder's events

The builder reports what happens to each part of its
[plan](../glossary.md#plan), as it happens. Planning sends the plan once
(`build-planned`). After it, each event about a statement names the run
it's about by its id, `run`, which the plan's `run-order` lists with its
[statement](../glossary.md#statement), the block it's in and its values
([plan.md § "The run order"](plan.md#the-run-order)).
A reader draws a row when the build reaches a run, looking the run and its
statement up in the plan, so rows come in run order, live.

These, and the build's [triggers](../glossary.md#trigger), are one stream,
in the order they happen: what `wrappa build --reporter json` prints
([cli/build.md § "Progress"](../cli/build.md#progress)) and a caller reads from a
build's `events`. The CLI prints them on stderr, one JSON object a line.
When the build fails or is cancelled, it prints the failure as text after
the last of them
([cli/build.md § "Failures in the table"](../cli/build.md#failures-in-the-table)),
so a reader stops at `build-finished`. The format is `wrappa-events/1`, and every event fits
its JSON Schema,
[`wrappa-events-1.schema.json`](../building/wrappa-events-1.schema.json).

| `kind` | When | Its fields, besides `kind`, `build` and `time` |
| --- | --- | --- |
| `build-started` | first, before planning | `format` (`wrappa-events/1`), `wrappa` (its `version` and `revision`), `file` (the `.wap` file's path, absolute from the CLI; an `at`'s `file` is from its folder), `target` (a stage's name, or `null` for the default build), `inputs` (those given, not defaults), `cache` (the build's cache policy, as `--cache` names it: `all` or `off`), `out` (the destination's path, or `null`) |
| `build-planned` | planning is done | `plan`: the plan's JSON (`wrappa-plan/2`), as `wrappa plan --format json` prints it ([plan.md § "Its schema"](plan.md#its-schema)), in Swift too, a `JSONValue` |
| `statement-reached` | the build reaches a run | `run`, `ends` (whether a `statement-ended` follows), `unchanged`, `cache-miss-reason` (on a step that runs), `handled-by` (on a step or a `MOUNT` that runs: those known before it runs) |
| `statement-ended` | a run that runs something (a step, a `MOUNT` that isn't in a `WITH`, `UNMOUNT`, `RUN --detach`, `STOP` or `WAIT`), or one whose body has runs, after them (a `STAGE`, an `IF`, a `FOR`, a `LAYER-HINT`, a custom or code instruction's use, a `USE`) | `run`, `outcome` (`ran`, `restored`, `failed` or `cancelled`), `duration`, `handled-by` (on a step or a `MOUNT` that ran: every handler that took part), `error` |
| `layer-restoring-started`, `layer-restoring-finished` | a [layer](../glossary.md#layer) is restored | `run`; on a finish, `outcome`, `duration`, `error`, and `size` when the layer store knows it without walking the tree |
| `layer-keeping-started`, `layer-keeping-finished` | a layer is kept, after a step, or once nothing is alive after it, or at a block's end | as restoring's, and `after` (the run of the step whose result it holds, when it's kept later than that step's end) |
| `output` | a run, or a process a `RUN --detach` began, writes a line | `run`, `process` (a started process's `AS` name, absent for the run's own output), `stream` (`stdout` or `stderr`), `line` |
| `output-dropped` | lines were dropped for a reader that fell behind ([swift-api.md § "Building"](../swift-api.md#building)) | `run`, `process`, `count` |
| `process-ended` | a process a `RUN --detach` began ends: when it ends, before the `statement-ended` of the `STOP` or `WAIT` that ended it, and at the latest before its stage's or the build's end | `run` (the `RUN --detach`'s), `process` (its `AS` name, or, without one, its command's first word), `outcome` (`exited`: status 0, by itself or at a `WAIT`; `stopped`: by a `STOP`, or at its stage's or the build's end; `failed`: a non-zero status, or a signal not wrappa's), `exit-code` (when it exited), `signal` (its name, such as `SIGKILL`, when a signal not wrappa's ended it), `duration`, `error` (on `failed`) |
| `warning` | the build comes across something worth knowing that isn't an error, such as a hint not followed | `statement`, `run`, `at`, `check` (when a check found it), `message` |
| `signal-triggered` | a signal is triggered | `run`, `signal`, `data`, `by`, `replayed` ([Triggers](#triggers)) |
| `download-started` | a step starts a download | `run`, `url` (the first it tries, when it has several) |
| `download-progress` | it goes on, at most once a second for each | `run`, `url` (the one it's downloading from), `received` (bytes), `total` (bytes, or `null` when the server doesn't say) |
| `download-finished` | it ends | `run`, `url` (the one that served it, or, when it failed, the last tried), `outcome`, `size` (when it succeeded), `duration`, `from-cache`, `unpacked` (the seconds unpacking took, when it unpacked), `error` |
| `lock-waiting` | a [lock](../glossary.md#lock) another holds: a store's, or a download another build is making | `run`, `lock`, `holder` ([Locks](#locks)) |
| `lock-taken`, `lock-given-up` | the wait ends | `run`, `lock`; on giving up, `reason` (`timed-out` or `cancelled`) |
| `signing-started`, `signing-finished` | the app is signed, after the last step | on a start, `identity` (`ad hoc`, or the identity's name); on a finish, `outcome`, `duration`, `error` |
| `installing-started`, `installing-finished` | a build given a destination puts the app there: moved beside it (a copy, on another volume), then renamed into place | on a start, `path`, `copies` (whether it's copied to another volume), `replaced` (`true` when an app is there); on a finish, `outcome`, `duration` (both parts), `error` |
| `build-finished` | last; at once when planning fails | `outcome` (`succeeded`, `failed` or `cancelled`), `duration`, `steps` (how many `ran`, were `restored`, `failed` and were `cancelled`), `error` |

- **`build`** is the build's id, the same in every event of one build and in
  its log entries; **`time`** an ISO 8601 time with its offset.
  **`duration`** is in seconds.
- **A field that doesn't apply is absent**, never `null`. `null` is a
  value meaning none where a field has it: `target`, `out`, `total`, a
  `signal-triggered`'s `run`.
- **`steps`** counts each step once, by how it ended: `ran` (and
  succeeded), `restored`, `failed` or `cancelled`. A `MOUNT`, `RUN --detach` or
  the like isn't counted, as it isn't a step.
- **The list grows**: a reader ignores a `kind` it doesn't know and a field
  it doesn't know, so a later wrappa can add both. A field is never removed
  or given another meaning within one `wrappa-events/1`, which
  `build-started` carries as its `format`.

## Runs reached and ended

- **Every run in the plan's `run-order` gets `statement-reached`** when the
  build reaches it, and `build-end`'s runs too, in the order the build
  reaches them. **`ends`** is `true` when the run runs something or has
  runs in its body, and then its `statement-ended` follows. One with
  `ends: false` has nothing to run, and nothing follows it: a statement
  worked out while planning, an `ON` (it starts listening), a `MOUNT` in a
  `WITH` (its `RUN`'s events cover it), a block with
  no run in it (an `IF` with no branch taken, an empty `FOR`).
- **Nesting is the plan's**: each run's `in`. The run `in` names has had
  its `statement-reached` already, and its `statement-ended`, if it has
  one, comes after. So a block's `statement-reached` and `statement-ended`
  bracket its body's events, and its end and its time are its
  `statement-ended`. A `USE` whose module's statements run in it brackets
  them so, and a `WITH`'s `ON`s and `MOUNT`s come after the
  `statement-reached` of the statement they're attached to, before its
  `statement-ended`.
- **`unchanged`** is `true` when an earlier build reached the run the same way:
  a step when it's restored, and any other statement as
  [building/what-builds-keep.md § "Statements unchanged since an earlier build"](../building/what-builds-keep.md#statements-unchanged-since-an-earlier-build)
  says. With `--cache off`, nothing is.
- **A restored step has `statement-ended` too**, its outcome `restored`
  and its duration 0. Each step and `MOUNT` a restored layer covers is
  reached and ended so. The restore itself (`layer-restoring-*`) is on the
  run of the step whose layer is restored. It comes as the build reaches
  that step's stage, before the stage it's built `FROM` and the statements
  written before it, so before every run it restores is reached. One found
  partway through a stage, as a key is worked out when built, comes before
  the `statement-reached` of the first step it covers. Only a layer that's
  restored makes its runs `restored` and its lasting triggers `replayed`. A restore
  that fails ends `failed`, the steps it covered then run instead, and a
  `warning` says the layer couldn't be restored. A stage that isn't built, as
  nothing still to run reads it
  ([building/what-builds-keep.md § "Restoring a layer"](../building/what-builds-keep.md#restoring-a-layer)),
  is reported where the run order would have built it. Its runs are reached and
  ended `restored`, with no layer events of its own. So a build reports every run in the plan,
  whether it ran or not.
- **A block's `outcome`** is `failed` when a run in it failed,
  `cancelled` when the build was cancelled while it ran, and `restored` when
  every step in it was restored. Otherwise it's `ran`, for a block with no step
  that ran or was restored too (an `IF` whose branch holds only a `TRIGGER`).
- **A step's `duration` is its run alone**, waiting for what it left
  running included
  ([wrapp/processes-and-mounts.md § "A `RUN`'s processes"](../wrapp/processes-and-mounts.md#a-runs-processes)).
  Keeping its layer is reported apart (`layer-keeping-*`, on the step's
  run), and counts toward its block's `duration`, as restoring a layer
  found partway through the block does (a stage's layer is restored before
  its `STAGE` is reached, so not in its `duration`). A layer that can't be kept as the step ends, as a process is alive
  or a mount in place ([building/what-builds-keep.md § "Where a layer is kept"](../building/what-builds-keep.md#where-a-layer-is-kept)), is kept
  once nothing is, with `after` naming the step. It's reported on the run
  at whose end that is: the `STOP`, `WAIT` or `UNMOUNT`, after its
  `statement-ended`, or the block, before its.
- **A `MOUNT` isn't a step, but the build runs it**: it's ended as a step
  is, its outcome `ran`, `restored`, `failed` or `cancelled`. One that fails
  fails the build naming its line ([MOUNT](../wrapp/instructions/mount.md)).
  Its `handled-by` names its mount type when that's a registered handler's
  ([Handlers a step uses](#handlers-a-step-uses)).
  So are an `UNMOUNT`, a `RUN --detach`, a `STOP` and a `WAIT`. A `RUN --detach` ends once
  its process has started (with a `READY` in its `WITH`, once it's ready). The
  process's own end is its `process-ended`, which every started process
  has, as wrappa stops what's still alive at its stage's end, at a failure
  and when the build is cancelled.
- **The plan's warnings are in the plan**, not reported again. A
  `warning` event is one the build comes across as it runs. Its
  `statement` is the statement it's about, when it's about one, and `run`
  the run too, when it's about one run rather than what's written; `at` is
  where that's written, if anywhere. It has a **`check`**, a check's
  id ([check-ids.md](../check-ids.md)), only when a check found it, such as
  `icon-not-icns` for an icon a step made. Most have none.

## Every run is in the plan

The build reports nothing the plan doesn't hold, so a reader never meets
a run it can't look up.

- **An unpacker chosen while building is part of its step**, named in its
  `handled-by` ([Handlers a step uses](#handlers-a-step-uses)).
- **A step whose key is worked out when built** is reached when its key is
  known. When that key lets the build restore a later layer than it found
  before, the restore is reported on the run of the step that layer was
  kept after, and the steps it covers are `restored`.
- **What the build's processes do** is reported on the run that started
  them: a `RUN --detach`'s, for a started process's output and the triggers of
  the signals watching it. What a mount type's remove steps write is
  reported on the `UNMOUNT`'s run, or, for a mount removed at its stage's
  end, on its `MOUNT`'s.

## Why a step ran

`cache-miss-reason` says why a step ran rather than being restored. It's on
the first step of its chain that ran, as a step after it ran because it did.
That's past any that ran with their own key unchanged and keep no layer,
such as an `ADD`. It's also on a stage's first step that ran because the stage
or folder it's built `FROM` changed. It's never on a restored step, a statement
worked out while planning, a build with `--cache off`, or a build with nothing
to compare to. When each reason is given is in
[building/what-builds-keep.md § "Why a step ran"](../building/what-builds-keep.md#why-a-step-ran).

| `kind` | With | In short |
| --- | --- | --- |
| `changed` | `differs`, a list | the step, or something it reads, changed |
| `new` | | no earlier build had a step here |
| `pruned` | | nothing changed, but its layer is gone |
| `from` | `stage`, its name, or `folder`, its path | what its stage is built `FROM` changed |
| `always` | `reason`: `session-store` or `known-when-built` | it can never be restored |

Each of `differs` is `{"input", "name"?, "before"?, "after"?}`. `input` is the
part of the key that differs: `text`, `source`, `store`, `program`, `path`,
`alive`, `unpacker` or `revision`. `name` is what it is, where there's one
to give: a path, an input's or store's name, a `${…}`'s expression.
`before` and `after` are its values where there are values to read (text,
a `${…}`'s value), never a hash. Each is absent where there's
nothing to give.

## Every start has its finish

Every `*-started` has its `*-finished`, whatever happens, so a reader never
leaves a note of something going on. Its `outcome` is `succeeded`, `failed`
(with `error`) or `cancelled`. A wait for a lock ends with `lock-taken` or
`lock-given-up`. A cancelled build ends what it had started, then each
block still open, innermost first, each `cancelled`, then itself.

## An error

A failed `statement-ended`, a failed `*-finished` and a failed
`build-finished` carry `error`, the [`WrappaError`](../swift-api.md#failing) as JSON. A
block that failed because a run in it did carries none: that run's
`statement-ended` has it.

```json
{
  "code": "step-failed",
  "message": "Exited with status 1",
  "run": 28,
  "statement": 31,
  "at": {"file": "app.wap", "line": 46, "column": 5},
  "exit-code": 1,
  "last-lines": ["Hunk #1 FAILED at 214.", "1 out of 1 hunk FAILED -- saving rejects to file sky.dnr.rej"]
}
```

- **`code`** is its [code](../swift-api.md#failing), **`check`** the id of the check it
  has, when it has one ([check-ids.md](../check-ids.md)), most step failures
  having none, and **`message`** what went wrong there
  (`Exited with status 1`), which doesn't name the step, as its place says
  where. `WrappaError`'s `summary`, which the CLI prints, does, by its
  keyword and where it's written: `RUN (app.wap:46) failed: exited with status 1`.
- **Where it happened**, when it happened somewhere: `run`, `statement`
  and `at`, so a reader needs no plan to say where.
- **What else it knows**, where it applies. What else a
  [code](../swift-api.md#failing) has beyond these is in its `message` only:
  - `problems`, planning's, or those of a check made once the build has its
    plan (`no-app-id`, an icon in the app that isn't there): each `{"check", "severity", "at"?, "message"}`,
    printed as `lint` prints them. `at` is absent for one about no place in a
    file.
  - `failures`, a download's: each `{"url", "reason"}`, in the order tried.
  - `exit-code` and `last-lines`.
  - `lock` and `holder`: the lock it waited for and its holder, as
    `lock-waiting` has them.
- **A planning failure** has no plan: `build-finished` follows
  `build-started` at once, its `error` the `problems`. `problems` after
  `build-planned` are those of a check made since, not planning's.

## Triggers

`signal-triggered` is a [signal](../glossary.md#signal) triggered
([wrapp/variables-and-signals.md § "Following a build"](../wrapp/variables-and-signals.md#following-a-build)):

- **`signal`** is its name as the target's `.wap` file names it, a module's
  with its namespace (`wine::busy`). **`data`** is an object of its fields.
- **`run`** is where it happened: the `TRIGGER`'s run, or, for one an
  `ON` made, the run of what the `ON` heard (a `TRIGGER`, a `SET`, a code instruction's event). A
  watcher's is the run whose process it watches, otherwise the step
  running, or `null` when nothing is.
- **`by`** says what caused it:
  - `{"trigger": <id>}`, a `TRIGGER`, by its statement's id;
  - `{"on": <id>, "trigger": <id>}`, an `ON` that heard another trigger or
    a variable's change (a `SET`), and the `TRIGGER` in its body;
  - `{"watcher": <id>}`, a watcher: the `SIGNAL` it's declared in, or the
    `ON` it's written in place in.
- **`replayed`** is `true` for a lasting trigger reported again for a
  restored layer, and for what an `ON` triggered on hearing it.
- **A `TRIGGER`'s `signal-triggered` follows its `statement-reached`.**

## Locks

- **A `lock`** is the lock's `kind`, `store` or `download`, and its `key`.
  A store's lock has its sharing (`shared-by`) and the names of the
  stores in this build that use it (`stores`), which say which lock it is
  ([wrapp/instructions/lock.md](../wrapp/instructions/lock.md)).
  A download's key is its checksum
  ([building/what-builds-keep.md § "The download cache"](../building/what-builds-keep.md#the-download-cache)).
- **A `holder`** is who holds the lock, as its holder recorded itself
  ([wrapp/stores.md § "How a lock is held"](../wrapp/stores.md#how-a-lock-is-held)):
  `{"pid", "kind", "app", "name"?, "since"}`. That's the process holding it, `build`
  or `app`, the id of the app being built or run, the app's name when the
  holder knows it, and when it took the lock, written as RFC 3339 does
  (`2026-12-01T10:00:00+11:00`).
  It's absent when none is recorded.

## Handlers a step uses

- **A step a handler takes part in** (an unpacker, a path scheme's
  download, a command runner, an editor, a mount type) has
  **`handled-by`**: the names of those handlers as
  [extension-points.md § "Which one is used"](../extensions/extension-points.md#which-one-is-used)
  writes them (`["zstd:2"]`). It's a list of names, where the plan's
  `handled-by` is a list of objects. A step no handler takes part in has
  `[]`.
  A path scheme is named only for a download it makes: one that only
  resolves a path to another, or to a file, takes no part. wrappa's own,
  its `https` and its unpacking, are never named.
- **`statement-reached`'s are those known before it runs.**
  `statement-ended`'s, for one that was run (a restored one has none), are
  every handler that took part: `statement-reached`'s first, then those
  chosen only as it ran. Those are the unpacker of an archive inside
  another, or of one a registered scheme downloads, read only as the step
  unpacks it
  ([extensions/protocol/actions.md § "The actions"](../extensions/protocol/actions.md#the-actions)).
- **A code instruction's calls are part of its execute step**, with no
  runs of their own: their output is the step's
  ([extensions/executable-handlers.md § "When it's built"](../extensions/executable-handlers.md#when-its-built)).

## Examples

From a build of the example in
[plan.md § "An example"](plan.md#an-example),
whose runs these name, with only its icon changed since the build before,
except where an example says otherwise. Every event has `build` and `time`,
left out here after the first.

<details>
<summary>The events of a build, from its start to its end, and of builds that fail or are cancelled</summary>

**The start.** `build-planned`'s `plan` is that example's.

```json
{
  "kind": "build-started",
  "build": "6f1c2e0a-8d4b-4c1e-9a7f-2b3c4d5e6f70",
  "time": "2026-12-19T10:42:00.000+11:00",
  "format": "wrappa-events/1",
  "wrappa": {"version": "0.4.0", "revision": "3f9ac21e"},
  "file": "/Users/you/beneath-a-steel-sky/app.wap",
  "target": "game",
  "inputs": {"edition": "cd"},
  "cache": "all",
  "out": "/Users/you/Games/Beneath a Steel Sky.app"
}
```

**A statement with nothing to run, the restore, and a step run again with
its key unchanged.** Stage `scummvm`'s layer, kept after run 14 at its end
as `game` is built `FROM` it, is restored as the build reaches that stage,
before any of the runs it restores is reached.
Run 16, an `ADD`, which keeps no layer, runs again, with no reason, its
download from the download cache:

```jsonl
{"kind": "statement-reached", "run": 10, "ends": false, "unchanged": true}
{"kind": "layer-restoring-started", "run": 14}
{"kind": "layer-restoring-finished", "run": 14, "outcome": "succeeded", "duration": 0.41}
{"kind": "statement-reached", "run": 11, "ends": true, "unchanged": true}
{"kind": "statement-reached", "run": 12, "ends": false, "unchanged": true}
{"kind": "statement-reached", "run": 13, "ends": false, "unchanged": true}
{"kind": "statement-reached", "run": 14, "ends": true, "unchanged": true}
{"kind": "statement-ended", "run": 14, "outcome": "restored", "duration": 0}
{"kind": "statement-ended", "run": 11, "outcome": "restored", "duration": 0.002}
{"kind": "statement-reached", "run": 15, "ends": true, "unchanged": true}
{"kind": "statement-reached", "run": 16, "ends": true, "unchanged": false, "handled-by": []}
{"kind": "download-started", "run": 16, "url": "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip"}
{"kind": "download-finished", "run": 16, "url": "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip", "outcome": "succeeded", "size": 41600000, "duration": 0.0, "from-cache": true, "unpacked": 3.02}
{"kind": "statement-ended", "run": 16, "outcome": "ran", "duration": 3.02, "handled-by": []}
```

**The step that changed, in an `IF`'s branch**, with why it ran. The `IF`
comes after run 16 ran in its chain, so it isn't unchanged:

```jsonl
{"kind": "statement-reached", "run": 17, "ends": true, "unchanged": false}
{"kind": "statement-reached", "run": 18, "ends": true, "unchanged": false, "handled-by": [], "cache-miss-reason": {"kind": "changed", "differs": [{"input": "source", "name": "icon.icns"}]}}
{"kind": "statement-ended", "run": 18, "outcome": "ran", "duration": 0.061, "handled-by": []}
{"kind": "statement-ended", "run": 17, "outcome": "ran", "duration": 0.063}
```

**An `ON` reached, a `FOR`'s first round, a step's output, keeping its
layer, and triggers.** The second trigger is the `ON`'s, hearing the
first:

```jsonl
{"kind": "statement-reached", "run": 19, "ends": false, "unchanged": false}
{"kind": "statement-reached", "run": 20, "ends": true, "unchanged": false}
{"kind": "statement-reached", "run": 21, "ends": true, "unchanged": false, "handled-by": []}
{"kind": "statement-ended", "run": 21, "outcome": "ran", "duration": 0.052, "handled-by": []}
{"kind": "statement-reached", "run": 22, "ends": true, "unchanged": false, "handled-by": []}
{"kind": "output", "run": 22, "stream": "stdout", "line": "patching file sky.dnr"}
{"kind": "statement-ended", "run": 22, "outcome": "ran", "duration": 1.381, "handled-by": []}
{"kind": "layer-keeping-started", "run": 22}
{"kind": "layer-keeping-finished", "run": 22, "outcome": "succeeded", "duration": 0.9, "size": 1048576}
{"kind": "statement-reached", "run": 23, "ends": false, "unchanged": false}
{"kind": "signal-triggered", "run": 23, "signal": "patched", "data": {"patch": "subtitles"}, "by": {"trigger": 32}, "replayed": false}
{"kind": "signal-triggered", "run": 23, "signal": "announced", "data": {"patch": "subtitles"}, "by": {"on": 29, "trigger": 28}, "replayed": false}
```

**A code instruction's use**, a block whose statement runs in it:

```jsonl
{"kind": "statement-reached", "run": 34, "ends": true, "unchanged": false}
{"kind": "statement-reached", "run": 35, "ends": true, "unchanged": false, "handled-by": []}
{"kind": "statement-ended", "run": 35, "outcome": "ran", "duration": 0.3, "handled-by": []}
{"kind": "statement-ended", "run": 34, "outcome": "ran", "duration": 0.31}
```

**A download, in a first build, waiting for another build making it:**

```jsonl
{"kind": "download-started", "run": 16, "url": "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip"}
{"kind": "lock-waiting", "run": 16, "lock": {"kind": "download", "key": "sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593"}, "holder": {"pid": 4121, "kind": "build", "app": "com.example.beneath-a-steel-sky", "since": "2026-12-19T10:41:12+11:00"}}
{"kind": "lock-taken", "run": 16, "lock": {"kind": "download", "key": "sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593"}}
{"kind": "download-finished", "run": 16, "url": "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip", "outcome": "succeeded", "size": 41600000, "duration": 2.5, "from-cache": true, "unpacked": 3.02}
```

**A store's lock, given up** when the build is cancelled, were `fc-cache`
(run 33) to mount a cache store, `font-cache`, while the app holds it:

```jsonl
{"kind": "lock-waiting", "run": 33, "lock": {"kind": "store", "key": "com.example.beneath-a-steel-sky.font-cache", "shared-by": "app-bundle-id", "stores": ["font-cache"]}, "holder": {"pid": 3870, "kind": "app", "app": "com.example.beneath-a-steel-sky", "name": "Beneath a Steel Sky", "since": "2026-12-19T09:15:40+11:00"}}
{"kind": "lock-given-up", "run": 33, "lock": {"kind": "store", "key": "com.example.beneath-a-steel-sky.font-cache", "shared-by": "app-bundle-id", "stores": ["font-cache"]}, "reason": "cancelled"}
```

**A step that fails**, its block, then the build:

```jsonl
{"kind": "statement-ended", "run": 28, "outcome": "failed", "duration": 0.31, "handled-by": [], "error": {"code": "step-failed", "message": "Exited with status 1", "run": 28, "statement": 31, "at": {"file": "app.wap", "line": 46, "column": 5}, "exit-code": 1, "last-lines": ["Hunk #1 FAILED at 214."]}}
{"kind": "statement-ended", "run": 20, "outcome": "failed", "duration": 5.03}
{"kind": "statement-ended", "run": 15, "outcome": "failed", "duration": 11.31}
{"kind": "build-finished", "outcome": "failed", "duration": 11.92, "steps": {"ran": 7, "restored": 1, "failed": 1, "cancelled": 0}, "error": {"code": "step-failed", "message": "Exited with status 1", "run": 28, "statement": 31, "at": {"file": "app.wap", "line": 46, "column": 5}, "exit-code": 1, "last-lines": ["Hunk #1 FAILED at 214."]}}
```

**A build cancelled while a step's layer is kept**, the step having
ended `ran`: what it had started, each open block, then the build.

```jsonl
{"kind": "layer-keeping-finished", "run": 22, "outcome": "cancelled", "duration": 0.4}
{"kind": "statement-ended", "run": 20, "outcome": "cancelled", "duration": 1.83}
{"kind": "statement-ended", "run": 15, "outcome": "cancelled", "duration": 4.92}
{"kind": "build-finished", "outcome": "cancelled", "duration": 5.53, "steps": {"ran": 4, "restored": 1, "failed": 0, "cancelled": 0}}
```

**A started process's output, its end, and a layer kept once it has
ended**, were stage `game` to run `RUN --detach ./serve-music.sh AS server`
(run 36), a step beside it (run 38), then `STOP server` (run 40). The
layer holding run 38's result is kept once the server is stopped:

```jsonl
{"kind": "output", "run": 36, "process": "server", "stream": "stdout", "line": "GET /music/track01.ogg 200"}
{"kind": "statement-reached", "run": 40, "ends": true, "unchanged": false}
{"kind": "process-ended", "run": 36, "process": "server", "outcome": "stopped", "duration": 6.15}
{"kind": "statement-ended", "run": 40, "outcome": "ran", "duration": 0.21}
{"kind": "layer-keeping-started", "run": 40, "after": 38}
{"kind": "layer-keeping-finished", "run": 40, "after": 38, "outcome": "succeeded", "duration": 0.9, "size": 42991616}
```

**Signing, installing on another volume, and the end:**

```jsonl
{"kind": "signing-started", "identity": "ad hoc"}
{"kind": "signing-finished", "outcome": "succeeded", "duration": 2.2}
{"kind": "installing-started", "path": "/Volumes/Games/Beneath a Steel Sky.app", "copies": true, "replaced": true}
{"kind": "installing-finished", "outcome": "succeeded", "duration": 41.3}
{"kind": "build-finished", "outcome": "succeeded", "duration": 58.94, "steps": {"ran": 11, "restored": 1, "failed": 0, "cancelled": 0}}
```

**A planning failure**: no plan, and every problem, each placed.

```json
{"kind": "build-finished", "outcome": "failed", "duration": 0.21, "steps": {"ran": 0, "restored": 0, "failed": 0, "cancelled": 0}, "error": {"code": "problems", "message": "app.wap:37:5: /Users/you/beneath-a-steel-sky/icon.icns is outside the app, and nothing allows reading it: allow it (--allow-path), pin it with --checksum, or give it as an input", "problems": [{"check": "path-not-allowed", "severity": "error", "at": {"file": "app.wap", "line": 37, "column": 5}, "message": "/Users/you/beneath-a-steel-sky/icon.icns is outside the app, and nothing allows reading it: allow it (--allow-path), pin it with --checksum, or give it as an input"}]}}
```

</details>
