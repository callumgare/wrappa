# Plan: states and signals

Date: 2026-11-14. Status: implemented in the spec; moved here 2026-11-21. The spec now holds everything here; deferred
ideas are in docs/wrappfile/states-and-signals.md § "Not decided yet".

## Goal

Make signals general enough to drive steps when an app is running, the
groundwork for runtime UI (a dialog's button running steps, a progress window
following a value), without making the build any less plannable.

The design separates two kinds of thing:

- **States** are *levels*: a value that is always there and can change. A
  step reads a state when it's reached; a binding (future UI) follows it.
- **Signals** are *edges*: something happened. Each firing can be reacted to
  with `ON`.

Everything else follows from keeping those apart: the Wrappfile reports to
whoever runs the build through states, not events; watching is done by `ON`
and named with `SIGNAL`; and only what can't change the plan may happen
during a build in response to a signal.

There's no build-time UI and the build is entirely non-interactive: every
input is given up front (a multi-disc game is given one `--input` per disc,
copied off by the caller first).

## Decisions

### States

- **`STATE` replaces `VAR`.** `STATE <name> = <value>` declares one, read as
  `${state.<name>}`, changed by `SET`. The `var` namespace goes.
- **Inherited scope, no redeclaring**, as `CONST`: a stage that already has a
  state of that name can't declare it again, so there's no shadowing (a
  change from `VAR`, which a stage or `INSTRUCTION` can shadow). Using an
  `INSTRUCTION` that declares a state twice in one stage is an error, as for
  a `CONST`. Sibling stages may each declare a state of the same name, as no
  stage ever has both.
- **A step reads a state's value at the moment it's reached; a binding stays
  live.** In a build, "reached" is planning, so a build-time state behaves as
  `VAR` does now. Inside a `LAUNCH` block it's when the app gets there.
