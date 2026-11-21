# Long-lived processes and mounts

Status: implemented in the spec, 2026-11-15
([wrappfile/processes-and-mounts.md](../wrappfile/processes-and-mounts.md),
[wrappfile/states-and-signals.md](../wrappfile/states-and-signals.md)). Callum
chose the paired-instruction shape (proposal 1 below) on 2026-11-15. The
To decide items still open went into the spec's "Not decided yet" lists,
the spec using the names and choices proposed here. Frozen as written then. It comes out of the wine module's
plan (`2026-11-15-wine-module.md`, "Steps that
share a session") *[Post-implementation edit, 2026-11-21, Claude for Callum: the link became plain text, as `.local/` stopped being committed and the wine module's plan is local until it's implemented.]*, whose proposals it replaces.

## Why

- **`RUN` was made for a process that lives for its step.** `RUN
  --when-started … AS <name>` and `START <name>` were added so `ON`s could be
  set up to watch a process before it started
  ([states-and-signals.md § "Watching a process"](../wrappfile/states-and-signals.md#watching-a-process)).
  That splits one step over two instructions, defines a process in one place
  and runs it in another, and feels tacked on (Callum, 2026-11-15).
- **A mount belongs to a step** (`RUN --mount=…`), on the promise that only
  that step reaches it. Once processes can outlive a step, or run side by
  side, any of them can reach any mount in the tree, and the promise is
  false.
- **Wine wants a process that outlives steps**: one `wineserver` for many
  short Wine programs, rather than starting and stopping it for each (slow),
  and stopping it gracefully when it's done
  ([implementation-notes.md § "Shutting Wine down"](../implementation-notes.md#shutting-wine-down)).
  So does a launch that runs Steam beside its game, which the spec leaves
  undecided
  ([instructions.md § "The block form"](../wrappfile/instructions.md#the-block-form):
  "whether a launch's steps may run side by side").

So (Callum, 2026-11-15): **a `RUN`'s processes live only for its step**,
`--when-started` and the current `START` go, and new instructions start and
manage processes that outlive a step. Mounts become things with a lifetime
of their own, reachable by every process alive during it.

**Why paired instructions, not blocks** (Callum, 2026-11-15): this is an
escape hatch for what a linear `RUN` can't do, so it should be the most
flexible shape. A block fixes a lifetime to its lexical extent, so:

- a process can't be ended in one branch of an `IF` and later in another;
- two lifetimes can't overlap without one being inside the other (a disc
  image attached before Wine's server starts and detached while it's still
  running).

Paired instructions allow both.

## The instructions

Names here follow Docker's container commands (`docker start`, `stop`,
`wait`), which the current `START` would free up. Other names are in
[To decide](#to-decide).

```dockerfile
START [--ready-when=<signal>] [--monitor-process=<signal>]… [--network=none|default] [--uses=<program>]… <command> AS <name>
STOP <name>
WAIT <name>

MOUNT <type>,<settings> AS <name>
UNMOUNT <name>
```

### `START`: a process that outlives its line

```dockerfile
START wineserver --foreground --persistent AS wineserver
RUN wine C:\setup\setup.exe /s
RUN wine C:\setup\patch.exe /s
STOP wineserver
```

- **It starts the process and moves on** once it's ready, so the next line
  runs beside it. The process runs with a `RUN`'s environment and sandbox
  ([RUN](../wrappfile/instructions.md#run)), built from its own
  options and the mounts in place as it starts.
- **`--ready-when=<signal>`** waits until the signal fires before moving
  on, the signal activated with the started process as `--monitor-process` does
  ([Signals with parameters](#signals-with-parameters)). Without it, ready
  is started. A command runner can say how to tell its own processes are
  ready (below), which is used when `--ready-when` isn't given.
- **`--monitor-process=<signal>`**, as many as needed, activates the signal with
  the process, for as long as it runs, as a `RUN`'s does.
- **A command runner can take its command**, as it takes a `RUN`'s, and say
  how the process starts, is ready and stops
  ([The runner's part](#the-runners-part)).
- **`AS <name>` is required**, a declaration with inherited scope, as now:
  `${process.<name>.path}`, `.output` and the rest.
- **It isn't a step**: it changes nothing in the tree itself, and keeps no
  layer. What the process writes lands in the tree as it runs, and is in the
  next layer kept.

### `STOP`: ending one

- **It stops the process**, as its runner says how, or with SIGTERM, a wait
  (10 s), then SIGKILL of its process group. It waits until it has ended,
  and its `ON`s are done.
- **One that has already ended is fine**: `STOP` then only reports how it
  ended. A non-zero exit before the `STOP` isn't a failure here (a process
  being stopped often exits non-zero). Nor is the exit `STOP` causes.
- **It can be in an `IF`**, so a process can end at different places in
  different builds.

### `WAIT`: until it ends by itself

- **It waits for the process to end** by itself, and fails as the process
  does: a non-zero exit fails the build here. It's the way to treat a
  process's own end as part of the build.
- **`WAIT` and `STOP` both end its life**: after either, it's ended, and a
  second `STOP` or `WAIT` of it fails the plan.

### `MOUNT` and `UNMOUNT`

```dockerfile
MOUNT type=bind,source=assets/setup.iss,target=setup.iss AS answers
START wineserver --foreground --persistent AS wineserver
UNMOUNT answers              # the server's life overlaps the mount's, not inside it
RUN wine C:\game\config.exe
STOP wineserver
```

- **`MOUNT` places a mount in the tree until its `UNMOUNT`**: the same types
  and settings as a `RUN`'s `--mount` (`store`, `bind`, `fetch`).
- **What's alive while it's in place can reach it**, with one limit that is
  worth keeping: a store mount is a link to a folder outside the tree, and a
  sandbox is fixed as its process starts, so only processes started after
  the `MOUNT` (steps, and `START`s) can reach a store. A `bind` or `fetch`
  mount is a clone in the tree, reachable by any.
- **`RUN --mount=…` stays, as shorthand** for a `MOUNT` before the `RUN` and
  an `UNMOUNT` after it. The rule is then the same for both: a mount is
  reachable by what runs while it's in place. A `START` running beside such
  a `RUN` can reach a `bind` mount the `RUN` has. That's the cost of side
  by side, and lint warns when a `RUN --mount` runs beside a started process.

### Signals with parameters

Proposed by Callum, 2026-11-15. It replaces `--when-started`, the current
`START` and `${process.<name>}` in a source, and gives `--ready-when` its
shape.

Today a signal's source names the process it watches
(`SIGNAL copying ON LOG "${process.installer.output}" …`), so the process
has to be defined, with `AS`, before the signal and its `ON`s, and run after
them. Instead, **a signal declares parameters, as a function does, and the
instruction that runs the process gives them**:

```dockerfile
SIGNAL installed
  PARAM installer --kind=process
  ON LOG "${param.installer.output}" CONTAINS "Installation complete"
END

ON installed WHEN ACTIVE
  SET phase = "installed"
END

RUN --monitor-process=installed wine setup.exe
```

#### Declaring one: `SIGNAL … END`

```dockerfile
SIGNAL <name>
  [PARAM <name> [--kind=<kind>] [--option] [--default=<value>]]…
  ON <source>
END

SIGNAL <name> ON <source>
```

- **A block, as `REGISTER INSTRUCTION` is**: its `PARAM`s first, in the
  order an instruction gives them, then one `ON`. Nothing else can be
  written in it.
- **`PARAM` works as it does in a `REGISTER INSTRUCTION` block**, with
  `--kind` added to both ([Kinds](#kinds)), `text` if not given. Its source
  reads each as `${param.<name>}`, with lexical scope ending at the block's
  `END`. A `PARAM` with `--default` can be left out by the instruction that
  activates the signal, and takes its default, which must be of its kind (so a
  `process` has none). One with `--option` isn't given by position; how an
  instruction gives a signal an option is undecided, so for now it always
  takes its default.
- **Exactly one `ON`**, for now. Several, firing when any does, is the
  spec's undecided `SIGNAL x ON a OR b`, and can be allowed later without
  changing what's written today.
- **In a `SIGNAL` block, `ON <source>` is one line**, with no body and no
  `END`: it names the signal's source rather than doing something when one
  fires. It takes what an `ON` block's opening line takes: `LOG`, `FILE`,
  `GROWS`, `PROCESS`, a condition, `${state.<name>} CHANGED`, or another
  signal's name. A `SIGNAL` block can hold only one-line instructions, so a
  reader never wonders whether an `ON` in it has a body; outside one, an
  `ON` always has one.
- **One line, `SIGNAL <name> ON <source>`**, as today, for a signal with no
  parameters. A `SIGNAL` with nothing after its name starts a block, so the
  two never look alike, and the source follows `ON` in both.
- **What's known when planning is substituted where it's declared**
  (`${const.…}`, `${input.…}`), **`${param.…}` where it's activated, and
  `${state.…}` as it's watched**.

#### Activating one

A signal watches nothing until it's **activated**: given its arguments,
if it has any. **Each activation behaves as a copy of its own**, with
its own arguments, live for as long as what activated it: it fires for
what its source finds while it's live, and its firings go to the `ON`s
listening to it, each once.

That's what a Wrappfile sees, not how it's done. The spec says nothing
about how many watchers there are, so wrappa is free to share one where
copies watch the same thing: two with no parameters, or with the same
arguments, reading the same log once. For the spec, when written, and an
idea for `docs/implementation-notes.md` (Callum, 2026-11-15): copies with
the same source after substitution share one watcher, live while any of
them is, each copy's `ON`s getting the firings from while that copy was
live. Nothing a Wrappfile can see may depend on whether they share: not
the order of firings, not a firing counted twice or missed.

- **An instruction activates one with `--monitor-process=<signal>`**, as
  many as needed. The flag's name says what it passes: one positional
  argument, of kind `process`, the process the instruction runs. The copy is
  live while a `RUN` runs, or while a `START`ed process is alive. A code
  instruction that runs a process takes the same flag, passing the same
  one argument, the process its handler says it started
  ([extensions/executable-handlers.md § "As a process"](../extensions/executable-handlers.md#as-a-process)).
  Should another kind of argument ever be passed, it gets a flag named for
  it, so what a signal is given is always in the flag's name.
- **`ON <signal> WHEN ACTIVE`** listens, passively, to every copy the
  instructions below it activate, until the end of its scope. It activates
  nothing itself, which the words make plain: every other use of a signal
  activates it. It must be reached before the
  instruction that activates the signal, as an instruction never affects
  one above it.
- **`ON <signal>`, without `WHEN ACTIVE`, activates the signal itself**, a copy
  live from its line, as an inline source is today. Only a signal with no
  parameters can: one with parameters fails the plan, suggesting
  `WHEN ACTIVE`. Where it can be written is where an inline source
  can: in a `LAUNCH` block, not in a stage, where an `ON` watches only what
  runs while a step runs. So in a stage, every `ON` for a named signal is
  `WHEN ACTIVE`.
- **A signal with no parameters can be activated by an instruction too**:
  `ON wine-busy WHEN ACTIVE` with `RUN --monitor-process=wine-busy …` watches
  only while that `RUN` runs.
- **Checked when planning, and by `lint`**: `--monitor-process` fits a
  signal whose positional `PARAM`s are none, or a first one of kind
  `process`, each after it having a default. A signal can leave the process
  unused. One that asks for more, or for another kind first, fails the
  plan, naming what it asks for and what the flag passes. A signal and its
  `PARAM`s are known without building, so `lint` reports it too, as an
  error.
- **Several instructions can activate the same signal**, each copy firing
  the same `ON`s. So a module can export one (`wine::busy`, taking a process)
  and a Wrappfile give it its own steps, which the spec leaves undecided
  today
  ([states-and-signals.md § "Not decided yet"](../wrappfile/states-and-signals.md#not-decided-yet):
  "a module's signal watching an importer's process").
- **A firing's data is unchanged**: named groups and the rest, read as
  `${signal.<name>.<field>}` in an `ON` for it. Parameters are what a copy
  is given, data what a firing finds.
- **An inline source (`ON LOG "…" CONTAINS …`) is a signal with no
  parameters and no name**, activated by its `ON`, so it follows the same
  rule: in a `LAUNCH` block only.

#### `--ready-when`, and other waits

`START --ready-when=<signal>` activates the signal with the started
process, as `--monitor-process` does, and moves on when it first fires:

```dockerfile
SIGNAL wine-ready
  PARAM server --kind=process
  ON FILE "${param.server.dir}/…/socket"
END
START --ready-when=wine-ready wineserver --foreground --persistent AS wineserver
```

So could other waits: `WAIT --until=<signal>` (until a copy fires, not until
a process ends), for Steam to be signed in. **`AS <name>` stays only on
`START`**, for `STOP` and `WAIT` to name the process. A `RUN` takes none.

#### Kinds

The kinds are `INPUT`'s (`text`, `json`, `path`, `url`)
([input.md](../wrappfile/input.md)), and `process`, with the fields
`${process.<name>.…}` has today: `path`, `dir`, `name`, `stdout`, `stderr`,
`output`. They're wrappa's, and the only ones for now.

- **`PARAM --kind` is the same in a custom instruction**, checked when
  planning: an argument that isn't of its kind fails the plan, rather than
  the step. A custom instruction's `process` argument is written as
  `${process.<name>}`, a process `START`ed with `AS`.
- **Later, a module's own kinds**: a named shape, its fields and their kinds
  (`wine::session`: `prefix` a path, `server` a process), declared rather
  than handled, so outside `REGISTER`, and matched by name, not shape. Left
  out until something needs one; Wine doesn't, as `(process)` covers
  watching a Wine program.

## The rules around them

- **What's alive at a line is known when planning, in a build**, as every
  `IF` in a build is decided when planning. So the plan shows, for every
  step, the processes and mounts alive beside it, and a `STOP` of one not
  alive there (never started, already stopped) fails the plan.
- **No layer is kept while a process is alive or a mount is in place.** A
  running server may hold changes it hasn't written (Wine's registry), and a
  mount's target isn't part of the tree. So everything between a `START` and
  its `STOP`, or a `MOUNT` and its `UNMOUNT`, is in one layer, kept at the
  first point after where nothing is alive. Splitting it is done by stopping
  and starting again, which says plainly what it costs.
- **A step's key includes what's alive beside it**, as planned: the `START`'s
  command and options, the mount. `RUN wine a.exe` with a server started and
  without one are different steps.
- **What's still alive at the end of a stage is stopped or unmounted** by
  wrappa, newest first, and lint warns: each should be stopped where its
  author means. A process can't outlive its stage, as a stage built `FROM`
  this one is restored from layers, and a layer never has one alive.
- **A failed step, or a cancelled build**, stops everything alive, newest
  first, with each one's runner, so nothing is left running.
- **A process that ends non-zero before anyone `WAIT`s or `STOP`s it** isn't
  an error when it happens. It's reported at its `WAIT` (which fails) or its
  `STOP` (which doesn't). One that's never waited for or stopped is stopped
  at the stage's end. Open: whether an unexpected end should fail the build
  as soon as wrappa notices.
- **Processes started by a `RUN` are the `RUN`'s**: when its command exits,
  wrappa waits for the rest of its process group to end, then stops what's
  left, so a `RUN` is contained. (Second Chance waits up to 5 minutes for
  Wine's leftover programs.) A program a `RUN` starts that belongs to a
  started process, such as Wine's own services, started by a Wine program
  but serving the server, is the runner's to say.

### In a `LAUNCH` block

- The same instructions, decided as the launch runs, so what's alive at a
  line is only known then. A `STOP` of one that isn't alive does nothing.
- **What's alive when the launch ends is stopped**, newest first, also when
  a step fails and when the person quits.
- Steam beside the game:

  ```dockerfile
  LAUNCH
    START --ready-when=… 'C:\Program Files (x86)\Steam\steam.exe' -silent AS steam
    WINE::RUN --graphics=direct-draw 'C:\Program Files (x86)\Nancy Drew\Game.exe'
    STOP steam
  END
  ```

## The runner's part

The command runner protocol gains, for a command it takes in a `START`:

- **`start`**: its steps, as for a `RUN` it runs itself, one marked as the
  process (as `As a process` already says).
- **`ready`**: how to tell it's ready, when `--ready-when` isn't given (Wine:
  the server's socket answers; Steam: signed in).
- **`stop`**: how to stop it gracefully, which `STOP` and every automatic
  stop call. wrappa kills what's left only if it fails.
- **What a step beside it needs to reach it**: Wine's server socket, which
  each Wine step's sandbox must be allowed. The runner says so for the
  commands it takes while its process is alive.

## Wine

- **A Wine step with no server started** starts its own and stops it
  gracefully when it ends, as Second Chance's steps do. Correct, and slow
  only when there are many.
- **To share one**, a Wrappfile (or a module's instruction) starts it:
  `START wineserver --foreground --persistent AS wineserver` … `STOP wineserver`. The
  wine module's runner takes `wineserver`, so it knows which prefix, how to
  tell it's ready, and how to stop it gracefully. Wine steps between see the
  server alive and use it.
- **At launch**, the first Wine step that finds no server starts one, with
  the session's set-up first (Rosetta, attaching the image, composing the
  registry), and it's stopped when the launch ends, with the session's
  clean-up (splitting the registry, detaching). A launch that never runs
  Wine never starts it.
- **Not decided**: whether the wine module should still group neighbouring
  Wine steps on its own, with no `START` written, as Second Chance's planner
  does. In this shape it would be the planner placing a `START` and `STOP`
  of the module's server around them, shown in the plan, a hand-written
  `START` winning. That's proposal 3's services, kept as a convenience on
  top. Or Wrappfiles write the `START` when they care.

## Considered and not taken

- **Blocks with a lifetime** (`WITH MOUNT … END`, `WITH PROCESS … END`, like
  Python's `with`). Lifetimes can't leak or cross, and a block is one layer.
  Not taken: an `IF` can't end a process, and lifetimes can't overlap without
  nesting.
- **Services** (`SERVICE <name> <command>`, steps that need one with
  `--with`), started and stopped by wrappa around the steps that need them,
  like Docker Compose's. Wrappfiles stay simple, but where a service runs is
  wrappa's choice, not written. It may come back as the Wine convenience
  above.
- **Blocks as the core, services on top.** Explicit and automatic both, but
  with the blocks' limits.

## To decide

1. **Names**: `START`/`STOP`/`WAIT` (Docker's container commands, and the
   shell's `wait`), reusing `START`. Or `SPAWN`/`STOP`/`WAIT`, leaving
   `START` unused so old meanings don't linger. And `MOUNT`/`UNMOUNT`.
2. **Signals with parameters**:
   - how an instruction gives a signal's `--option` `PARAM`.

   Decided (Callum, 2026-11-15): `--monitor-process` activates a signal,
   passing one argument, the process, checked when planning and by `lint`;
   `ON <signal> WHEN ACTIVE` listens without activating; a block with `PARAM`s and one one-line `ON` naming its source, the
   one-line `SIGNAL <name> ON <source>` kept as today;
   `PARAM` the same in a signal as in a custom instruction, `--default`
   included; `--kind` on both, with wrappa's kinds only, `process` among
   them; a module's own kinds later; one source per signal for now.
3. **`RUN --mount` stays as shorthand**, as proposed, or goes?
4. **A process that ends unexpectedly**: reported at its `WAIT` or `STOP`,
   as proposed, or the build fails as soon as wrappa notices?
5. **Wine's convenience**: does the wine module group neighbouring Wine steps
   under one server with nothing written, or only when a Wrappfile writes
   `START`?
