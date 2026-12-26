# The execution model

How a `.wap` file is run, from parsing to launch: the phases wrappa goes
through, the order a build runs in, when each value is known, what may be
computed when, and what the top level does. The rules here are what the rest
of the spec is checked against, as features are checked against
[the goals](goals-and-principles.md).

In short: a `.wap` file is parsed and checked, then **planned**, which works
out everything that can be known before anything runs and leaves the rest
as structure. The plan's steps are then **built**, in a fixed order, into an
app, and the app **launches** what the build recorded, each time someone
opens it. Planning and building give the same result from the same inputs,
as far as wrappa can make them; a launch follows the person, the clock and
its processes, and doesn't.

## A build language first

Where what suits a build and what suits computing at launch pull apart, the
build wins. A [`LAUNCH`](wrapp/instructions/launch.md) covers the common cases, and
some more complex ones. Past a point, the right answer is a script the app
launches, and the language doesn't stretch to avoid it.

> **Not yet supported:** launch logic written in an embedded scripting
> language.

## The phases

A [phase](glossary.md#phase) is what wrappa is doing. There are four, named
as the [extension protocol](extensions/protocol/messages.md) names them:

| | `lint` | `plan` | `build` | `launch` |
| --- | --- | --- | --- | --- |
| **Started by** | `wrappa lint` | `wrappa plan`, and every build first | `wrappa build`, or a program using the [Swift API](swift-api.md) | someone opening the app |
| **Runs** | the parser and every check, on every stage and branch; a target's plan too, when it's given the inputs that target reads | the target worked out into a plan: its stages in run order, custom instructions expanded, what's known when planned filled in, `IF`s decided | the plan's steps, in the run order, restoring what [layers](building/what-builds-keep.md#layers) it can | the app's launch, as the build recorded it |
| **May read** | the `.wap` file, its modules, and what they name; nothing a plan would need (inputs it isn't given, the Mac's facts) | the inputs and the Mac's facts (`${platform.…}`); it records the files the steps read, for layers to hash | what the plan gives each step, and what it's allowed outside the app ([isolation.md](isolation.md)) | the app, its stores, and what the launch's steps are allowed |
| **May do** | nothing: it changes no file | nothing outside its sandbox: a handler is only asked, never does work | write the tree, run processes, download | what the launch's steps do, as the person's app |
| **Its values are** | known when planned, or marked unknown | [known when planned](#when-a-value-is-known) | known when planned, apart from what a build's `ON` hands its `TRIGGER`s | known when reached |
| **A caller follows** | each problem, at its line | the plan, as text or JSON ([building/planning.md](building/planning.md)) | the builder's events and the build's signals' triggers, never its states ([wrapp/states-and-signals.md § "Following a build"](wrapp/states-and-signals.md#following-a-build)) | nothing outside the app; it keeps a log ([app-runtime.md](app-runtime.md)) |

- **Planning is deterministic.** The same `.wap` file, inputs, Mac and target
  give the same plan: the same steps, in the same order, reading the same
  values. Planning always ends, as nothing in it can loop without a bound or
  recurse ([What may be computed when](#what-may-be-computed-when)).
- **Building is deterministic, as far as wrappa can make it.** Every value a
  step reads is in the plan, and the [run order](#the-run-order) is fixed by
  the target, so whatever a step reads is the same in every build of that
  target. What a step's own command does with what it's given (the network,
  the clock) is its own, which is why a step's [layer](glossary.md#layer) is keyed by what
  it reads, and a download is better pinned by a checksum.
- **A build never feeds a value back into planning.** Nothing a step makes
  is read while planning, and a build's `ON` can't `SET` a state, only
  trigger a signal
  ([wrapp/states-and-signals.md § "Where `ON` can be written"](wrapp/states-and-signals.md#where-on-can-be-written)).
- **A launch isn't deterministic**, and needn't be: it follows the person,
  the clock and its processes. It's planned when the app is built, as a
  build's steps are, and what's left for when the app runs is read as the
  app reaches it ([app-runtime.md](app-runtime.md)).

### The run order

A build's [run order](glossary.md#run-order) is the order a build of its
target, one step at a time, would reach each statement. It's fixed by the
target, so it's known when planned, and whatever a step reads is the same in
every build of that target.

- **Stages run where a build of the target, one step at a time, would reach
  them: right before they're needed, not after, and not before.** A stage's
  `FROM` stage runs before its body; a stage it adds from runs at the step
  that adds from it, the stage needing it waiting there; a stage needed in
  two places runs at the first. This depends only on the target and the
  steps, never on the order stages are written in, or on how long anything
  takes.
- **With `--target`, the top level runs first, without a tree**, so every
  top-level declaration and `SET` is in place before the first stage runs.
  Without one, the top level is one stage, its
  [`FROM`](wrapp/instructions/from.md) stage running where `FROM` is written, and
  a stage it needs sees the top level as it stands at the step or `FROM`
  that needs it
  ([The top level and the tree](#the-top-level-and-the-tree)).

  ```wrapp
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
  [`ON BUILD END`](wrapp/instructions/on.md#on-build-end) steps run, last-registered
  first, and the run order carries on through them. A state one sets is
  read by those after it, and a `LAUNCH` starts from after the last of
  them, each state at its value there.
- **Stages that set or read the same state, or arm, trigger or listen to the
  same signal (a `QUIET` reading it included), run one after another**, in
  the run order. wrappa may build stages side by side, for speed, only where
  they share none of these. So neither a step's values, an arming error, nor
  the order of the triggers that follow the run order depends on scheduling.

## When a value is known

Every value is known at one of two points. When a value is known isn't a
phase: it's a property of the value, which decides the phase that works it
out.

| A value… | Is worked out | Such as |
| --- | --- | --- |
| **[known when planned](glossary.md#known-when-planned)** | once, while planning | an input, a `CONST`, a custom instruction's `PARAM`, `${platform.…}` and a state in a build: every argument of a build's step, an `IF` in a stage |
| **[known when reached](glossary.md#known-when-reached)** | once, when the line reading it is reached: during a build, in an `ON`'s body, or in a launch | a trigger's data (`${signal.…}`), a started process's fields, a store's folder at launch, a state in a `LAUNCH` block, `${platform.…}` at launch (the Mac the app is opened on), a failure's `${error.…}` |

- **An expression is known when the last of what it reads is known**: one
  reading an input and a trigger's data is known when reached.
- **Each slot says the latest it accepts, through its
  [body context](glossary.md#body-context)**: a build's step takes a value known when
  planned; a build's `ON` body, and a launch's step, one known when reached.
  A value known later than its slot accepts is an error, naming what made
  it so.
- **A state in a build is known when planned.** Its `SET`s are in the run
  order, and a build's `ON` can't `SET` one, so a state is a plain variable
  there. In a `LAUNCH` block, a state is read as it stands when the line
  reading it is reached; a one-program `LAUNCH` reads it at its value at the
  build's end
  ([wrapp/states-and-signals.md § "Known when planning"](wrapp/states-and-signals.md#known-when-planning)).
- **An `IF` is decided when its context's values are known**: while
  planning, so a branch a build doesn't take is dropped from the plan; or
  when it's reached, in a launch or an `ON`'s body. It's one `IF`, with
  nothing special said about either.
- **Planning works out everything known when planned, and leaves the rest as
  structure**: in the `lint` phase, an executable handler is given what
  isn't known yet marked `{ "unknown": … }`
  ([extensions/protocol/messages.md](extensions/protocol/messages.md)).
  A launch is recorded in the app as its parts, its `IF`s and `ON`s
  kept, its values filled in where they're known
  ([formats/plan.md § "A launch's nodes"](formats/plan.md#a-launchs-nodes)).

## What may be computed when

A `.wap` file may compute: arithmetic, comparison, building text
([wrapp/value-expressions.md](wrapp/value-expressions.md)). What's
limited is *when*, to keep three properties:

- **Planning always ends, and gives the same plan from the same inputs.**
  `lint`, a layer's key and `wrappa plan` are only trustworthy because of it.
- **A line's structure never depends on a value.** `${…}` makes values,
  never instructions, options' names or blocks, so the parser, `wrappa fmt`
  and `wrappa lint` never work anything out to know a line's shape
  ([wrapp/syntax.md](wrapp/syntax.md)). What decides a line's shape
  is its keyword's [signature](glossary.md#signature), so nothing that adds
  keywords depends on a value either. A `STAGE`, `REGISTER` or `USE` is never
  written inside an `IF`, a loop or a `TRY`, and a `FROM` given a value takes
  only a path, which passes on no declarations
  ([wrapp/blocks-and-scope.md § "Scope blocks"](wrapp/blocks-and-scope.md#scope-blocks)).
- **A build never feeds a value back into planning.**

| Where the values are | May | May not |
| --- | --- | --- |
| **known when planned** (a build's steps, an `IF` in a stage) | arithmetic, comparison and text operators; conditions; custom instructions, never recursive; `FOR … IN` over a list known when planned | loop without a bound; recurse; read what a build has made |
| **known when reached** (a launch, and a launch's `ON` bodies; a build's `ON` body only triggers signals) | all of that, and `REPEAT … UNTIL`, `WHILE`, `BREAK`, `TRY … ELSE`, and `SET` to any expression | nothing more than its body context already forbids |

- **`FOR <name> IN <list> … END` may be written anywhere**, over a list
  known where it's reached: when planned, in a build; when reached, at
  launch. Its list is finite, so it always ends. Its body may not
  declare anything, as a declaration there would be made again on each pass,
  nor may a `REPEAT`'s or `WHILE`'s
  ([wrapp/blocks-and-scope.md](wrapp/blocks-and-scope.md)).
- **`REPEAT … UNTIL`, `WHILE … END` and `BREAK` are a launch's only**, where
  trying again and waiting on a person are the point. They needn't end: a
  person or a process ends them.
- **`TRY … ELSE … END` is a launch's only.** It handles a step failing,
  which in a build would be the build steering what runs next, feeding
  planning. A build ends a step on a signal with `RUN --fail-when=` or
  `--done-when=` instead
  ([wrapp/processes-and-mounts.md § "Ending a process early"](wrapp/processes-and-mounts.md#ending-a-process-early)).
- **Custom instructions are macros**, expanded while planning, and never
  recursive, directly or through others: a cycle is one error, at the
  first `REGISTER INSTRUCTION` of it in the file, naming the chain, as a
  stage's is. A code instruction's steps are known only once its handler
  answers, so a cycle through one (its step using it again, directly or
  through others) is found as it's planned: the plan fails at the use that
  closes it, naming the chain.

> **Not yet supported:** a function that returns a value, whether a `.wap`
> file's own or built in; and a value read from a file, while building or at
> launch.

## The top level and the tree

The [tree](glossary.md#tree) is the files a stage builds, which becomes the
app. The [top level](glossary.md#top-level) is everything outside every
`STAGE` and `REGISTER` block, and whether it has a tree depends on whether a
target is given.

- **What runs a process or changes the tree needs a tree**: the steps
  (`ADD`, `RUN`, `EDIT`), and `START`, `STOP`, `WAIT`, `MOUNT` and
  `UNMOUNT`. Where there's no tree, they're skipped, and so is the top
  level's [`FROM`](wrapp/instructions/from.md), which gives it one. So is a
  [code instruction](glossary.md#code-instruction)'s use with an execute
  step, which sets no state either: its `sets` say what its step did, and
  it doesn't run. One whose steps are all
  instruction steps is expanded, each skipped or taken as written there.
- **Everything else takes effect, in the run order**: declarations, `SET`,
  `IF`, `USE`, `REGISTER`, `APP`, `LAUNCH`. An `ON` is allowed, and listens; its body is held
  to the same rule, which a build's `ON` (`TRIGGER` only) already meets.
  With a target given, a top-level `ON` listens for the whole build, from
  its line on.
- **Declarations follow the run order too**, as `ENV` does in a
  Dockerfile: something is usable from the line that declares it, at the
  top level as in a stage.
- **A top-level signal with no parameters can't watch the tree**, whether or
  not a target is given ([SIGNAL](wrapp/instructions/signal.md)).
- **A module's top level runs once, without a tree**, the first time the
  build reaches a `USE` of it ([USE](wrapp/instructions/use.md)).

### With a target

- **The top level runs first, without a tree**, so everything it declares,
  sets and records is in place before the first stage runs, as Docker's
  `ARG`s before the first `FROM` are.
- **Every stage starts from it**, as from a stage it's built `FROM`: the
  stage's own statements win over it.
- **Its `FROM` is skipped**, as its steps are, so what a stage starts from
  never includes what `FROM` would pass on. A statement that takes effect
  here may not read a name only `FROM` gives, whether or not a target is
  given.

```wrapp
STATE arch = "x86_64"
IF platform.arch == "arm64"
  SET arch = "arm64"
END

STAGE prefix
  RUN mkdir -p drive_c && echo ${state.arch} > drive_c/arch.txt   # "arm64" on an Apple silicon Mac
END

ADD stage://prefix/drive_c Resources/drive_c/  # skipped with --target prefix: no tree
```

### Without one

- **The top level is one stage, from an empty tree**, or from what its
  [`FROM`](wrapp/instructions/from.md) names, built as the target.
- **Its statements run in the order written**, as one sequence, wherever they
  are among the stages.
- **A stage it needs, directly or through others, runs at the statement that
  needs it**, a step or its `FROM`, and sees the top level as it stands
  there: what's declared or set below that statement isn't there yet.
- **Reading something declared below is an error `lint` reports**, whether
  or not a target is given, as the same `.wap` file can be built either way.

```wrapp
STAGE game
  RUN echo ${const.title}            # an error: built at the ADD below, before title is declared
END

ADD stage://game/Resources/ Resources/
CONST title = "OpenTTD"
```
