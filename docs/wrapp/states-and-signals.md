# States and signals

States and signals let a `.wap` file report its progress, and react to what
happens while it runs: a progress bar for a long installer, or a build that
fails at once when an installer is stuck, in place of waiting forever.

```dockerfile
SIGNAL copying
  PARAM installer --kind=process
  ON LOG "${param.installer.output}" MATCHES "Copying (?<done>\d+) of (?<total>\d+)"
  FIELD done --kind=number
  FIELD total --kind=number
END

STAGE game
  SIGNAL stuck ON STALLED "Resources/games" --for=10m   # nothing written for ten minutes
  RUN --monitor-process=copying --fail-when=stuck ./install-data.sh
END
```

A caller following the build sees each `copying` trigger, with its `done` and
`total`, and the build fails if `Resources/games` stops growing for ten
minutes.

A `.wap` file has two kinds of thing that change while it runs, kept apart:

- **A [state](../glossary.md#state)** is a value that's always there and can
  change: a phase, a count of files copied. A step reads it where the run
  order reaches it ([States](#states)).
- **A [signal](../glossary.md#signal)** is something happening: a log line
  matching, a process ending. It has no value of its own, only each
  [trigger](../glossary.md#trigger), which an [`ON`](instructions.md#on)
  listens for ([Signals](#signals)).

Whoever runs a build follows it through its signals' triggers ([Following a
build](#following-a-build)), and nothing a step reads depends on when a
signal triggers during a build, as a build's `ON` may only trigger signals
([Where `ON` can be written](#where-on-can-be-written)).

## States

A state is declared with [`STATE`](instructions.md#state), which makes one
state, a [handle](../glossary.md#handle) written by its name
(`SET phase`, `ON STATE CHANGE phase`). Its value is read as
`${state.<name>}` ([value-expressions.md](value-expressions.md)), and changed
by [`SET`](instructions.md#set).

```dockerfile
STATE phase = "starting"
SET phase = "installing"
RUN echo ${state.phase}      # "installing"
```

- **Which stages can name it is scoped**: it has inherited scope and is
  never declared twice, as a `CONST`
  ([blocks-and-scope.md § "Inherited scope"](blocks-and-scope.md#inherited-scope)).
  It's named where it's declared and in the stages built from there, and in
  every stage, for a top-level one.
- **It's one state, with one value along the build's run order**, as a
  variable in a script is: a step reads what the last `SET` the build ran
  left it as, in whichever stage. The run order is fixed by the target
  ([The run order](#the-run-order)), so what a step reads is the same in
  every build of that target.
- **A stage that wants a value of its own declares a state of its own**,
  which no sibling can name; one that wants its context's value reads a
  shared one. Which is meant is written down, not implied by where the stage
  sits.

  ```dockerfile
  STATE arch = "x86_64"

  STAGE prefix32
    STATE prefix-arch = "i386"   # this stage's own: no sibling can name it
    SET arch = "i386"            # the shared one: read as "i386" by what runs after this
  END
  ```

- **A step reads a state's value when it's reached.** In a build that's
  where the run order reaches it, worked out when it's planned. In a
  [`LAUNCH` block](instructions.md#the-block-form) it's when the app gets
  there.
- **A step that reads one keys its layer by the value**
  ([building/layers.md](../building/layers.md)), so a stage built for two
  targets, which reach it with different values, may build twice.
- **A custom instruction can return one**, which the caller names with `AS`
  ([instructions.md](instructions.md)).
- **A module's states** are read as `${wine::state.<name>}`; a `SET` can't
  change one ([modules/overview.md](../modules/overview.md)).

### Known when planning

When a value is known is a property of the value
([execution-model.md § "When a value is known"](../execution-model.md#when-a-value-is-known)).
For a state:

- **In a build, every state is known when planned.** A build's `SET`s are in
  its run order, which is worked out when it's planned, and a build's `ON`
  can't `SET` ([Where `ON` can be written](#where-on-can-be-written)), so a
  build's states are plain variables. A step's key is worked out from the
  plan, before the step runs ([building/layers.md](../building/layers.md)),
  and includes the states it reads.
- **A build's `SET` may only read what's known when planned**: inputs,
  `CONST`s, `PARAM`s, states, and values written out.
  `SET dir = "${state.dir}/${input.edition}"` is fine. One that reads
  something known only later fails the plan
  ([execution-model.md § "What may be computed when"](../execution-model.md#what-may-be-computed-when)).
- **A one-program `LAUNCH` is recorded with what's known when planned**,
  a state read at its value at the build's end. Its program's path must be
  known when planned, or the plan fails (`known-when-reached`), as a
  launch that works its program out is a block. Its arguments may read
  `${platform.…}` too, worked out on the Mac the app is opened on; anything
  else they read must be known when planned
  ([building/planning.md § "Its schema"](../building/planning.md#its-schema)).
- **In a `LAUNCH` block, a `SET` in an `ON` body makes its state known only when
  reached**, from the `ON`'s line on, as when it runs and what it sets
  depend on what happens while the app runs. What reads it is left for the
  launch to work out.
- **A step in a `LAUNCH` block may read any state**: it has no key, and runs
  when the app does.

## Following a build

Whoever runs a build (the person running `wrappa build`, or a program using
the [Swift API](../swift-api.md)) can follow it as it runs
([execution-model.md § "Following a build"](../execution-model.md#following-a-build)).

### The builder's events

The builder reports what it's doing, each as it happens: each
[statement](../glossary.md#statement) the run order reaches, starting and
finishing, a layer restored, a wait for a store's lock. A statement is
named by its stage, its place among the stage's steps if it's a
[step](../glossary.md#step), and its line in the `.wap` file, as Docker's
output names one (`#5 [game 3/7] RUN ./install.sh`).

These, and the build's [triggers](../glossary.md#trigger), are one stream,
in the order they happen: what `wrappa build --progress json` prints
([cli.md § "Progress"](../cli.md#progress)) and a caller of the
Swift API reads ([swift-api.md § "Building"](../swift-api.md#building)).

| `kind` | When | Its fields, besides `kind`, `build` and `time` |
| --- | --- | --- |
| `build-started` | the build begins, after planning | `format` (`wrappa-events/1`), `target` (a stage's name, or `null` for the default build) |
| `build-finished` | it ends | `outcome` (`succeeded`, `failed` or `cancelled`), `duration` |
| `stage-started` | a stage begins | `stage` |
| `stage-finished` | it ends | `stage`, `outcome` (`built`, `restored`: every step from a layer, `failed` or `cancelled`) |
| `statement-started` | the run order reaches a statement | `statement` (below), `handled-by` (below) |
| `statement-finished` | it's done | `statement`, `outcome` (`ran`, `restored` from a layer, `failed` or `cancelled` for one the build runs; `planned` for one worked out while planning), `decided`, `result`, `duration`, `handled-by` (below) |
| `trigger` | a signal is triggered | `signal` (its name as the target's `.wap` file names it, a module's with its namespace: `wine::busy`), `data` (an object of its fields), `replayed` (`true` for a lasting trigger reported again for a restored layer) |
| `lock-waiting` | a lock is taken by another, and the step waits | `lock` (below), `holder` (as the lock file records it, [stores.md § "How a lock is held"](stores.md#how-a-lock-is-held)) |
| `lock-taken` | the lock it waited for is its | `lock` |
| `download-progress` | a download goes on, at most once a second for each | `url`, `received` (bytes), `total` (bytes, or `null` when the server doesn't say) |
| `output` | a statement or started process writes a line | `source` (`{"statement": <statement>}`, or `{"process": <its AS name, or null>}`), `stream` (`stdout` or `stderr`), `line` |
| `output-dropped` | lines were dropped for a reader that fell behind ([swift-api.md § "Building"](../swift-api.md#building)) | `source`, `count` |
| `warning` | something worth knowing that isn't an error (a hint not followed, an input given that isn't read) | `message`, `at` (where in a `.wap` file, if anywhere) |
| `signing-started`, `signing-finished` | the app is signed | `identity` (`ad hoc`, or the identity's name) |
| `installed` | a build given a destination put the app there | `path`, `replaced` (`true` when an app was there) |

- **`build`** is the build's id, the same in every event of one build and in
  its log entries; **`time`** an ISO 8601 time with its offset.
- **A `statement`** is `{"keyword": "RUN", "written": "RUN ./install.sh",
  "when": "built", "number": 5, "position": 3, "stage": "game", "of": 7,
  "at": {"file": "app.wap", "line": 12}, "via": [], "planned": "RUN
  ./install.sh"}`, as the plain form writes it: `#5 [game 3/7] RUN
  ./install.sh`, the same fields as a statement in the plan
  ([building/planning.md § "Its schema"](../building/planning.md#its-schema)).
  - **`written`** is its line as written, continuation lines joined (a
    block's, its first line); for one a handler's answer made, the line the
    handler gave.
  - **`when`** is `built` for a statement the build runs (a step, a
    `MOUNT`), and `planned` for one worked out while planning: a
    declaration, a `SET`, an `IF`, a `FOR`, an `APP`, a `LAUNCH`, a `USE`,
    a `REGISTER`, a `SIGNAL`, an `ON`, a `TRIGGER`, a `LAYER-HINT`, a
    custom instruction's use.
  - **`number`** counts the build's steps in the run order, from 1, on
    through the [`ON BUILD END`](instructions.md#on-build-end) steps, as
    planned: a stage the build doesn't build at all (below) keeps its
    steps' numbers, so a step has the same number whether or not layers
    were restored. **`position`** is its place among its stage's steps, of
    **`of`**. A statement that isn't a step has `null` for `number` and
    `position`, and one at the top level with a target, which has no steps,
    `null` for `of` too.
  - **`via`** names the custom instructions it was expanded from,
    outermost first, as the plan's does.
  - **`planned`** is a step's line as planned, its values filled in and
    its paths in full; `null` for a statement that isn't a step.
- **A statement is reported each time the run order reaches it**, but a
  `STAGE`, which has `stage-started` and `stage-finished`, and a step at the
  top level with a target, skipped there as there's no tree, which has no
  effect at all
  ([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).
  A branch not taken, and a stage the build doesn't build, aren't reached.
  A statement's closing words (`END`, `ELSE`) belong to it, and have no
  events of their own.
- **A definition's statements are reached only through what uses it**: a
  `SIGNAL`'s body where a step arms the signal, a `REGISTER INSTRUCTION`'s
  where a use expands it, a `REGISTER KIND`'s never (it's a kind's schema).
  A handler block's statements (an unpacker's, a path scheme's, an
  editor's, a command runner's, a mount type's) are part of the step they
  take part in, listed under its `handled-by` in the plan, with no events of
  their own.
- **A `PARAM` is reported where it's given its value**, with that value as
  its `result`, as an `INPUT`'s is: the built file's own as its top level
  starts, each its default; a custom instruction's at each use, after the
  use's own events and before its body's statements; a module's at its
  first `USE`, with the value the `USE` gives or its default; a
  `SIGNAL`'s just before the `statement-started` of the step that arms it,
  once each time it's armed, its `result` the handle's name, or `null` for a
  `RUN`'s own process (never for a step restored from a layer, which
  doesn't run, so arms nothing). A command runner's `PARAM`s are listed first
  among its statements in the `RUN`'s `handled-by`, with their values, and
  have no events of their own. A `PARAM` given no value has its default.
- **A statement worked out while planning** has its two events one after
  the other, its outcome `planned`: nothing runs, and they say where in the
  run order it took effect. **`decided`** is what an `IF` decided
  (`taken`, `not taken`, and with more than one branch `branch 2 taken`,
  `ELSE taken` or `no branch taken`) or a `FOR`'s rounds (`2 rounds`).
  **`result`** is what a `CONST`, `STATE` or `SET` came to, when it isn't
  what its expression says as written, and an `INPUT`'s value. Both are
  `null` where they don't apply. An `IF`'s events come before its taken
  branch's statements, which follow them; a branch not taken has none. A
  `FOR`'s body's statements are reported for each round.
- **An `ON`'s body's statements are reported each time it runs**, the
  build's watchers' and code instructions' triggers' included.
- **A custom instruction's use** is reported, then its body's statements,
  each with `via`. **A code instruction's execute step** is a step of its
  own, its `keyword` its statement's instruction as the statement's line
  names it (`INSTALL-FONTS`, `FONTS::INSTALL`), and its `at` the
  statement's line; its use isn't reported apart from its steps. The calls
  its work makes are part of it, with no events of their own: their output
  is the step's
  ([extensions/executable-handlers.md § "When it's built"](../extensions/executable-handlers.md#when-its-built)).
- **A statement a handler takes part in** (an unpacker, a path scheme's
  download, a command runner, an editor, a mount type) has, in
  `statement-started`, **`handled-by`**: the names of those handlers as
  [extension-points.md § "Which one is used"](../extensions/extension-points.md#which-one-is-used)
  writes them (`["zstd:2"]`), which the plain form shows after the step as
  `# unpacked by zstd:2`. A statement no handler takes part in has none.
  `handled-by` is a key of the event itself, a list of names. A path
  scheme is named only for a download it makes: one that only resolves a
  path to another, or to a file, takes no part. wrappa's own, its `https`
  and its unpacking, are never named.
- **`statement-finished` has `handled-by` too**, for one that was run (one
  restored from a layer has none): every handler that took part, named the
  same way, `statement-started`'s first, then those chosen only as it ran,
  which `statement-started` can't name: the unpacker of an archive inside
  another, or of one a registered scheme downloads, read only as the step
  unpacks it
  ([extension-points.md § "Which one is used"](../extensions/extension-points.md#which-one-is-used)).
- **An end step is named by the stage whose `ON BUILD END` registered it**
  (`null` for a top level's), and positioned among the end steps:
  `position` and `of` count the end steps, in the order they run, not its
  stage's. The end steps have no `stage-started` or `stage-finished` of
  their own.
- **A `TRIGGER`'s `trigger` event follows its `statement-finished`.**
- **A `MOUNT` isn't a step, but the build runs it**: `when` is `built`, and
  its outcome `ran`, `restored`, `failed` or `cancelled`. One that fails
  fails the build naming its line ([instructions.md § "MOUNT"](instructions.md#mount)).
- **The plan's warnings** (an input given that the target never reads) are
  reported as `warning` events right after `build-started`, before the
  first stage starts.
- **A restored statement is reported as any is**: each step and `MOUNT` a
  restored layer covers has its own events, with the outcome `restored`,
  and a statement worked out while planning among them is `planned` as
  ever. A stage the build doesn't build at all, as nothing still to run
  reads it ([building/layers.md](../building/layers.md)), has no events.
- **A `lock`** is `{"key": "com.example.beneath-a-steel-sky.saves", "shared-by":
  "app-bundle-id", "stores": ["saves"]}`: the lock's key and sharing, which
  say which lock it is ([stores.md § "How a lock is held"](stores.md#how-a-lock-is-held)),
  with the names of the stores in this build that use it.
- **The list grows**: a reader ignores a `kind` it doesn't know and a field
  it doesn't know, so a later wrappa can add both. A field is never removed
  or given another meaning within one `wrappa-events/1`, which
  `build-started` carries as its `format`.

### Its signals

- **A caller follows a build's signals, not its states**: each trigger is
  reported with its data ([A trigger's data](#a-triggers-data)). A progress
  bar keeps the last trigger's data. A `.wap` file publishes a state it wants
  followed with an `ON STATE CHANGE` that triggers a signal
  ([Where `ON` can be written](#where-on-can-be-written)).
- **Whoever runs a build can follow any signal in its plan**, by name. A
  signal in an `IF` branch not taken, or in a stage the target doesn't need,
  isn't in the plan, so a caller can check before the build starts that it
  has the signals it needs ([building/planning.md](../building/planning.md)).
  An `ON` with its watcher written in place is an unnamed signal, so it has
  no name to follow: it isn't in the plan, and its own triggers aren't
  reported, only the signals its body triggers.
- **A trigger that follows the run order is reported when the build reaches
  it**, before the line after it: a [`TRIGGER`](instructions.md) between
  steps, and one from a state changing or a condition becoming true, at the
  `SET` that does it, and one an `ON SIGNAL`'s body triggers on hearing a
  lasting trigger, right after the trigger it heard. It's *lasting*: when a
  layer is restored, the lasting triggers of the steps it covers are
  reported again, in order, from the plan being built, not from the layer,
  so a caller hears the same whether the build ran or was restored, and
  hears the data the `.wap` file now gives even when it has changed since the
  layer was made ([building/layers.md](../building/layers.md)).
- **A trigger that follows a process is a *moment***: a log line, a file
  appearing, a process ending, a spell of [`QUIET`](#quiet-nothing-for-a-while),
  a code instruction's own trigger as it works
  ([A code instruction's signals](#a-code-instructions-signals)), and what
  an `ON` triggers on hearing one. It's reported as it happens and never
  replayed: a step restored from a layer runs nothing, so nothing triggers.
- **No step reads a signal**, so a `TRIGGER` written only to be followed
  changes no cached layer.
- **A caller can check a signal's shape before anything is built**: the
  plan gives each signal it can follow with its data's schema, the JSON
  form of its `FIELD`s ([types.md § "The JSON form"](types.md#the-json-form),
  [building/planning.md](../building/planning.md)). So a caller that
  expects a shape (a `name` that's one of its phases) checks the plan with
  any JSON Schema validator, and refuses to build one that doesn't fit. The
  values a field may take are the `.wap` file's to say, with `--one-of`
  (`FIELD name --kind=text --one-of=installing-game,patching`).
- **No order is promised for a signal's triggers as a whole.** The lasting
  ones keep the run order, and the plan lists them in it, but a signal can
  also be triggered by an `ON` hearing a moment, whenever that happens,
  between or among them, so the order a caller hears a signal's triggers in
  isn't known before the build. A
  caller that relies on one (a phase that never goes back) checks the
  `.wap` files it builds itself.
- **Nothing follows a signal when the app runs.** A launch's signals are its
  own.

```dockerfile
SIGNAL install-phase
  ON MANUAL TRIGGER
  FIELD name --kind=text
END

STAGE game FROM wine::macfixes-11.23-build4
  TRIGGER install-phase --name=installing-game
  ADD ${input.disc-1} ${const.install-dir}/
  RUN ./setup.sh
  TRIGGER install-phase --name=patching
END
```

### The run order

A build's run order is fixed by its target, so it's known when planned, and
whatever a step reads is the same in every build of that target.

- **Stages run where a build of the target, one step at a time, would reach
  them: right before they're needed, not after, and not before.** A stage's
  `FROM` stage runs before its body; a stage it adds from runs at the step
  that adds from it, the stage needing it waiting there; a stage needed in
  two places runs at the first. This depends only on the target and the
  steps, never on the order stages are written in.
- **With `--target`, the top level runs first, without a tree**, so every
  top-level declaration and `SET` is in place before the first stage runs.
  Without one, the top level is one stage, and a stage it needs sees the top
  level as it stands at the step that needs it
  ([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).

  ```dockerfile
  STATE foo = "top level"
  STAGE base
    SET foo = "base"
  END
  STAGE builder
    RUN mkdir -p some && echo ${state.foo} > some/file    # "main body"
    SET foo = "builder"
  END
  STAGE main FROM base
    SET foo = "main body"
    ADD stage://builder/some/file Resources/
    RUN echo ${state.foo}                # "builder"
  END
  # the target main runs: base, main's body to its ADD, builder, the rest of main
  ```

- **The end steps come last**: once the target's last step has run, its
  [`ON BUILD END`](instructions.md#on-build-end) steps run, last-registered
  first, and the run order carries on through them. A state one sets is
  read by those after it, and a `LAUNCH` starts from after the last of
  them, each state at its value there.
- **Stages that set or read the same state, or arm, trigger or listen to the
  same signal (a `QUIET` reading it included), run one after another**, in
  the run order. wrappa builds
  stages side by side, for speed, only where they share none of these, so
  neither a step's values, an arming error, nor the order of the triggers
  that follow the run order depends on scheduling.

## Signals

A signal triggers each time its [watcher](../glossary.md#watcher) finds
something: a [watchable](../glossary.md#watchable), such as `LOG` or
`PROCESS`, written with its arguments. An [`ON`](instructions.md#on) runs its
body each time what it names triggers:

| `ON` … | Triggers when |
| --- | --- |
| `SIGNAL <signal>` | the named signal does, while it's armed: `ON SIGNAL copying`, its name written as a store's or a stage's is |
| `STATE CHANGE <state>` | the state's value changes: a `SET` to the value it already has isn't a change |
| `CONDITION <expression>` (`ON CONDITION state.copied == state.total`), as [`IF`](instructions.md#if) takes one | the expression becomes true |
| `LOG <path> MATCHES "<regex>"` or `CONTAINS "<text>"` | a line written to the file after the `ON` began listening has the text, or matches the regex |
| `FILE <path>` | the file appears |
| `GROWS <path>` | the folder's size changes |
| `STALLED <path> --for=<duration>` | the folder's size hasn't changed for that long, a [duration](types.md#text-with-a-meaning) (`--for=10m`) |
| `QUIET <signal>… --for=<duration>` | none of the named signals has triggered for that long ([`QUIET`](#quiet-nothing-for-a-while)) |
| `PROCESS <process> --start` | a matching process starts |
| `PROCESS <process> --end` | a matching process ends |
| `PROCESS <process> --window` | a matching process puts a window on screen |

A `SIGNAL` block's watcher may also be `MANUAL TRIGGER`: it triggers only
when a [`TRIGGER`](instructions.md) names the signal
([Declaring a signal](#declaring-a-signal)).

**Good to know**

- **A build's `ON` may only trigger signals**, so nothing a build makes
  depends on when a signal triggers.
- Triggers queue, and each is handled by every `ON` listening to it, in the
  order they're written, before the next.
- wrappa looks at each watcher once a second, and never misses a `LOG` line.

<details>
<summary>Full rules: writing ON, processes, queues, limits and how watchers are read</summary>

- **`ON` is always followed by a keyword naming its watchable**, so the
  forms never overlap. A handle (a signal, a state, a process) is written by
  its name, and a value is read with `${…}`.
- **A process** is a process's name: a signal's parameter of kind `process`
  (`ON PROCESS installer --end`), or one started with `AS`
  (`ON PROCESS wineserver --end`) ([Watching a process](#watching-a-process)).
  **`--named="<name>"`** in its place is any process on the Mac with exactly
  that name (`ON PROCESS --named="Steam" --start`).
- **A process's output is a file**, watched with `LOG`:
  `ON LOG "${param.installer.output}" MATCHES "…"`.
- **`--when=<condition>`** keeps only the triggers for which the condition
  holds.
- **Triggers queue**: each is handled by every `ON` listening to it before
  the next. **`--latest`** keeps at most one waiting for its `ON`, the
  newest, for a watcher that triggers faster than its `ON` keeps up.
- **Triggers without end fail a build**: an `ON` that triggers a signal it hears,
  directly or through others, would trigger for ever. More than 50,000
  triggers that follow the run order fail the plan
  ([cli.md § "Check ids"](../cli.md#check-ids), `too-many-steps`),
  and more than 50,000 coming, one after another, from one trigger as a
  build runs (a moment, and what the `ON`s hearing it trigger, and what
  those trigger) fail the build, naming the signals, as a step failing
  does, whatever step is running then. A body that triggers its own signal
  only while an `IF` holds can stop, so neither is an error before it
  happens. **Neither limit applies to a launch**: an `ON STATE CHANGE` that
  sets its own state may loop there for as long as it's written to, and a
  guard for a launch is [not decided yet](#not-decided-yet).
- **For one trigger, its `ON`s run in the order they're written**, each
  finishing before the next starts. So at launch an `ON` that sets states
  another reads comes first, and lint warns when one that reads a state is
  written above the one that sets it, for the same signal.

wrappa looks at each watcher once a second, and reads a `LOG` in order, so no
line is missed. A line ends at a line feed, a carriage return and a line
feed, or a carriage return alone, as a progress bar redraws its line with
one; a line longer than 1 MiB is read as lines of that length. A file that
starts with a UTF-16 byte order mark is read as UTF-16, as a Windows program
may write its log; any other as UTF-8. A watcher that can tell sooner may
trigger sooner: `PROCESS <process> --end` for a process wrappa started may
trigger as it ends.

</details>

### Declaring a signal

[`SIGNAL`](instructions.md#signal) names a watcher, so that several `ON`s can
listen to it, a step can arm it, or a module can export it, and declares the
parameters it's given, as a function does, and the fields of its data:

```dockerfile
SIGNAL copying
  PARAM installer --kind=process
  ON LOG "${param.installer.output}" MATCHES "Copying (?<done>\d+) of (?<total>\d+)"
  FIELD done --kind=number
  FIELD total --kind=number
END

SIGNAL steam-running ON PROCESS --named="Steam" --start

SIGNAL progress
  ON MANUAL TRIGGER
  FIELD done --kind=number
  FIELD total --kind=number
END
```

- **A block holds its [`PARAM`](instructions.md#param)s, in order, then its
  one `ON`**, a single line, with no body, naming its watcher, **and the
  `FIELD`s of its data**. Nothing else can be written in it. A signal with no
  parameters or fields can be written on one line.
- **Its watcher reads each parameter as `${param.<name>}`**, with lexical
  scope ending at the block's `END`, as a custom instruction's body reads
  its own. `PARAM` works the same in both, `--kind` and `--default`
  included. A parameter of a handle's kind is a handle in the block, under
  its name: `ON PROCESS installer --end`, its fields read as
  `${param.installer.output}`.
- **A `FIELD` declares a field of its data**, in the schema language
  ([types.md](types.md)). A `MANUAL TRIGGER` signal's fields are given as a
  `TRIGGER`'s options (`TRIGGER progress --done=3 --total=10`); another
  watcher's are what it finds, and a `FIELD` says what one is: a regex group
  is text, converted to a number by `FIELD done --kind=number`, or an error
  naming the line when it isn't one. As a build runs, that error fails the
  build, naming the watcher's line, as a step failing does, whatever step is
  running then; so does any data a watcher finds that doesn't fit the
  signal's `FIELD`s, as a `TRIGGER`'s wouldn't: text for a `bool` other
  than `true` or `false`, a number that isn't finite, a value not in its
  `--one-of`, or a field with no `--default` that an optional group left
  out.
- **A watcher's path outside the app is read as any path is**: allowed by
  an allowed path or an input's path, and checked as an `ADD`'s source is
  ([isolation.md § "Paths outside the app"](../isolation.md#paths-outside-the-app)),
  so `ON LOG /var/log/install.log …` needs `/var/log/install.log` allowed.
- **A `MANUAL TRIGGER` signal with `PARAM`s is an error**, as nothing would
  arm it. A `TRIGGER` naming any other signal is an error.
- **It has inherited scope**, as any declaration, and shares its names with
  states: a signal and a state are never named alike.
- **What's known when planning is substituted where it's declared**
  (`${const.…}`, `${input.…}`), **a `${param.…}` where it's armed, and a
  `${state.…}` as it's watched.**
- **One whose watcher can't exist where it's armed fails the plan.** A
  signal with no parameters declared at the top level, so armed there, whose
  watcher reads the tree (a `FILE` path in it) is an error, whether or not a
  target is given, as the same `.wap` file can be built either way
  ([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).
  So is a top-level `ON` with its watcher written in place that reads the
  tree, being an unnamed signal with no parameters armed there. One with
  parameters is armed by a step in a stage, and watches that stage's tree.
- **A custom instruction can return one**, which the caller names with `AS`
  (`WINE::BUSY-SIGNAL --idle-after=10s AS installer-busy`), so a module's
  signal can be made as many times as it's needed
  ([instructions.md](instructions.md)).

### Arming a signal

A signal is [armed or unarmed](../glossary.md#armed). Armed, it can be
triggered: its watcher watches, and each trigger reaches every `ON` listening
to it once. Unarmed, it can't, until something arms it.

| Armed by | Given | Armed |
| --- | --- | --- |
| its declaration, for a signal with no `PARAM`s | nothing | until the end of its scope: in a launch, the launch's end; in a build, while anything that can see it is built (for a top-level one, the whole build; for one declared in a stage, while that stage and the stages built `FROM` it are) |
| `RUN --monitor-process=<signal>` | the process the step runs | while the step runs |
| `START --monitor-process=<signal>` | the started process | while it's alive |
| `START --ready-when=<signal>` | the started process | until its first trigger |
| `RUN` or `START` `--fail-when=<signal>`, `RUN --done-when=<signal>` | the process | as `--ready-when` ([processes-and-mounts.md § "Ending a process early"](processes-and-mounts.md#ending-a-process-early)) |
| a code instruction run as a process | the process | while it runs ([extensions/executable-handlers.md § "As a process"](../extensions/executable-handlers.md#as-a-process)) |
| an `ON` with its watcher written in place | nothing | from its line: it's an unnamed signal with no parameters |
| its signals, for one watching `QUIET` | nothing | while any of them is armed, not from its declaration ([`QUIET`](#quiet-nothing-for-a-while)) |
| a code instruction's execute step, for a signal its `describe` declared | nothing | while the step runs ([A code instruction's signals](#a-code-instructions-signals)) |

- **A signal with no parameters is one signal**: every stage that can see it
  hears the same triggers, and isn't given a copy. A stage built `FROM` the
  stage it's declared in carries on with its watcher, in its own tree: a
  `FILE` that has appeared doesn't trigger again, and a `LOG` goes on from
  the line it had reached.
- **A signal with parameters is unarmed until something arms it** with its
  arguments, and disarmed when that thing ends. It may be armed again later,
  with other arguments.
- **Arming a signal while it's armed is an error**, naming both causes. Two
  at once are two signals, each named, each given to its own `RUN` or
  `START`.
- **`--monitor-process` takes only a signal with parameters**, as it gives a
  process to a signal that takes one: one with none is armed already, so
  giving it one is an error `lint` explains. It gives one argument, of kind
  `process`, as its name says: it fits a signal whose first positional
  parameter is of kind `process` and any after it have defaults; a signal
  can leave the process unused. One that asks for more, or another kind,
  fails the plan, naming what it asks for and what the flag gives, and
  `lint` reports it too. A code instruction that runs a process takes the
  same flag
  ([extensions/executable-handlers.md § "As a process"](../extensions/executable-handlers.md#as-a-process)).
- **`--ready-when` given a signal with no parameters waits for its next
  trigger**, as it's armed already; given one with parameters, it arms it
  with the process until its first trigger.
- **An `ON` only listens**: it hears a signal's triggers from its line on,
  whenever the signal is armed, and never arms it
  ([Where `ON` can be written](#where-on-can-be-written)).
- **What a `START` arms with its process is armed while the process is
  alive, at most**: once it ends, however it ends (by itself, at its `STOP`
  or `WAIT`, at its stage's end), its watchers are read a last time and
  disarmed, and its `--fail-when` no longer fails the build. A `LOG` armed
  with a process reads its output from its first line, as it's armed as
  the process starts.
- **What a step arms with its process is armed before the process runs
  anything**: a watcher armed with it misses nothing it does
  (a line it writes to another file at once, a folder it fills), and its
  `--fail-when` or `--done-when` hears each trigger from then on.
- **Parameters are what an arming is given; data is what a trigger finds**
  ([A trigger's data](#a-triggers-data)).

### A trigger's data

Each trigger carries what its watcher found: a `MATCHES`'s named groups, a
`FILE`'s `path`, a `GROWS`'s `size`, a `PROCESS … --end`'s exit `code`, a
`MANUAL TRIGGER`'s fields as its `TRIGGER` gives them, a code instruction's
as its work sends them. A `QUIET` has none. Each is a value
([types.md](types.md)).

- **A watcher's own fields have kinds of their own**: a `FILE`'s `path` is
  text, the path it watches as a plan writes a path (in the app, from its
  `Contents/`, as `Resources/done.flag`; outside it, in full); a `GROWS`'s
  `size` an integer, the folder's size in bytes; a `PROCESS … --end`'s
  `code` an integer, its exit status. A `MATCHES`'s named group is text, or
  its `FIELD`'s kind.
- **A `TRIGGER`'s data holds every field**: one it doesn't give has its
  `FIELD`'s `--default`.

- **Only a named signal's data can be read**, as
  `${signal.<name>.<field>}` (`${wine::signal.<name>.<field>}` for a module's),
  and **only in an `ON` listening to that signal**. Read anywhere else, it
  fails the plan, so a trigger's data is never stale or missing.
- **An inline watcher's data can't be read**: an `ON LOG … MATCHES` with
  named groups is a lint error, suggesting a `SIGNAL`.
- **A field is checked when planning**: a regex is known by then, so
  `${signal.copying.flie}` fails the plan.
- **An `ON`'s `TRIGGER` is checked as the build runs**, as it would be
  when planned: data that doesn't fit the signal's `FIELD`s, or a value
  that can't be worked out, fails the build, naming the line.
- **Data from several signals is brought together in states**, at launch:
  an `ON` for each sets a state, and another reads them.

```dockerfile
ON SIGNAL copying
  TRIGGER progress --done=${signal.copying.done} --total=${signal.copying.total}
END
```

### `QUIET`: nothing for a while

`QUIET <signal>… --for=<duration>` is one of wrappa's own watchables. It
triggers once that long, a [duration](types.md#text-with-a-meaning), passes
with no trigger of any of the signals it names: a step that has stopped
making progress, by whatever its signals say progress is.

```dockerfile
SIGNAL log-line ON LOG "drive_c/setup.log" MATCHES "."
SIGNAL growing ON GROWS "drive_c/Program Files/PuTTY"
SIGNAL stuck ON QUIET log-line growing --for=10m
RUN --fail-when=stuck wine 'D:\putty-installer.exe'
```

- **Each trigger of one of its signals restarts the count.**
- **It triggers once a quiet spell**: once it has triggered, it triggers
  again only after one of its signals has triggered again, and that long
  has passed again.
- **It's armed while any of its signals is**, and counts from when it's
  armed. So a signal watching it isn't armed by its declaration, as other
  signals with no parameters are ([Arming a signal](#arming-a-signal)): it's
  armed when the first of its signals is, and disarmed when the last is.
- **It only listens to its signals**, as an `ON` does, and never arms one.
  Each is a named signal's handle, written by its name (`wine::busy` for a
  module's).
- **It has no data.**
- **It's one watcher that reads several signals**, so a signal still has
  one watcher ([Not decided yet](#not-decided-yet)).
- **`STALLED` stays as it is**, watching one folder's size; `QUIET` is for
  progress that other signals report.

### A code instruction's signals

A [code instruction](../extensions/executable-handlers.md#code-instructions)
can report its own progress while its work runs (a download's bytes, a
file it's unpacking), with signals of its own, which it declares when it's
planned and triggers while its step runs.

```dockerfile
USE ./modules/steam.wap
ON SIGNAL steam::download
  TRIGGER progress --done=${steam::signal.download.received} --total=${steam::signal.download.total}
END
STEAM::INSTALL --app=12345
```

- **Its `describe` answer, when it's planned, lists the signals it may
  trigger**, each with its data's schema, as a `FIELD` gives one
  ([extensions/extension-protocol.md § "The actions"](../extensions/extension-protocol.md#the-actions)).
  So they're in the build's plan, a caller can follow them, and each
  `${signal.<name>.<field>}` read is checked when planning, as any signal's
  is.
- **They're named as a module's own signals are**: a module's handler's
  through its module's namespace (`steam::download`), one the `.wap` file
  registered by its name alone
  ([modules/overview.md § "Its namespace"](../modules/overview.md#its-namespace)).
  One named as a signal or state declared there is an error, and two uses
  that declare one signal must give it the same schema, or the plan fails:
  it's one signal, as a module's is.
- **A name no declaration makes is checked once the uses are planned.**
  An `ON SIGNAL steam::download`, or a read of its data, may come above the
  `STEAM::INSTALL` that declares it, and only `describe` declares it. So a
  signal name nothing in any `.wap` file declares, read through a module
  that registers a code instruction (or, for a name alone, in a file that
  registers one itself), is held until the stage's statements are planned, its
  `LAUNCH` block's included (an `ON SIGNAL` in a `LAUNCH` block may come
  above the use there that declares it, as at the top level): `plan`
  then fails at the read if no use declared it, and `lint`, where it can't
  plan, lists the read as unchecked rather than wrong.
- **Only its handler triggers one**, while one of its execute steps runs,
  at any point, outside its calls' order. A `TRIGGER` naming one is an
  error. Data that doesn't match its schema fails the step.
- **It's armed while the step runs**, and an `ON` reached before the step
  hears it, as for a signal armed by a process
  ([Watching a process](#watching-a-process)).
- **Its triggers are progress, not results**, so they're moments, reported
  as they happen and never replayed from a restored layer
  ([Its signals](#its-signals)). They come as the builder's events, as any
  trigger does, and an `ON` may listen to them.
- **No step reads one**, so the signals a use declares change no cached
  layer.

## Watching a process

An `ON` hears triggers from its line on, so it has to be reached before the
process it watches starts. The signal is declared, then listened to, then
armed with the process by the statement that runs it:

```dockerfile
SIGNAL copying
  PARAM installer --kind=process
  ON LOG "${param.installer.output}" MATCHES "Copying (?<done>\d+) of (?<total>\d+)"
  FIELD done --kind=number
  FIELD total --kind=number
END
ON SIGNAL copying
  TRIGGER progress --done=${signal.copying.done} --total=${signal.copying.total}
END
RUN --monitor-process=copying wine setup.exe
```

- **A process's fields** are read through a parameter of kind `process`
  (`${param.<name>.…}`), or, for one started with `AS`, as
  `${process.<name>.…}`, known once it has started:

  | Field | What it is |
  | --- | --- |
  | `path`, `dir`, `name` | the program's path on this Mac, its folder and its file name |
  | `stdout`, `stderr` | what it writes to each, as a file |
  | `output` | both, merged in the order wrappa reads them, as a file |

  The program writes to pipes, not a terminal, so one that writes
  differently to a terminal (colours, progress bars) writes as it would to
  a file. At launch, the files are in the launch's session folder, removed
  when it ends, and what the process writes goes to the launch's log as
  well ([stores.md § "Where each lives"](stores.md#where-each-lives)).
  A command runner or code instruction that runs the program itself says
  which program it started
  ([extensions/executable-handlers.md § "As a process"](../extensions/executable-handlers.md#as-a-process)).
- **`PROCESS <name> --end`** triggers as it ends.
- **A signal can end a step**: `--fail-when` and `--done-when` end the
  process when the signal triggers, and `STALLED` watches for no progress
  ([processes-and-mounts.md § "Ending a process early"](processes-and-mounts.md#ending-a-process-early)).
- **A step ends only once its signals' `ON`s are done**: after the process
  exits, wrappa reads each watcher a last time, so the output written just
  before it exited isn't missed, and the step waits for every trigger of
  its signals still waiting, and every `ON` body running for one, to
  finish, with what those bodies trigger or `SET` in turn. Only then does
  the next step start. A started process's `STOP` or `WAIT` waits the same
  way. Its signals are those its options name (`--monitor-process` and the
  like) and, for a started process, any whose watcher reads it: its output
  (`ON LOG "${process.writer.output}" …`) or its end
  ([processes-and-mounts.md](processes-and-mounts.md)).
  - **In a launch, that's all it waits for**: another signal's bodies (an
    `ON` of a watcher armed for the whole launch, which may trigger without
    end), and triggers that come once the step has ended, aren't waited
    for.
  - **A step in an `ON`'s body doesn't wait**: bodies run one at a time,
    so those its signals queue run after its own body.
  - **A body that waits for what only a later main step does never ends**
    (a `WAIT` of a process the main steps `STOP` after the step waiting
    for that body), nor does the step waiting for it, until the person
    quits. There's no `lint` check for it.

## Where `ON` can be written

An `ON` takes effect from where it's reached, as every statement does. It
only listens: it hears its signal's triggers from its line on, whenever the
signal is armed, and never arms it. One with its watcher written in place is
an unnamed signal with no parameters, armed from its line
([Arming a signal](#arming-a-signal)).

- **`ON BUILD END` is the exception**: it isn't a trigger, but a fixed
  point at the end of the run order, so its body holds steps, and may
  `SET` ([instructions.md § "`ON BUILD END`"](instructions.md#on-build-end)).
- **In a stage, or at the top level, its body may only
  [`TRIGGER`](instructions.md) signals**, with `IF`s around its `TRIGGER`s,
  and nothing else; `--when=` and `--latest` work as anywhere. It can't
  `SET`, so nothing a step reads depends on when a trigger happens: this is
  how a build reports progress. Ending or failing a step on a signal is a
  `RUN` option instead
  ([processes-and-mounts.md § "Ending a process early"](processes-and-mounts.md#ending-a-process-early)).
  - **It listens from its line to the end of its stage, in the run order**,
    and hears whatever happens in that time, in any stage, as the run order
    fixes what that is ([The run order](#the-run-order)). So no `ON` hears
    the end steps, which come after the target's last step: not a `SET`
    among them, nor what they run.
  - **Its body never holds an `ON`**, here or in a launch.
  - **Its watcher may be written in place**
    (`ON LOG "setup.log" MATCHES "(\d+)%"`, triggering a progress signal).
  - **`ON STATE CHANGE <state>` runs its body at the `SET`**, before the next
    line, so it reads the value that `SET` gave. A `SET` is where the run
    order puts it, so that trigger is the same in every build of the
    target, and is replayed from a restored layer
    ([Its signals](#its-signals)). This is how a `.wap` file publishes a state
    it wants followed:

    ```dockerfile
    ON STATE CHANGE phase
      TRIGGER phase-changed --name=${state.phase}
    END
    ```

  - **`ON CONDITION <expression>` runs its body at the `SET` that makes its
    condition true**, before the next line, in the same way, so that
    trigger too is the same in every build of the target, and is replayed
    from a restored layer. Making it true is a `SET` after which it's true
    when it was false before: one already true at the `ON`'s line doesn't
    trigger there, nor at a `SET` that leaves it true, only once a `SET`
    has made it false and another true again.

  - **At the top level**, an `ON` is allowed and listens, as what doesn't
    need a tree takes effect there; its `TRIGGER`s need none
    ([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).
    With a target given, it listens for the whole build, from its line on,
    though the top level runs before the first stage, until the target's
    last step, as any `ON` stops before the end steps.
- **In a `LAUNCH` block, anything a launch may run but an `ON`**
  ([instructions.md § "The block form"](instructions.md#the-block-form)). It
  listens from its line until the launch ends.
  - **Its bodies run beside the launch's steps**, as triggers come, one
    trigger at a time as the queue says ([Signals](#signals)): a step of
    the launch and a step of a body may run at once.
  - **A `SET` in a body takes effect at once**, for whatever reads the
    state next, a step of the launch or another body.
  - **A step that fails in a body fails the launch**, unless it's in a
    `TRY` in the body, as any step does
    ([app-runtime.md § "Launching"](../app-runtime.md#launching)).
  - **Its `ON`s don't keep a launch running**: when the launch ends by
    itself, a body that's running finishes, and the triggers still waiting
    are dropped. When the person quits, a body's running step is given ten
    seconds to finish, then stopped, and nothing after it in the body runs
    ([app-runtime.md § "Quitting"](../app-runtime.md#quitting)).
  - **A signal declared outside the launch** (at the top level, in a
    stage, or in a module) **is the launch's own when the launch names it**
    (`ON SIGNAL`, `--monitor-process` and the like, `TRIGGER`): the build
    records its declaration with the launch
    ([building/planning.md § "Its schema"](../building/planning.md#its-schema),
    `launch.signals`), one with no parameters is armed afresh as the launch
    starts, and nothing the build triggered reaches it.
  - **`ON STATE CHANGE <state>`'s body** hands it no data: it reads
    `${state.<name>}`, the value where the body is reached, not the previous
    one. A body that sets the state it listens to is allowed, and loops if
    written to: there's no `lint` error, and an `ON` hears its own body's
    changes.

## Not decided yet

> **Not yet supported:** each of these is left out for now, and possible later.

- **Combining watchers**: one `ON` listening to several signals, a `SIGNAL`
  with several `ON`s (`--any`, `--all`), and which fields a combination
  has. A signal has one watcher for now.
  [`QUIET`](#quiet-nothing-for-a-while) is one watcher that reads several
  signals, with no data, so it leaves this open.
- **`WAIT --until=<signal>`**, waiting until a signal triggers rather than
  until a process ends, such as for Steam to be signed in.
- **Following a launch's signals**: in the launch's log, or by the app that built it.
- **A process by pattern** (a glob or regex), as well as `--named`'s exact
  name.
- **A guard that stops a launch when a loop looks endless**: many triggers,
  with nothing else happening, as an `ON STATE CHANGE` that sets its own
  state can make. A build's limits on triggers ([Signals](#signals)) aren't
  a launch's.

A value read from a file is left out for now, while building and at launch.
While building it would be Nix's import from derivation, a build feeding its
own planning; at launch nothing yet needs it. It can come back as a feature
of its own when a `.wap` file needs one.
