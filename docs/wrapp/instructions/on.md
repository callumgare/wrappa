# ON

Runs its body each time what it names is
[triggered](../../glossary.md#trigger)
([variables-and-signals.md § "Signals"](../variables-and-signals.md#signals)): a
signal, a variable changing, a condition becoming true, or something a watcher
watches for, such as a line in a log.

```wrapp
ON SIGNAL <signal> [--when=<condition>] [--latest]
  …
END

ON VAR CHANGE <variable> [--when=<condition>] [--latest]
  …
END

ON CONDITION <expression>
  …
END

ON <watcher> [--when=<condition>] [--latest]
  …
END

ON BUILD END
  …
END

ON … THEN <statement>          # any of them, with a body of one statement
```

| `ON` … | Is triggered when |
| --- | --- |
| `SIGNAL <signal>` | the [signal](../../glossary.md#signal), declared with [`SIGNAL`](signal.md), is: `ON SIGNAL copying`, `ON SIGNAL wine::busy` |
| `VAR CHANGE <variable>` | the variable's value changes |
| `CONDITION <expression>` | the expression becomes true, a condition as [`IF`](if.md) takes one: `ON CONDITION var.copied == var.total` |
| `OUTPUT`, `EXIT`, `WINDOW` | in a `RUN`'s or `START`'s `WITH`, that statement's own process writes a line, ends, or shows a window ([variables-and-signals.md § "Events of a statement's own"](../variables-and-signals.md#events-of-a-statements-own)) |
| an event of a code instruction's | in that instruction's use's `WITH`, its work says so: `ON INSTALLED` ([variables-and-signals.md § "A code instruction's events"](../variables-and-signals.md#a-code-instructions-events)) |
| a watcher written in place | it finds what it watches for: `LOG`, `FILE`, `GROWS`, `PROCESS`, `STALLED`, `QUIET` (none of several signals triggering for a while, [variables-and-signals.md § "`QUIET`: nothing for a while"](../variables-and-signals.md#quiet-nothing-for-a-while)), or a module's |

```wrapp
VAR step = "starting"
SIGNAL copied ON MANUAL TRIGGER
SIGNAL phase
  ON MANUAL TRIGGER
  FIELD name --kind=text
END

ON VAR CHANGE step THEN TRIGGER phase --name=${var.step}
ON SIGNAL copied THEN TRIGGER phase --name=copied

RUN
  wine setup.exe      # with the wine module
WITH
  ON OUTPUT CONTAINS "Installation complete" THEN TRIGGER phase --name=installed
END
```

**Good to know**

- **In a build, its body may only hold `TRIGGER`s**, and `IF`s around
  them, so nothing a step reads depends on when a trigger comes.
  `ON BUILD END` is the exception: its body holds steps.
- **In a `RUN`'s or `START`'s `WITH`, its body may also end the statement**,
  with [`STOP`](stop.md) or [`FAIL`](fail.md), or say it's [`READY`](ready.md).
  In a code instruction's, it may do the first two.
- In a `LAUNCH` block, its body may hold anything the launch may run,
  except another `ON`.
- What triggered it is read in its body as `${event.<field>}`:
  `ON LOG setup.log MATCHES "(?<done>\d+)%" THEN TRIGGER progress --done=${event.done}`.
- To run the same thing for several watchers, give each its own `ON … THEN
  TRIGGER <signal>`, and write the body once, in an `ON SIGNAL <signal>`.

> **Not yet supported:** a process named by a pattern (a glob or regex), as
> well as by `--named`'s exact name; and a guard that stops a launch whose
> `ON`s trigger one another without end, as a build's limits do
> ([variables-and-signals.md § "Signals"](../variables-and-signals.md#signals)).

<details>
<summary>Full rules: listening, where it's written, data, <code>--when</code> and <code>--latest</code>, order</summary>

- **It hears its signal's triggers from its statement on.** For how long a
  signal watches is in
  [variables-and-signals.md § "When a signal listens"](../variables-and-signals.md#when-a-signal-listens).
- **An `ON` with its watcher written in place** is an unnamed signal,
  which watches from its statement.
- **`ON … THEN <statement>`** is an `ON` whose body is that one statement,
  with no `END`
  ([syntax.md § "`THEN`: a body of one statement"](../syntax.md#then-a-body-of-one-statement)).
  The body follows the same rules as a block's.
- **`ON` is always followed by a keyword naming its watchable**, so the
  forms never overlap. Its signal, variable or watcher is written by its name,
  bare, as any handle is; a value is read with `${…}` ([syntax.md](../syntax.md)).
  A `PARAM` of a handle's kind is written by its name too ([PARAM](param.md)).
- **A process** is the name of one started with `AS`
  (`ON PROCESS wineserver --end`)
  ([variables-and-signals.md § "Watching a process"](../variables-and-signals.md#watching-a-process)).
  **`--named="<name>"`** in its place is any process on the Mac with exactly
  that name (`ON PROCESS --named="Steam" --start`).
- **A started process's output is a file** too, watched with `LOG`:
  `ON LOG "${process.server.output}" MATCHES "…"`.
- **Where it's written decides what its body may hold**: in a build, only
  [`TRIGGER`](trigger.md)s and `IF`s around them, except
  [`ON BUILD END`](#on-build-end)'s; in a `LAUNCH` block, anything the
  launch may run except an `ON`, its body running beside the launch's
  steps. When each listens, and when a build's `ON VAR CHANGE` and
  `ON CONDITION` run their bodies, are
  [variables-and-signals.md § "Where `ON` can be written"](../variables-and-signals.md#where-on-can-be-written)'s.
- **An `ON VAR CHANGE`'s body is handed no data**: it reads the variable as
  `${var.<name>}`, its value where the body is reached, not the one
  before.
- **Its body never holds an `ON`**, in a build or a launch
  ([blocks-and-scope.md § "Body contexts"](../blocks-and-scope.md#body-contexts)).
- **In a [`SIGNAL`](signal.md) block, `ON <watcher>` is one line**, with no body
  and no `END`: it names the signal's watcher.
- **The trigger's data** is read in its body, and in its `--when`, as
  `${event.<field>}`, whether it listens to a named signal or has its watcher
  written in place. A variable changing, a condition becoming true and a `QUIET`
  have no fields
  ([variables-and-signals.md § "A trigger's data"](../variables-and-signals.md#a-triggers-data)).
- **`--when=<condition>`** runs it only for the triggers for which the
  condition holds, a condition as [`IF`](if.md) takes one. An option's value is
  a word, so its condition is written in `${…}`:
  `--when=${var.phase != "done"}`.
- **Triggers queue**: each is handled by every `ON` listening to it before
  the next. **`--latest`** keeps at most one trigger waiting for it, the
  newest, for a watcher that triggers faster than its `ON` keeps up.
- **For one trigger, `ON`s run in the order they're written**, each finishing
  before the next starts. So at launch an `ON` that sets variables another
  reads comes first, and `lint` warns when one that reads a variable is
  written above the one that sets it, for the same signal or variable
  (`on-reads-var-set-below`).
- **`ON BUILD END` isn't a trigger**, but steps run at the end of the
  build ([below](#on-build-end)).

</details>

## `ON BUILD END`

Steps run once the [target](../../glossary.md#target)'s last step has run, on
the finished tree, before the app is signed: clean-up that has to come
last, and what packs up what earlier steps made, such as a Wine prefix
packed into a disk image.

```wrapp
REGISTER INSTRUCTION make-prefix
  RUN ./make-prefix.sh
  ON BUILD END
    RUN ./pack-prefix.sh          # packing, which has to come last
  END
END

STAGE game
  MAKE-PREFIX
  RUN ./install.sh
  ON BUILD END
    RUN rm -rf prefix/drive_c/setup
  END
END
# the build's end: the game's clean-up, then the prefix packed
```

**Good to know**

- **They run last-registered first**, as Swift's and Go's `defer` do.
- Only the target's chain of stages counts: a stage that's only copied from
  runs none of its own.
- A build that fails runs none.

<details>
<summary>Full rules: where it's written, order, what it holds, and its layer</summary>

- **It's written wherever a step can be**, a `REGISTER INSTRUCTION` block
  included, so an instruction registers what must come last for it, and
  the `.wap` file using it never writes it.
- **It belongs to the stage it's reached in, and is inherited through
  `FROM`**, as a declaration is
  ([blocks-and-scope.md § "Inherited scope"](../blocks-and-scope.md#inherited-scope)).
  Only the target's chain counts: a stage that's only copied from
  (`ADD stage://…`) runs none of its own, so a stage that installs with
  Wine, copied from for its files, never packs its prefix. A top-level one
  is every stage's.
- **They run last-registered first**, as Swift's and Go's `defer` do: a
  `.wap` file's clean-up, registered after an instruction's packing, runs
  before it.
- **When**: after what's still alive at the target's end is stopped or
  unmounted
  ([processes-and-mounts.md § "What ends them"](../processes-and-mounts.md#what-ends-them)),
  and before `APP`'s values are written into `Info.plist` and the app is
  signed. A process an end step starts is stopped, and a mount removed,
  when its body ends. A build that fails runs none.
- **Its body holds what a stage's does except a declaration**: steps, `SET`,
  processes and mounts, `TRIGGER`, and `IF` and `FOR` around them; never
  `APP`, `LAUNCH`, `LAYER-HINT`, an `ON`, or a declaration
  ([blocks-and-scope.md § "Body contexts"](../blocks-and-scope.md#body-contexts)).
- **It may change variables**, by `SET` or a code instruction's, as the
  [run order](../../glossary.md#run-order) carries on through the end steps.
  One end step's variable is read by those after it, and a `LAUNCH` starts
  from after the last, so it sees the variables they leave
  ([execution-model.md § "The run order"](../../execution-model.md#the-run-order)).
- **It's planned like any step**, and the plan lists the end steps after
  the stages', in the order they'll run
  ([formats/plan.md](../../formats/plan.md)).
- **The end steps keep one layer**, of the finished tree, keyed on the
  target's last step's key and their own, so a build restored entirely
  from the cache runs none of them again
  ([building/what-builds-keep.md](../../building/what-builds-keep.md#layers)).
- **It isn't a trigger.** `BUILD END` is a fixed point in the run order,
  not something that comes at an unknown time, so, unlike any other `ON` in
  a build, its body holds steps, and the build stays deterministic.
  `BUILD` is reserved, as wrappa's own watchables are, so no
  `REGISTER WATCHABLE BUILD` can make it ambiguous
  ([extensions/extension-points.md § "REGISTER WATCHABLE"](../../extensions/extension-points.md#register-watchable)).
  In a `LAUNCH` block, it fails the plan, and `lint`.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wrong-argument-count`](../../check-ids.md#wrong-argument-count) | An `ON OUTPUT` that says nothing to look for, or an `ON QUIET` naming no signals outside a `WITH`, or in one with no other event to listen to. |
| [`wrong-context`](../../check-ids.md#wrong-context) | In a build, an `ON`'s body holds more than `TRIGGER`s and `IF`s; an `ON` is in an `ON`'s body; or `ON BUILD END` is in a `LAUNCH` block. |
| [`event-outside-on`](../../check-ids.md#event-outside-on) | A trigger's data is read outside an `ON`. |
| [`unknown-field`](../../check-ids.md#unknown-field) | An `${event.<field>}` its trigger doesn't have. |
| [`then-without-statement`](../../check-ids.md#then-without-statement) | A `THEN` with no statement after it on its line. |
| [`then-opens-block`](../../check-ids.md#then-opens-block) | The statement after a `THEN` opens a block. |
| [`top-level-watcher-reads-tree`](../../check-ids.md#top-level-watcher-reads-tree) | A top-level `ON` with its watcher written in place reads the tree. |
| [`on-reads-var-set-below`](../../check-ids.md#on-reads-var-set-below) | A warning: in a `LAUNCH` block, an `ON` reads a variable that one below it, listening to the same signal or variable, sets. |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | A `--when` condition, or an `ON CONDITION`'s, isn't `true` or `false`. |

</details>