- **A step may only read a state whose value is known at plan time at that
  point in the text.** A write is knowable when its value is built only from
  plan-time things (inputs, `CONST`s, `PARAM`s, states known at that point,
  literals) and it's a line in the build's sequence, not in an `ON` body.
  Unknown spreads through `SET`s in text order and a later knowable `SET`
  makes the state known again. A step reading an unknown state fails the
  plan, naming the write that made it unknown. Anything the build records
  into the app (`LAUNCH`'s program, `--env`, `--mount`s) needs known values
  too. Steps in a `LAUNCH` block have no layer key, so they may read any
  state.
- **Module states**: an importer reads `${wine::state.<name>}`; as with a
  module's `VAR` now, it can't `SET` one.
- **A value can be an object, written as unquoted JSON**, as an input's
  `--default=[]` is a list: `SET progress = {"done": "${signal.copying.done}", "total": "${signal.copying.total}"}`.
  `STATE`'s initial value and `CONST` take one too.
- **value-expressions.md's "Every value is known when planning. An app never
  works one out." is reworded**: every value is known when planning except a
  state read in a `LAUNCH` block, which the app works out as it runs.

### In a `LAUNCH` block

- **`CONST`, `STATE` and `SIGNAL` can be declared in a `LAUNCH` block**, an
  exception to the block form's "every declaration is build-only". The other
  declarations (`STORE`, `LOCK`, `INPUT`, …) stay build-only, as they decide
  what a launch may reach.
- **A launch runs after the whole build, so it's scoped as if it came at the
  end of it.** Inherited scope means a line reads what was declared and set
  before it *ran*, and what it declares is readable only after it. A `LAUNCH`
  block written in a stage runs after the target's build is done, so it
  starts with everything the target has at its end: every declaration, and
  each state's value there, not at the `LAUNCH` line. What it declares is the
  launch's own, readable below it in the launch; the build never sees it.

  ```dockerfile
  STATE mode = "a"
  STAGE base
    LAUNCH
      RUN echo ${state.mode}   # "b" when the target is game: its end is the launch's start
    END
  END
  STAGE game FROM base
    SET mode = "b"
  END
  ```

- **A process defined in the build can't be watched or started in a launch**:
  it has run, or never will. Naming one there fails the plan.
- **An `IF` in a `LAUNCH` block is decided when it's reached, at runtime**,
  not when the app is built (replacing the block form's "An `IF` is decided
  for the Mac that builds").
- **When a launch ends is unchanged**: when its last step does. `ON`s don't
  keep it alive. When it ends, an `ON` body that's running finishes and the
  firings still queued are dropped.

### Who observes states

- **Whoever runs a build can observe any state in its plan**, by name, through
  the Swift API, in place of `EMIT`'s events. A state in an `IF` branch not
  taken, or a stage the target doesn't need, isn't in the plan, so a caller
  can check up front for the states it needs and fail before building.
- **Changes are reported, not writes**: a `SET` to the value a state already
  has isn't reported.
- **A `SET` in the build's sequence is reported when the build reaches it**,
  before the step after it, as `EMIT` is now. It's *lasting*: replayed when a
  layer after it is restored, so a caller hears the same whether the build
  ran or was restored. A `SET` in an `ON` is a *moment*, never
  replayed.
- **A state no step reads is in no layer key**, so adding a `SET` only for
  reporting changes no cached layer, as `EMIT` doesn't now.
- **A caller can hold a state to a vocabulary**: which values it may take,
  and an order it never goes back on (Second Chance's phases). Since the
  sequence of lasting writes is known at plan time (next section), this is
  checked when planning. Replaces the prefix-based vocabulary of the
  former `events-and-signals.md`.
- **The builder's own events stay** (a step starting and ending, a layer
  restored, a wait for a lock): they come from wrappa, not the Wrappfile.
- **Nobody observes states at runtime**, not even the launch's log, for now.

### Deterministic order for stages that write the same state

Each stage has its own copy of a state (inherited scope copies, as Docker's
`ENV` does), so stages built side by side could report one name's values
interleaved.

- **Stages that write a state of the same name never run at the same time**
  (by name, so sibling stages' separate declarations count). So a caller
  identifies a state by name alone.
- **They run where a single-threaded build of the target would reach them:
  right before they're needed, not after, and not before.** A stage's `FROM`
  stage before its body; a stage it adds from at the step that adds from it,
  the stage needing it waiting there. A stage needed in two places runs at
  the first. This depends only on the target and the steps, never on the
  order stages are written in, so `wrappa fmt` can still move stages.

  ```dockerfile
  STATE foo = "top level"
  STAGE base
    SET foo = "base"
  END
  STAGE builder
    SET foo = "builder"
  END
  STAGE main FROM base
    SET foo = "main body"
    ADD stage://builder/some/file
    SET foo = "main body end"
  END
  # reported: top level → base → main body → builder → main body end
  ```

- **Stages that don't conflict still run in parallel.** When parallelism is
  lost, the build warns, naming the state and the stages.
- **What's reported is each `SET`**, not each stage's starting copy.

### Signals and `ON`

- **`ON … END` runs its body each time what it names fires.** Its forms:
  - `ON <signal>`: a named signal, by bare name (`ON busy`, `ON wine::busy`), as
    stores, locks and stages are named.
  - `ON ${state.<name>} CHANGED`: the state's value differs from before.
  - `ON <condition>` (`ON ${state.copied} == ${state.total}`): the condition
    becomes true.
  - `ON <SOURCE> …`: a source directly, by keyword, with what the old `WATCH`
    kinds observed: `LOG <path> MATCHES|CONTAINS "…"`, `FILE <path>`,
    `GROWS <path>`, `PROCESS <filter> START`, `PROCESS <filter> END` (giving
    `code`) and `PROCESS <filter> WINDOW` (it puts a window on screen); later,
    UI controls (`CLICK`, `SELECT`). A process filter is a string, any process
    on the Mac with exactly that name (`ON PROCESS "Steam" START`), or
    `${process.<name>}`, one defined with `AS` (`ON PROCESS ${process.game}
    END`). `${process.<name>}` with no field is only valid as a filter. The
    keyword's uppercase sets the source apart from the namespace. There's no
    `OUTPUT` source: a process's output is a file, watched with
    `LOG "${process.<name>.output}"`.

  A bare word is a signal, `${…}` a value or condition, a keyword a source,
  so the forms never overlap.
- **Options on any `ON`**: `--when=<condition>` filters firings; `--latest`
  coalesces (below).
- **`SIGNAL <name> ON <what ON takes>`** names a source so it can be used by
  several `ON`s, or exported by a module (`ON wine::busy`). It follows the
  scoping rules of any inherited declaration.
  - **Plan-time values are substituted where it's declared, runtime ones where
    it's used**: `${const.…}` at the `SIGNAL` line; `${process.…}` and
    `${state.…}` where an `ON` uses it.
  - **A `${process.<name>}` in a `SIGNAL` names a process in scope where the
    signal is declared**, so a module's signal can't watch an importer's
    process.
  - **Declaring one watches nothing**: a watcher runs only while an `ON` is
    listening to it.
  - **One whose source can't exist where it's used fails the plan.**
- **Firings queue**: each firing is handled, by every `ON` listening to it,
  before the next. `--latest` on an `ON` keeps at most one pending firing for
  it, the newest, for noisy sources.
- **For one firing, the `ON`s listening to it run in the order they're
  written**, each finishing before the next starts (Qt's and the DOM's rule).
  So an `ON` that sets states for another to read is written above it; lint
  warns when a reader comes before its setter for the same signal.
- **Signals and states share one namespace**, so a name means one thing.

### A firing's data

- **Only a named signal's data can be read**, as
  `${<module>:signal.<name>.<field>}` (`${signal.copying.done}`): a match's
  named groups, a file's `path`, a folder's `size`, an exit's `code`.
- **Only inside an `ON` listening to that signal alone.** Anywhere else is a
  plan-time error, so a firing's data is never stale or empty. A `${signal.…}`
  is data, never a reference to a signal (that's the bare name).
- **An inline source's data can't be read.** An `ON LOG … MATCHES` with named
  groups nothing can read is a lint error suggesting a `SIGNAL`.
- **Lint checks fields**: patterns are known at plan time, so
  `${signal.copying.flie}` is caught.
- **Combining data from several signals goes through states**: an `ON` for
  each sets states, and another reads them.

### Watching a process: `RUN --when-started`, `AS` and `START`

An instruction never affects a step written above it, so an `ON` has to be
reached before the process it watches runs. A process is defined, then
watched, then started, as Foundation's `Process` is configured, given its
handlers and then `run()`:

```dockerfile
STATE second-chance-progress = {"done": "0", "total": "1"}

RUN --when-started wine setup.exe AS installer
ON LOG "${process.installer.output}" MATCHES "Copying (?<done>\d+) of (?<total>\d+)"
  SET second-chance-progress = …
END
START installer
```

- **`RUN --when-started … AS <name>` defines a process without running it.**
  It isn't a step: it keeps no layer and is in no key by itself. Its `${…}`
  is substituted at its line, as any line's is. Code instructions take
  `--when-started` too, being steps that run a program.
- **`START <name>` is the step**: it runs the process on the tree as it is
  there, waits for it to end, and keeps its layer. Its key is the `RUN`'s
  planned command and options and everything before the `START`. A failure
  fails it as any step's does.
- **`AS <name>` is a declaration with inherited scope**, as a `CONST`: unique
  in its stage (a `LAUNCH` block's are the launch's), and an `INSTRUCTION`
  that names its process can't be used twice in a stage unless the name comes
  from a parameter (`AS ${param.as}`). `AS` is only taken with
  `--when-started`: after a plain `RUN`, nothing could watch its process.
- **`START` for a name with no `--when-started` `RUN` fails the plan**, as does
  starting one twice. One defined and never started is a lint warning.
- **`${process.<name>.…}`** replaces `${program.…}`: `path`, `dir`, `name`,
  and its output as files: `stdout`, `stderr`, and `output` (both, as a
  terminal shows them). It's known once the process starts.
- **A process's `ON`s listen from its `START` until it ends**, with
  `PROCESS ${process.<name>} END` firing as it ends. A `RUN` whose `START`
  is restored from a layer doesn't run, so nothing fires.
- **Running processes side by side at launch** stays open, as the block form
  has it; `START --background` is the natural addition if it's wanted.

### Where `ON` can be written

- **An `ON` takes effect from where it's reached**, as everything does.
- **In a `LAUNCH` block: runtime, anything allowed** that a `LAUNCH` block
  allows. It listens from its line until the launch ends; a source naming a
  process, only while that process runs.
- **In a stage (or the top level): it must name a process, and its body may
  only `SET` states.** It listens while that process runs. Those states are
  unknown at plan time from its line on, so no later step can read them;
  they're how build progress reaches a caller.
- **Only what can't change the plan happens in response to a signal during a
  build.**

### Code instructions

- **The protocol's `signal` message goes**, with `--alive`/`--done`/`--asks`,
  and nothing replaces it for now: a code instruction can't set states
  ([docs/extensions/extension-protocol.md](../extensions/extension-protocol.md)).
- **It can be watched from outside** like a `RUN`: `--when-started` and `AS`
  work on a code instruction that has work of its own.

### UI controls (the interface only; UI itself is later)

- **A control is a source**, watched by `ON` like any other (`ON CLICK
  disc.continue`); a control fires nothing itself, so there's no `--fires`.
- **A control's value is a state**, connected with `--bind=<state>`.
- **Choosing a value and the value changing are different**: `ON SELECT …`
  fires on every pick, even the same item again (AppKit's `NSPopUpButton`);
  `ON ${state.x} CHANGED` only when it differs.

### Removed

| Removed | Replaced by |
| --- | --- |
| `VAR` (and `${var.…}`) | `STATE` (`${state.…}`), with `SET` |
| `WATCH`, the `SIGNAL … END` block, `--any`/`--all` | `ON <SOURCE> …`, `SIGNAL <name> ON …` |
| `EMIT` (both forms, and `--on`/`--off`/`--name`) | callers observing states |
| `${signal.<field>}` filled in by any firing | a named signal's data, in an `ON` for it alone |
| `${program.…}`, the step's own program | `${process.<name>.…}`, a process named with `AS` |
| Every step's `--name` | reports name a step by stage, position, file and line, as Docker does |
| Every step's `--on-failure=ask` | nothing: a failed step fails the build (`RUN cmd \|\| true` for one that may fail) |
| Every step's `--alive`, `--done`, `--asks` | nothing for now |
| Build-time asking (`--asks`, the terminal prompt) | nothing: builds are non-interactive |

### Not now (possible later additions)

- **`FIRE`**: a signal with no source (`SIGNAL disc-needed (number)`) fired by
  the Wrappfile, for a module that reports the same thing twice (a state
  doesn't change), or normalises several sources into one shape.
- **Reporting every write**, not only changes, to callers and as
  `ON ${state.x} SET`.
- **Combining sources**: `ON a OR b`, `SIGNAL x ON a OR b`, and what fields a
  combination has.
- **Observing states at runtime**: the launch's log, or a host app.
- **Process filters by pattern** (a glob or regex), as well as an exact name.
- **A module's signal watching an importer's process** (`ON wine::busy
  installer`, the process named where it's used): dropped for now.
- **A code instruction calling `SET`**, to report its own progress. Calls are
  declared at plan time and held to their planned form, which a progress
  value can't be, so it would need to declare the states it sets
  (`"sets": [...]` in `planned`) and set them outside its calls' order.
- **Values read from a file at build time** (Nix's import-from-derivation):
  known once an earlier step's layer exists.
- **An `ON` that changes how a step runs**, e.g. ends an installer that has
  finished but never exits. Knowing a step was stuck or finished was what
  `--alive`/`--done` were for.

## Open questions

None: every question raised while planning has been answered.

## Doc changes

| Doc | Change |
| --- | --- |
| `docs/wrappfile/events-and-signals.md` → [docs/wrappfile/states-and-signals.md](../wrappfile/states-and-signals.md) | Rewritten and renamed: states and the knowability rule, callers observing states, the stage order rule, signals, `ON`, a firing's data, watching a process. The builder's own events stay here. |
| [docs/wrappfile/instructions.md](../wrappfile/instructions.md) | Remove `VAR`, `EMIT`, `WATCH`, the old `SIGNAL`, and the every-step options paragraph; add `STATE`, `ON`, the new `SIGNAL`; `SET` changes a state; `RUN --when-started`, `AS` and `START`; `${program.…}` → `${process.<name>.…}`; `LAUNCH`'s block form allows `ON`, `CONST`, `STATE` and `SIGNAL`, starts from the target's end, decides its `IF`s at runtime, and drops queued firings when it ends. |
| [docs/wrappfile/blocks-and-scope.md](../wrappfile/blocks-and-scope.md) | `VAR` → `STATE` throughout, no shadowing; `ON` as a block, and what may be written in one where; the order rule's effect on "the order stages are written in never matters" (still true). |
| [docs/wrappfile/value-expressions.md](../wrappfile/value-expressions.md) | `state` and `signal` namespaces replace `var`; when each is read; object values written as JSON; the "every value is known when planning" rewording. |
| [docs/wrappfile/overview.md](../wrappfile/overview.md) | Terms and map of pages; "Every step can be named (`--name`)". |
| [docs/extensions/executable-handlers.md](../extensions/executable-handlers.md), [docs/extensions/extension-protocol.md](../extensions/extension-protocol.md) | Step options wrappa strips; the `signal` message goes; `--when-started` and `AS` on a code instruction. |
| [docs/wrappfile/input.md](../wrappfile/input.md), [docs/wrappfile/stores.md](../wrappfile/stores.md) | Mentions of `VAR`/events. |
| [docs/building/layers.md](../building/layers.md) | Lasting writes replayed in place of lasting events; the `--on-failure=ask` skip rule goes. |
| [docs/building/planning.md](../building/planning.md) | The plan lists its states, the reported sequence of lasting writes, and the stage order. |
| [docs/cli.md](../cli.md) | `EMIT` and the terminal prompt go from `wrappa build`. What `--events` prints for state changes is left unspecified. |
| `docs/modules.md` (now [docs/modules/overview.md](../modules/overview.md)) | A module's signal (`ON wine::busy`, for what isn't an importer's process) and state (`${wine::state.…}`) replace `--alive=wine::busy` and `${wine::var.…}`. |
| [docs/app-runtime.md](../app-runtime.md) | A launch with `ON`s; states at runtime are internal. |
| [docs/second-chance.md](../second-chance.md) | Deviation rows, below. |
| [AGENTS.md](../../AGENTS.md) | The events-and-signals row (name and summary). |

### Deviations from Second Chance to record

Second Chance has `VAR`/`SET`, `EMIT`, `SIGNAL`/`WATCH`, the step options
`--alive`/`--done`/`--asks` and `--on-failure=ask`, and asking on the
terminal. Rows for [docs/second-chance.md § "Wrappfile deviations"](../second-chance.md#wrappfile-deviations),
each "Callum, 2026-11-14":

- `STATE` replaces `VAR`: reactive inside a `LAUNCH` block, no shadowing, and a
  step may only read one known at plan time.
- `EMIT` is gone: whoever runs a build observes states, changes reported as
  the build reaches them; stages writing the same state run in a
  deterministic order.
- `WATCH` and the `SIGNAL` block are gone: `ON <source>` reacts to one, and
  `SIGNAL <name> ON …` names it; only a named signal's data can be read, in
  an `ON` for it alone; `--any`/`--all` are gone.
- `ON` runs steps when the app is running (in a `LAUNCH` block), and sets
  states while a process runs (in a stage), the process defined with
  `RUN --when-started … AS <name>` and run with `START`.
- The step options `--name`, `--on-failure=ask`, `--alive`, `--done` and
  `--asks` are gone, and a build never asks anything.

## Checklist

- [x] Callum answers the open questions (or accepts the proposals).
- [x] Spec: every doc in the table above updated, no stale mention of a
      removed feature left (`grep` for `VAR`, `EMIT`, `WATCH`, `--alive`,
      `--on-failure`, `${var.`, `${signal.` as payload).
- [x] Deviation rows added to docs/second-chance.md.
- [x] AGENTS.md's docs table updated for any renamed or new doc.
- [x] The foundation plan's milestones updated where they name a removed
      feature (`--on-failure=ask`, events).
- [ ] When implemented: tests for every requirement above, citing the spec
      sections; this plan copied to `docs/historical-plans/2026-11-14-states-and-signals.md`.
