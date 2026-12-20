# The execution model

How a `.wap` file is run, from parsing to launch: the phases wrappa goes
through, when each value is known, what may be computed when, what the top
level does, and what whoever runs a build can follow of it. The rules here
are what the rest of the spec is checked against, as features are checked
against [the goals](goals-and-principles.md).

In short: a `.wap` file is parsed and checked, then **planned**, which works
out everything that can be known before anything runs and leaves the rest
as structure. The plan's steps are then **built**, in a fixed order, into an
app, and the app **launches** what the build recorded, each time someone
opens it. Planning and building give the same result from the same inputs,
as far as wrappa can make them; a launch follows the person, the clock and
its processes, and doesn't.

## A build language first

Where what suits a build and what suits computing at launch pull apart, the
build wins.

- **A build is a fixed, ordered list of steps**, and someone writing one
  already thinks in the order they're carried out. The language reads that
  way, from the simplest `.wap` file to a very complex one: a
  [state](glossary.md#state) has one value along the
  [run order](glossary.md#run-order), as a variable in a script does
  ([The phases](#the-phases)).
- **Launch logic is second.** A [`LAUNCH`](wrapp/instructions.md#launch)
  covers the common cases, and some more complex ones, but past a point the
  right answer is a script the app launches, and the language doesn't
  stretch to avoid it. There's no embedded scripting language
  ([implementation-notes.md](implementation-notes.md) keeps the idea).

## The phases

A [phase](glossary.md#phase) is what wrappa is doing. There are four, named
as the [extension protocol](extensions/extension-protocol.md) names them:

| | `lint` | `plan` | `build` | `launch` |
| --- | --- | --- | --- | --- |
| **Started by** | `wrappa lint` | `wrappa plan`, and every build first | `wrappa build`, or a program using the [Swift API](swift-api.md) | someone opening the app |
| **Runs** | the parser and every check, on every stage and branch; a target's plan too, when it's given the inputs that target reads | the target worked out into a plan: its stages in run order, custom instructions expanded, what's known when planned filled in, `IF`s decided | the plan's steps, in the run order, restoring what [layers](building/layers.md) it can | the app's launch, as the build recorded it |
| **May read** | the `.wap` file, its modules, and what they name; nothing a plan would need (inputs it isn't given, the Mac's facts) | the inputs and the Mac's facts (`${platform.…}`); it records the files the steps read, for layers to hash | what the plan gives each step, and what it's allowed outside the app ([isolation.md](isolation.md)) | the app, its stores, and what the launch's steps are allowed |
| **May do** | nothing: it changes no file | nothing outside its sandbox: a handler is only asked, never does work | write the tree, run processes, download | what the launch's steps do, as the person's app |
| **Its values are** | known when planned, or marked unknown | [known when planned](#when-a-value-is-known) | known when planned, apart from what a build's `ON` hands its `TRIGGER`s | known when reached |
| **A caller follows** | each problem, at its line | the plan, as text or JSON ([building/planning.md](building/planning.md)) | the builder's events and the build's signals' triggers ([Following a build](#following-a-build)) | nothing outside the app; it keeps a log ([app-runtime.md](app-runtime.md)) |

- **Planning is deterministic.** The same `.wap` file, inputs, Mac and target
  give the same plan: the same steps, in the same order, reading the same
  values. Planning always ends, as nothing in it can loop without a bound or
  recurse ([What may be computed when](#what-may-be-computed-when)).
- **Building is deterministic, as far as wrappa can make it.** Every value a
  step reads is in the plan, and the run order is fixed by the target, so
  whatever a step reads is the same in every build of that target. What a
  step's own command does with what it's given (the network, the clock) is
  its own, which is why a step's [layer](glossary.md#layer) is keyed by what
  it reads, and a download is better pinned by a checksum.
- **The run order is fixed by the target.** It's the order a build of the
  target, one step at a time, would reach each line. The
  [top level](#the-top-level-and-the-tree) comes first when a target is
  given. A stage's `FROM` stage comes before its body, and a stage it adds
  from comes at the step that adds from it, the stage needing it waiting
  there. A stage needed in two places comes at the first. Last come the
  target's [`ON BUILD END`](wrapp/instructions.md#on-build-end) steps,
  last-registered first. It never depends on the order stages are
  written in, or on how long anything takes.
- **Stages are built side by side only where that can't change anything a
  step reads or a caller follows.** Stages that set or read the same state,
  or arm, trigger or listen to the same signal, run one after another, in
  the run order. So neither a step's values, an arming error, nor the order
  of the triggers that follow the run order depends on scheduling. Building side by side is
  for speed, and only for stages that share none of these.
- **A build never feeds a value back into planning.** Nothing a step makes
  is read while planning, and a build's `ON` can't `SET` a state, only
  trigger a signal ([Following a build](#following-a-build)).
- **A launch isn't deterministic**, and needn't be: it follows the person,
  the clock and its processes. It's planned when the app is built, as a
  build's steps are, and what's left for when the app runs is read as the
  app reaches it ([app-runtime.md](app-runtime.md)).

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
  [context](glossary.md#context)**: a build's step takes a value known when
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
  ([extensions/extension-protocol.md](extensions/extension-protocol.md)).
  A launch is recorded in the app as its parts, its `IF`s and `ON`s
  kept, its values filled in where they're known
  ([building/planning.md](building/planning.md)).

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
| **known when reached** (a launch, and a launch's `ON` bodies; a build's `ON` body only triggers signals) | all of that, and `REPEAT … UNTIL`, `WHILE`, `BREAK`, `TRY … ELSE`, and `SET` to any expression | nothing more than its context already forbids |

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
  `--done-when=` instead ([wrapp/instructions.md](wrapp/instructions.md)).
- **Custom instructions are macros**, expanded while planning, and never
  recursive, directly or through others: a cycle is one error, at the
  first `REGISTER INSTRUCTION` of it in the file, naming the chain, as a
  stage's is. A code instruction's steps are known only once its handler
  answers, so a cycle through one (its step using it again, directly or
  through others) is found as it's planned: the plan fails at the use that
  closes it, naming the chain.
- **User functions that return a value are left out for now**, not
  forbidden: a function returning a value is a second kind of callable, to
  take on when a `.wap` file needs one. There are no built-in functions yet
  either.
- **A value read from a file is left out for now**, while building and at
  launch. While building it would be a build feeding planning, as Nix's
  import from derivation is.

## The top level and the tree

The [tree](glossary.md#tree) is the files a stage builds, which becomes the
app. The [top level](glossary.md#top-level) is everything outside every
`STAGE` and `REGISTER` block, and whether it has a tree depends on whether a
target is given.

- **What runs a process or changes the tree needs a tree**: the steps
  (`ADD`, `RUN`, `EDIT`), and `START`, `STOP`, `WAIT`, `MOUNT` and
  `UNMOUNT`. Where there's no tree, they're skipped, and so is the top
  level's [`FROM`](wrapp/instructions.md#from), which gives it one. So is a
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
  [`FROM`](wrapp/instructions.md#from) names, built as the target.
- **A stage it needs runs at the statement that needs it**, a step or its
  `FROM`, and sees the top level as it stands there: what's declared or set
  below that statement isn't there yet.
- **Reading something declared below is an error `lint` reports**, whether
  or not a target is given, as the same `.wap` file can be built either way.

```wrapp
STAGE game
  RUN echo ${const.title}            # an error: built at the ADD below, before title is declared
END

ADD stage://game/Resources/ Resources/
CONST title = "OpenTTD"
```

### A module's top level

- **It runs once, without a tree**, the first time the build reaches a `USE`
  of the module, so a second `USE`, which must give it the same values,
  doesn't set its states again. A `USE` giving it other values fails the
  plan: a module has one instance in a build. Its
  declarations and `SET`s take effect; its steps and `FROM` never run, so a code
  instruction's use with an execute step sets nothing there, as at a
  target's top level
  ([modules/overview.md](modules/overview.md)).
- **Its `APP`s and `LAUNCH`es are its own default build's**, and never the
  importer's.

### A signal at the top level

A top-level signal with no parameters is armed for the whole build, so its
watcher can't read a tree: one that does (a `FILE` path, say) is an error,
whether or not a target is given. One with parameters is armed by a step in
a stage, and watches that stage's tree
([wrapp/states-and-signals.md](wrapp/states-and-signals.md)).

## Following a build

Whoever runs a build (the person running `wrappa build`, or a program
using the Swift API) follows it through its signals, not its states.
Each [trigger](glossary.md#trigger) is reported as it happens, with its
data. In `wrappa build`'s table, a run of one signal's triggers is one line
holding the latest trigger's data
([cli.md § "Progress"](cli.md#progress)), and a caller may keep a progress
bar the same way. The builder's own
events (a statement reached and ended, a layer restored or kept) are
reported beside them
([wrapp/states-and-signals.md](wrapp/states-and-signals.md),
[swift-api.md § "The builder's events"](swift-api.md#the-builders-events)).

- **In a build, an `ON`'s body may only trigger signals**: `TRIGGER
  <signal>`, its data given as options, with `IF`s around them and nothing
  else. It can't `SET`, so nothing a step reads depends on when a log line
  or a file appeared. `--when=` and `--latest` work there as anywhere. At launch, an `ON`'s
  body may hold anything a launch may run.
- **`TRIGGER` may also be written between steps**:
  `TRIGGER phase --name=installing`.
- **An `ON` may listen for a state changing** (`ON STATE CHANGE <state>`),
  triggering a signal. In a build its body runs at the `SET`, before the
  next line, so it reads the value that `SET` gave. That's how a `.wap` file
  publishes a state it wants followed. An `ON CONDITION` likewise triggers
  at the `SET` that makes its condition true, before the next line.
- **A build's `ON` listens from its line to the end of its stage, in the run
  order**, and hears whatever happens in that time, in any stage, as the run
  order fixes what that is. A top-level one, with a target given, listens to
  the end of the build.
- **Every signal has a watcher.** One triggered only by `TRIGGER` says so,
  with `ON MANUAL TRIGGER`; `TRIGGER` given any other signal is an error.

```wrapp
SIGNAL phase
  ON MANUAL TRIGGER
  FIELD name --kind=text
END

SIGNAL copying
  PARAM installer --kind=process
  ON LOG "${param.installer.output}" MATCHES "Copying (?<done>\d+) of (?<total>\d+)"
END

STAGE game FROM wine::macfixes-11.23-build4
  WINE::PREFIX --create
  TRIGGER phase --name=installing
  RUN --monitor-process=copying wine setup.exe   # a caller follows copying's triggers
  TRIGGER phase --name=patching
  RUN wine patch.exe
END
```

### What a restored layer replays

A build that restores a layer runs none of the steps it covers, so:

- **Triggers that follow the run order are replayed**, in order, from the
  plan being built: a `TRIGGER` between steps, and one from a state
  changing or a condition becoming true (`ON STATE CHANGE`, `ON CONDITION`),
  at its `SET`. A caller hears the same whether the build ran those steps or
  restored them. Above, `phase`'s triggers are replayed.
- **Triggers that follow a process aren't** (a log line, a file appearing),
  as a restored layer never ran the process. Above, `copying`'s aren't
  ([building/layers.md](building/layers.md)).
