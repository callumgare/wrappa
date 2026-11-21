# The Wrappfile's language core: the plan

Status: implemented in the spec; moved here 2026-11-21. Started
2026-11-16 and updated as decisions were made. The reasoning behind it is
the language review (`.local/reviews/2026-11-16-language-review.md`,
local-only), which is frozen: this plan is where what was decided is kept.

## Why

The Wrappfile grew into a programming language one instruction at a time:
variables, conditionals, macros, modules, events, and a planner that works
out part of the program and leaves the rest for later. Each part is sound,
but each was designed on its own, so the language has several line shapes,
an unwritten rule for bare names and `${…}`, five overlapping type systems,
three meanings of `IF`, and rules about when a value is known spread over
six docs (review § "Where it's inconsistent" (`.local/reviews/2026-11-16-language-review.md`, local-only)).
This plan gives it a small, deliberate core, before anything is
implemented, while changing it costs only spec text.

## Decided

Each was agreed by Callum in discussion, 2026-11-16, unless it says
otherwise.

### 1. Power limited by when a value is known

The Wrappfile may compute: arithmetic, comparison, building text. What's
limited is *when*, to keep three properties:

- **Planning always ends, and gives the same plan from the same inputs.**
- **A line's structure never depends on a value**: `${…}` makes values,
  never instructions or blocks.
- **A build never feeds a value back into planning.**

| Values | May | May not |
| --- | --- | --- |
| **known when planned** (a build's steps, an `IF` in a stage) | arithmetic, comparison and text operators; conditions; macros, never recursive; `FOR … IN` over a list known when planned | loop without a bound; recurse; read what a build has made |
| **known when reached** (a launch, and a launch's `ON` bodies; a build's `ON` body only `TRIGGER`s, decision 13) | all of that, and `REPEAT … UNTIL`, `WHILE`, `BREAK`, and `SET` to any expression | nothing more than its context already forbids |
| **followed** (an element's options, an element's `IF`) | expressions, worked out again as what they read changes | steps, or `SET` |

- **User functions that return values are left out for now**, not
  forbidden. Custom instructions are macros; a function returning a value is
  a second kind of callable, to take on when a Wrappfile needs one.
- **A `-` between two names is subtraction only with spaces around it**,
  as names keep their dashes; `lint` warns about one without.
- Reasoning: review § P1 (`.local/reviews/2026-11-16-language-review.md`, local-only).

### 2. When a value is known

Every value is **known when planned**, **known when reached**, or
**followed** (worked out again whenever what it reads changes).

- **It isn't a phase.** A phase is what wrappa is doing (`lint`, plan,
  build, launch). When a value is known is a property of the value, which
  decides the phase that works it out. A value known when reached is worked
  out during a build (in an `ON`'s body) or a launch; a followed value,
  over and over within a launch.
- **An expression is known when the last of what it reads is known.**
- **Each slot says the latest it accepts**, through its context.
- **An `IF` is decided when its context's values are known**: while
  planning, when reached, or again as they change. This keeps the ui plan's
  `IF` among elements, with nothing special said about it.
- **Planning works out everything known when planned**, and leaves the rest
  as structure (the protocol's `{ "unknown": … }` and `launch.json`'s parts,
  generalised).
- Reasoning: review § P7 (`.local/reviews/2026-11-16-language-review.md`, local-only).

### 3. Contexts and nodes

- **A node is any line in the generic shape**, with its body if it has one:
  the word for syntax only.
- **A context is a kind of body**, saying which nodes it holds, what each
  is there, and when its values must be known. What a node *is* depends on
  its context:

  | A node in… | Is a… |
  | --- | --- |
  | a stage, a handler, a launch, a build end, a progress body | **instruction** |
  | a body of elements | **element** |
  | a kind (`REGISTER KIND`) | **field** (`FIELD`) |
  | a signature (the start of a `REGISTER INSTRUCTION`, `REGISTER COMMAND-RUNNER` or `SIGNAL` block) | **parameter** (`PARAM`) |
  | a signal | **watcher** (its one-line `ON`), and **field** (`FIELD`, a hand-triggered signal's data, O21) |
  | a picker | **choice** (`CHOICE`; *option* is `--name`'s) |

- **A keyword exists only in the contexts that take it**: `FIELD` in a
  stage is an error, and takes up no instruction name.
- **`PARAM` stops being an instruction**: it's a node of the signature
  context, which is where it may be written by definition.
- **An instruction's signature lists the contexts it may be used in**,
  replacing the build-only and launch-only lists and the nesting table.
- **An extension can add a context** by giving its body's schema (the ui
  plan's C1); a handler gets a parsed, checked tree, never raw text.
- Reasoning: review § P8 (`.local/reviews/2026-11-16-language-review.md`, local-only).

### 4. The schema language

*Callum, 2026-11-16.*

- **One schema language** for `INPUT`, `PARAM`, `FIELD`, `RETURN --kind`,
  watchers' fields, elements' options, `${handler.…}` and an executable
  handler's answer to `signature`, written two ways that map one to one: `--kind=` and
  its options in a Wrappfile, JSON elsewhere.
- **The JSON form is a strict subset of JSON Schema 2020-12**: each keyword
  taken means what JSON Schema says; one wrappa doesn't support is an
  error, never ignored, so taking in more later is explicit and safe;
  wrappa's own additions are prefixed `wrappa:` (`wrappa:handle` for a handle,
  `format: wrappa:path` and the like for text with a meaning).
- **`--kind=flag` splits in two**: a boolean (`--kind=bool`, the schema's)
  given bare as `--name` (the signature's).
- The vocabulary: review § P6 (`.local/reviews/2026-11-16-language-review.md`, local-only),
  with `--kind=location` for what it calls `source` ([Terms](#8-terms)).

### 5. Naming: first, or after `AS`

- **A name that's the identity of what's defined comes first**:
  `STAGE`, `STORE`, `LOCK`, `SIGNAL`, `INPUT`, `CONST`, `STATE`, `PARAM`,
  `FIELD`, `REGISTER INSTRUCTION`, `REGISTER PATH-SCHEME`,
  `REGISTER WATCHABLE`, `REGISTER KIND`, `UI::WINDOW`, `UI::MENU`.
- **A name that labels the result of something a line does comes after
  `AS`**: `START`, `MOUNT`, `USE`, an element's or menu item's id, and a
  custom instruction that returns a handle.
- **The test**: could the line make sense with no name at all? If so, its
  name is `AS`.
- This is the spec as written; the change is writing the rule down.
  `STAGE <name> [FROM …]` stays (Callum, 2026-11-14), as a stage is only
  ever built by being named.
- **`AS` is case-insensitive**, as every keyword is, upper case being the
  convention. It's read as `AS` only unquoted and followed by one name that
  ends the line; a literal "as" there is quoted. A `START`'s command ends at
  the line's last unquoted `AS <name>`.

### 6. Signals: one thing, armed or not

- **A signal is one thing, armed or unarmed.** Armed, it can be triggered;
  unarmed, it can't, until something arms it (Callum, 2026-11-16, over
  *live*, *dormant*, *standby* and *offline*, as it pairs with *trigger* and
  says the signal can't be triggered, not that it's resting between triggers).
  Arming it while it's armed is an error naming both causes. It may be
  armed again later, with other arguments.
- **`ON <signal>` only listens** (Callum, 2026-11-16). It hears the
  signal's triggers from its line on, whenever the signal is armed, and never
  arms it. `WHEN ACTIVE` goes, with nothing in its place.
- **A signal with no `PARAM`s is armed from its declaration** until the end
  of its scope: the launch's end, in a launch; in a build, while anything
  that can see it is built (a top-level one for the whole build, one
  declared in a stage while that stage and the stages built `FROM` it are).
  It's one signal: every stage that can see it hears the same triggers, and
  isn't given a copy.
- **A signal with `PARAM`s is unarmed until something arms it** with its
  arguments: `RUN --monitor-process`, `START --monitor-process`,
  `START --ready-when`, or a code instruction run as a process. It's
  disarmed when that thing ends.
- **An `ON` with its watcher written in place** (`ON LOG "…" MATCHES "…"`)
  is an unnamed signal with no parameters, armed from its line. Its data
  still can't be read, as now.
- **`--monitor-process` takes only a signal with parameters**, as it gives a
  process to a signal that takes one; one with none is always armed, so
  giving it one is an error `lint` explains. (Today's spec allows a
  parameterless one.)
- **`--ready-when` given a signal with no parameters waits for its next
  trigger**, as it's armed already; given one with parameters, it arms it
  with the process until its first trigger, as now.
- **Two at once are two signals**, each named, each given to its own `RUN`
  or `START`.
- **A `SIGNAL` block's line stays `ON`**, a node of the signal context with
  no body, naming its watcher, so the same watcher is written the same way
  after either `ON`.
- **In a build, an `ON` may only trigger signals** (decision 13). Reacting to
  a signal by ending or failing a step is a `RUN` option instead (O15).
- **Gone**: "copies" of a signal, "each activation behaves as a copy of its
  own", `WHEN ACTIVE` and its hearing "every copy", and
  implementation-notes.md § "Signals share watchers".

### 7. Custom instructions that return a handle

A definition to reuse (a module's "busy" signal, a started server) is made
by a custom instruction that returns a handle, which the caller names with
`AS`:

```dockerfile
# Part of the wine module
REGISTER INSTRUCTION busy-signal
  PARAM idle-after --option --default=5
  RETURN SIGNAL
    PARAM process --kind=process
    ON WINE::CPU-IDLE process --for=${param.idle-after}
  END
END

REGISTER INSTRUCTION server
  START Resources/server/run --port=8123 --ready-when=server-up AS server
  RUN ./seed-database.sh
  RETURN --kind=process server
END
```

```dockerfile
WINE::BUSY-SIGNAL --idle-after=10 AS installer-busy
WINE::BUSY-SIGNAL AS patcher-busy
SERVER AS api
```

- **What it returns is worked out from its `RETURN`** (Callum, 2026-11-16,
  over a `RETURNS` node or a `--returns=` option): from the node it
  returns (`RETURN SIGNAL …` is a signal), the declaration it names
  (`RETURN server`), or the instruction it uses
  (`RETURN WINE::BUSY-SIGNAL …`, worked out first, as nothing recurses).
  It's known without running the Wrappfile (a code instruction's from
  its `signature` answer, O2), so `lint`, the plan, an
  editor and generated docs show it as if it were declared, and check its
  uses (a `--monitor-process` given a process is an error). A code
  instruction, having no body, gives it in its signature (O2).
- **`RETURN --kind=<kind>` may state it as well**, as `PARAM`'s and
  `FIELD`'s `--kind` may: if what's returned differs, it's an error at the
  `RETURN`, in the module, rather than at a use in someone else's
  Wrappfile. It's worth writing where the kind isn't on the line
  (`RETURN --kind=process server`,
  `RETURN --kind=signal WINE::BUSY-SIGNAL …`). `RETURN`'s own options come
  before the node it returns, which has options of its own.
- **`RETURN` gives the handle**, in two forms: `RETURN <handle>`, one the
  body made and named; or `RETURN <a node that makes one>`, with its name
  left out wherever [the naming rule](#5-naming-first-or-after-as) puts it
  (`RETURN SIGNAL …`, `RETURN START …`, `RETURN STORE --retention=cache`).
  Returning what another instruction returns composes:
  `RETURN WINE::BUSY-SIGNAL --idle-after=10`.
- **A returned handle's name in the body is the body's own**, lexically.
  Only the caller's `AS` name is declared in the using stage, so an
  instruction whose only declaration is what it returns can be used any
  number of times in one stage. What else its body declares keeps
  inherited scope, as the spec says now, so using it twice declares that
  twice, an error (Callum, 2026-11-16, keeping inherited scope: a build
  is a recipe whose order the writer follows).
- **`RETURN` is the last node of the body, or of each branch of a final
  `IF`**, so it's never an early exit; every path returns one handle, and
  every branch the same kind, checked whether it's taken or not.
- **Handles only, for now.** Returning a value is the question decision 1
  leaves open.

### 8. Terms

| Term | Replaces | Means |
| --- | --- | --- |
| **source** | — | Docker's meaning only: what `ADD` reads from, a mount's `source=` |
| **location** | the review's `--kind=source` | text naming somewhere to read from: a path of the Mac's, `stage://…`, a scheme's path, a URL |
| **watchable** | the ui plan's *watcher*, `REGISTER WATCHER` | a kind of thing that can be watched (`LOG`, `PROCESS`, `UI::CLICK`), registered with `REGISTER WATCHABLE <keyword>`; its handler is what wrappa runs to make a watcher work. Replaces the ui plan's question 9 decision |
| **watcher** | the spec's *source*, in signals | a watchable written with its arguments (`LOG "${…}" MATCHES "…"`), after an `ON` or a `SIGNAL`'s `ON` |
| **signal** | — | a watcher, named or written in place, with any parameters; one thing, armed or unarmed |
| **armed**, **unarmed** | *active*, *activation* | able to be triggered, from its declaration (no parameters) or from when something **arms** it until that thing ends and it's **disarmed** (with parameters); unable to be triggered otherwise |
| **trigger** | *firing*, *fire* | each time an armed signal's watcher finds something, an `ON`'s own watcher does, or `TRIGGER` names it; the verb is *trigger* too (Callum, 2026-11-16) |
| **handle**, its **name** | *reference* | a declared thing (a state, signal, process, store, lock, stage, mount), written by its name; a value is read with `${…}` (O3, Callum, 2026-11-16) |
| **followed** | the ui plan's *live* values | a value worked out again whenever what it reads changes |
| **node**, **context** | — | [Contexts and nodes](#3-contexts-and-nodes) |

### 9. No embedded scripting language

Set aside, kept as an idea in
[implementation-notes.md § "Launch logic in an embedded language"](../implementation-notes.md#launch-logic-in-an-embedded-language),
with JavaScriptCore as the candidate.

### 10. States: one handle, one value along the run order

*Callum, 2026-11-16, over each stage reading the value along its `FROM`
chain (inherited scope, as `ENV`), for the reason in decision 11.* A
change to the spec: today a `SET` "doesn't change the state for the stage it
came from, or for any other stage".

- **`STATE <name>` makes one state**, a handle, as `SIGNAL` makes one
  signal: followed by its name, bound by `--bind=`, passed on through
  `FROM` with everything else the stage declared, and returnable.
- **Which stages can name it is scoped**, as now: where it's declared, and
  the stages built from there (every stage, for a top-level one).
- **It has one value along the build's run order**, as a variable in a
  script does: a step reads what the last `SET` the build ran left it as,
  in whichever stage. (A caller follows signals, not states: decision
  13.)
- **The run order is fixed by the target** (states-and-signals.md §
  "Stages that set the same state"), so it's still known when planned and
  the same in every build of that target (decision 1). A step that reads
  it keys its layer by the value, so a stage built for two targets may
  build twice.
- **A stage that wants a value of its own declares a state of its own**
  (`STATE prefix-arch` in `STAGE prefix32`), which no sibling can name;
  one that wants its context's value reads a shared one. Which is meant is
  written down, not implied by where the stage sits.
- **Stages that set or read the same state, or arm, trigger or listen to
  the same signal, run one after another**, in the run order; building
  stages side by side for speed is only for those that share none (work
  item 3), so neither a step's values, an arming error, nor the order a
  caller sees triggers in depends on scheduling.
- **"A stage's copy of a state" leaves the spec**, along with "sibling
  stages each have their own value".

### 11. A build language first

*Callum, 2026-11-16.* Where what suits a build and what suits computing at
launch pull apart, the build wins.

- **A build is a fixed, ordered list of steps**, and someone writing one
  already thinks in the order they're carried out; the language should
  read that way, from simple Wrappfiles to very complex ones (decision 10).
- **Launch logic is second.** `LAUNCH` should cover the common cases, and
  some more complex ones, but past a point the right answer is a script
  the app launches, and the language needn't stretch to avoid it
  (decision 9).

### 12. The top level, and what needs a tree

*Callum, 2026-11-16.* Closes O19. "Tree" is the spec's word already: the
files a stage builds, which becomes the app.

- **What runs a process or changes the tree needs a tree**: the steps
  (`ADD`, `RUN`, `EDIT`), and `START`, `STOP`, `WAIT`, `MOUNT` and
  `UNMOUNT`. Where there's no tree, they're skipped.
- **Everything else takes effect, in the run order**: declarations, `SET`,
  `IF`, `USE`, `REGISTER`. An `ON` is allowed and listens; its body is held
  to the same rule, which a build's `ON` (`TRIGGER` only) already meets.
- **Declarations follow the run order too**, as `ENV` does: something is
  usable from the line that declares it, at the top level as in a stage.
- **With `--target`, the top level runs first, without a tree**, so every
  top-level declaration and `SET` is in place before the first stage runs,
  as Docker's `ARG`s before the first `FROM` are.
- **Its `APP`s and `LAUNCH`es are run and kept, not applied** (Callum,
  2026-11-16): they're combined as the spec combines them now (for each
  `APP` value the last wins, so `APP --a=1 --b=1` then `APP --b=2 --c=2`
  keeps `a=1`, `b=2`, `c=2`; the last `LAUNCH` wins), and every stage
  starts from them, its own `APP`s and `LAUNCH`es winning over them, as
  it starts with the top level's declarations. A module's top-level `APP`s
  and `LAUNCH`es are its own default build's, and never the importer's.
- **Without one, the top level is one stage, from an empty tree**, as now.
  A stage it needs runs at the step that needs it and sees the top level as
  it stands there: what's declared or set below isn't there yet, and
  reading something declared below is an error `lint` reports, whether
  or not a target is given, as the same Wrappfile can be built either way
  (as O20).
- **A module's top level runs once, without a tree**, the first time the
  build reaches a `USE` of it, so a second `USE` doesn't set its states
  again. Its declarations and `SET`s take effect; its steps never run.
- **Spec changes**: "every stage starts with the whole top level … as the
  values stand at the top level's end" (blocks-and-scope.md), and "a
  module's top-level steps never run when it's imported", which stays true
  but gains that its `SET`s apply (modules/overview.md).

### 13. A build reports by triggering signals

*Callum, 2026-11-16, over states set by a build's `ON`s, which made what a
step reads depend on when a log line or a file appeared.*

- **In a build, an `ON`'s body may only trigger signals** (`TRIGGER <signal>`,
  its data as options). It can't `SET`, so nothing a step reads depends on
  a trigger's timing. Its body may hold `IF`s around its `TRIGGER`s, and
  nothing else; `--when=` and `--latest` stay. At launch, an `ON`'s body
  is as now.
- **`TRIGGER` may also be written between steps in a build**
  (`TRIGGER phase --name=installing`).
- **A caller follows a build's signals, not its states**: `--events`, the
  Swift API, and "Following a build" in states-and-signals.md report
  triggers and their data. A progress bar keeps the last trigger's data.
- **So a build's states are plain variables**, always known when planned;
  the rule making a state an `ON` sets unknown when planned applies only at
  launch. Decision 10 stands on decision 11's grounds.
- **A build's `ON` listens from its line to the end of its stage, in the
  run order**, as decision 6 has a parameterless signal armed, and hears
  whatever happens in that time, in any stage, as the run order fixes
  what that is.
- **An `ON` may listen for a state changing** (`ON STATE CHANGE <state>`,
  O22), triggering a signal; in a build its body runs at the `SET`,
  before the next line, so it reads the value that `SET` gave, so a Wrappfile
  publishes the states it wants followed. A `SET` is where the run order
  puts it, so that trigger is the same in every build of the target.
- **Every signal has a watcher.** One triggered only by `TRIGGER` has a watcher
  saying so (its name, O21); `TRIGGER` given any other signal is an error.
- **Triggers that follow the run order are replayed from a restored layer**
  (a `TRIGGER` between steps, one from a state changing), as state changes
  are now. Triggers that follow a process (a log, a file) aren't, as a
  restored layer never ran it.
- **Second Chance's `EMIT --on=<signal>` comes close**, and was dropped
  because its events were strings; a trigger's data has structure, so its
  deviation row is rewritten. It isn't named `EMIT`, as Second Chance's
  hands over a string rather than triggering a declared signal (principle 1);
  `TRIGGER` is the general word for a signal happening (Callum,
  2026-11-16, over `TRIGGER`, `EMIT`, `RAISE`, `NOTIFY`, `POST` and `SEND`).

## Open

### From the review, not yet decided

| # | Question | Review |
| --- | --- | --- |
| ~~O1~~ | **One line grammar**: every line a node, `keyword item* [= expression] [AS name] [body]`, the parser knowing only whether a line opens a body and whether its rest is raw; `=` and `AS` the only reserved infix words; respellings it brings (`ON LOG … --matches=`) | Closed (Callum, 2026-11-16): adopted, the review's grammar (`item := option \| word`, `word` made of literal, quoted and `${…}` pieces). Connecting words stay where they read naturally (`FROM`, `MATCHES`, `STATE CHANGE`, `MANUAL TRIGGER`), as words the signature expects; `ON LOG … MATCHES …` isn't respelled. The review's `literal` in `word` was never defined, and clashes with P5's (an expression's text, number, `true`, `false`, `null`): it's renamed `bare` and defined by overview.md's existing word rules (see "The line grammar's words" below). **What a signature tells the parser** (review, 2026-11-16): whether the line opens a body, in each context it's used in (`ON` has one in a stage or a launch, none as a `SIGNAL`'s watcher); which form a dual-form instruction's line is (`SIGNAL x ON …`, `LAUNCH <program>`, `REGISTER … <path>`); what its rest is after the keyword's words, *words*, an *expression* (the conditions of `IF`, `ELSE IF`, `WHILE`, `UNTIL`, a `FOR`'s list, so `IF {a: 1} HAS "a"` parses and a bracket may continue onto the next line) or *raw* (a `RUN`'s or `START`'s command); and its closing lines other than `END` (`ELSE`, `ELSE IF`, `UNTIL`) |
| ~~O2~~ | **Signatures for every instruction** | Closed (Callum, 2026-11-16). **The language's keywords** (blocks, declarations, control flow, `USE`, `REGISTER`, `RETURN`): declared as data, in the planner. **Instructions that do work**, core ones included (`ADD`, `RUN`, `EDIT`, as agreed in implementation-notes.md, and `START`, `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`, `TRIGGER`, `APP`): code instructions, run in-process, so `StepContext` grows to cover processes and mounts. **A block custom instruction's**: from its `PARAM`s and body. **A code instruction's**: asked of the program, its single source, with a new protocol action `signature` (no inputs, `lint`'s sandbox; `WrappaExtensionKit` answers it from the instruction's declarations), the answer cached against the executable's checksum; with no answer (missing, or built for another Mac), `fmt` falls back to indentation and says so, and `lint` reports the uses unchecked rather than wrong. Reference pages generated from signatures |
| ~~O3~~ | **Names are references, `${…}` is a value**, the slot deciding how a word is read; with it `ON STATE CHANGE <state>` (O22), and a process filter as a bare name or `--named=` | Closed (Callum, 2026-11-16): adopted everywhere, with `ON SIGNAL <name>` kept so `ON` is always followed by a keyword. The term is *handle*, written by its *name*; *reference* isn't used, and the schema keyword is `wrappa:handle`. **A `PARAM` of a handle's kind is a handle in the body, under its name**: written bare in a handle slot (`ON WINE::CPU-IDLE process`, `ON PROCESS installer --end`), its fields read as `${param.installer.output}` |
| ~~O4~~ | **Expressions in `${…}`** | Closed (Callum, 2026-11-16), as the open decisions (`.local/reviews/2026-11-16-open-language-decisions.md`, local-only) recommends, but for case. `${…}` is left out wherever a whole expression is expected (after `=`; the conditions of `IF`, `ELSE IF`, `WHILE`, `UNTIL`; a `FOR`'s list) and needed inside a word. **Operators are case-insensitive, upper case by convention** (`AND`, `OR`, `NOT`, `IN`, `HAS`), as keywords are; `true`, `false` and `null` are values, not operators, and stay as JSON writes them. `==` compares, `=` only assigns. Subtraction needs spaces; `+` adds numbers or joins text or lists, never mixing them; comparison is by value; no functions yet |
| ~~O5~~ | **Values and types** | Closed (Callum, 2026-11-16), as the open decisions (`.local/reviews/2026-11-16-open-language-decisions.md`, local-only) recommends, but for 5c's `--kind`, which is checked against the value rather than only widening it. **Values are JSON**; handles aren't values; text with a meaning is checked where it's given; a regex group is text unless its `FIELD` says otherwise. **`--kind` stays.** **A `STATE` or `CONST` with no `--kind` takes its value's kind; with one, the value must match it**, an error naming both otherwise (`null` has no kind of its own, so needs `--kind`). **`REGISTER KIND`** is specified in this plan, for the wine plan. **A word that's exactly one `${…}` keeps its value's kind**; a word with anything else in it is text, and a list or object in it is an error. **An object's inferred kind is exactly its fields** (`SET window = {widht: 900, …}` is an error); `--kind=object` widens it |
| ~~O6~~ | **A step's outcome as a value** | Closed (Callum, 2026-11-16): **`TRY … ELSE … END`**, a general way to handle a failure, as the language now computes (over an option putting the outcome in a state, and `IF RUN …`). **At launch only**: in a build, a failure steering what runs next is the build feeding planning (decision 1), and `--fail-when`/`--done-when` cover ending a step. **`ELSE` reads the failure as `${error.…}`**, readable only there: `step` (the line that failed), `exit-code` (a command's), `message` (wrappa's description). **`ELSE` may be left out**, ignoring a failure. **`BREAK` in a `TRY` leaves the loop around it**. **`ELSE IF` after a `TRY` is an error**: an `IF` is written inside the `ELSE` |
| ~~O7~~ | **A syntax version line** | Closed (Callum, 2026-11-16): **none.** Docker still recommends `# syntax=`, but it exists to fetch a newer parser than the one installed, which wrappa never does; Compose made its `version:` obsolete, validating against its latest schema, as a format that only grows has nothing for a number to choose. So after the first release the syntax only grows (new instructions, options, operators; never a changed meaning), and a file using something newer than the wrappa reading it is an error naming what's unknown and, where wrappa can tell, the version that added it. If a breaking change is ever unavoidable, a version line comes then, a file without one being the version before it. **A new core instruction may share a Wrappfile's own instruction's name** (Callum, 2026-11-16, over the file's taking priority, or a prefix for custom names): the file then fails, with an error saying the name is now a core instruction's, and is fixed by renaming its own |
| ~~O8~~ | **A value read from a file**, while building or at launch | Closed (Callum, 2026-11-16): **not included, for now**, neither while building nor at launch. While building it would be Nix's import from derivation, a build feeding planning (What others did (`.local/reviews/2026-11-16-language-review.md`, local-only)); at launch nothing yet needs it. It can come back as a feature of its own when a Wrappfile does. states-and-signals.md's "Not decided yet" entry becomes a line saying it's left out |

### The line grammar's words

O1's grammar, with `word` written out from overview.md's "Syntax" as it
stands, nothing changed:

```text
word    := piece+                 (pieces touch: no space between them)
piece   := bare | quoted | value
bare    := ( any character but space, tab, newline, `"` or `$` | "$$" )+
quoted  := `"` ( any character but `"` or `$` | `""` | "$$" | value )* `"`
value   := "${" expression "}"    (the expression runs to its matching `}`,
                                   so its own quotes don't end a quoted word)
option  := "--" name [ "=" ( word | list | object ) ]
```

- A word starting with `#`, outside quotes, starts a comment instead.
- A lone `\` ending a line continues it; `\` is special nowhere else.
- `=` alone is the grammar's; inside a word it's ordinary
  (`--mount=type=bind,…`).
- **An option's value starting with `[` or `{` is an expression running
  to its matching bracket** (Callum, 2026-11-16, review), by the same
  bracket rule as after `=`: `--buttons=["Try Again", "Quit"]` is a list
  of two.
- **A value after `=`** (Callum, 2026-11-16):
  - **It's an expression**, not words, running to the end of the line,
    or to an `AS <name>` or a comment. So a line's options come before
    its `=`: `STATE foo --kept = {bar: 4}`.
  - **Objects and lists** extend JSON, so any JSON parses:

    ```text
    object := "{" [ entry ( "," entry )* [","] ] "}"
    entry  := ( name | quoted ) ":" expression
    list   := "[" [ expression ( "," expression )* [","] ] "]"
    ```

    A bare key is a key by where it is, so `{bar: state.x}` reads
    `state.x` into the key `bar`.
  - **An expression continues onto the next line while a bracket is
    open**, with no `\`.
  - **`=` needs a space on each side**: `STATE foo={bar: 4}` is one word.
    `lint` explains it where a declaration's name has an `=` in it, and
    `fmt` doesn't guess.
- **A `$` followed by anything but `{` or `$` is an error** (Callum,
  2026-11-16), outside a raw command (a `RUN`'s, a `START`'s), which is
  the shell's: it's
  almost always `${…}` meant, and allowing it later breaks nothing, where
  forbidding it later would. The message suggests `${…}` or `$$`.
- **After a raw command, `AS <name>` ends it**, as now for `START`; since
  `AS` is case-insensitive and optional there (O10), `lint` warns about a
  lower-case `as` ending one (`START say Save as draft`), in case it's the
  command's own word (review, 2026-11-16).

### Raised since

| # | Question | Leaning |
| --- | --- | --- |
| ~~O9~~ | ***node* as the generic word**, or *element* for every line | Closed: *node*, keeping *element* for the ui plan's (Callum, 2026-11-16) |
| ~~O10~~ | **`AS` optional on `START` and `MOUNT`**, as the naming rule's test says: an unnamed process or mount lasts until its stage's end | Closed: optional; an unnamed process or mount lasts until its stage's end (Callum, 2026-11-16) |
| ~~O11~~ | **A returned store's identity**: a store is identified by its name, so the caller's `AS` name becomes the store, owned by the caller's app | Closed: the caller's `AS` name becomes the store, owned by the caller's app (Callum, 2026-11-16) |
| ~~O12~~ | **A code instruction returning a handle**: `describe` answers `"returns": <step index>` | Closed: `describe` answers `"returns": <step index>` (Callum, 2026-11-16) |
| ~~O13~~ | ~~`RETURNS` beside `RETURN`~~ | Closed: no `RETURNS` (decision 7) |
| ~~O14~~ | **Loops** | Closed (Callum, 2026-11-16), as the open decisions recommend: `REPEAT … UNTIL <condition>`, `UNTIL` being `REPEAT`'s closing line (a signature may name a closing line other than `END`); `WHILE <condition> … END`; `BREAK`; `FOR <name> IN <list> … END`, anywhere, over a list known where it's reached. Its name is read as `${const.<name>}`, ending at its `END`, a clash with an outer `CONST` an error. A `FOR` among a window's elements follows its list (decision 2), settled with the ui plan. **A `FOR` body may not declare anything** (an error), as a declaration there would be made again on each pass (Callum, 2026-11-16, keeping inherited scope over a body's own) |
| ~~O15~~ | **A signal ending a step**: `RUN --fail-when=<signal>` (ends the process and fails the step, naming the trigger), `RUN --done-when=<signal>` (ends it and lets the step succeed: an installer that's finished but won't exit), and `START --fail-when`; arming as `--ready-when` does. A narrower, signal-based form of Second Chance's `--done`, which its deviation row lists as dropped. Covers wine R4 and "An `ON` that changes how a step runs" in states-and-signals.md's "Not decided yet" | Closed: as stated (Callum, 2026-11-16) |
| ~~O16~~ | **A watchdog**: failing on the *absence* of triggers ("the folder hasn't grown for ten minutes", wine R3), which no signal can show | Closed (Callum, 2026-11-16): both, as they answer different things: a watchable that triggers on silence (`STALLED <path> --for=10m`, with `--fail-when`) for no progress, and `RUN --timeout=` for too long in all |
| ~~O17~~ | **An inline `ON` in a stage** (`ON LOG "setup.log" MATCHES "(\d+)%"`, triggering a progress signal), or a stage's `ON` naming a signal, as now | Closed: allowed (Callum, 2026-11-16) |
| ~~O18~~ | ~~Which value a step reads~~ | Closed: one value along the run order (decision 10) |
| ~~O19~~ | ~~Top-level `SET`s and stages~~ | Closed: the top level runs first without a tree, given a target (decision 12) |
| ~~O20~~ | **Which tree a top-level watcher watches** when the top level has none (with `--target`) | Closed (Callum, 2026-11-16): none. A signal with no parameters declared at the top level, so armed there, whose watcher reads the tree (a `FILE` path) is an error, whether or not a target is given, as the same Wrappfile can be built either way. One with parameters is armed by a step in a stage, and watches that stage's tree |
| ~~O21~~ | **A signal triggered by hand**: its watcher's name, and how it declares its data | Closed (Callum, 2026-11-16): `ON MANUAL TRIGGER`, as *trigger* is the general word and this one is by hand; its data is declared by `FIELD`s in its `SIGNAL` block, in the schema language. A `MANUAL TRIGGER` signal with `PARAM`s is an error, as nothing would arm it |
| ~~O22~~ | **The state-change watchable**, spelled `ON STATE CHANGE <state>` (over the review's `ON CHANGED <state>`) | Closed (Callum, 2026-11-16): it hands its body no data; the body reads `${state.<name>}`, the value where the body is reached, and not the previous one. At launch, an `ON` whose body sets the state it listens to is allowed, and loops if written to: no `lint` error, and an `ON` hears its own body's changes. A guard that stops a launch when a loop looks endless (many triggers with nothing else happening) may come later |
| ~~O23~~ | **The condition form of `ON`** (`ON ${state.copied} = ${state.total}`, triggering when the condition becomes true), which has no keyword (O3) and uses `=` (O4) | Closed (Callum, 2026-11-16, review): **`ON CONDITION <expression>`**, triggering each time the expression becomes true, as now (`ON CONDITION state.copied == state.total`) |

### Decided while applying it

*Callum, 2026-11-16*, from the writers' open points and the review of the
updated spec.

| # | Question | Decided |
| --- | --- | --- |
| A1 | A bare word in a slot whose kind isn't text (`--port=8123`) | Read as JSON, an error if it doesn't parse as that kind, as `--input` reads its text |
| A2 | Bool options | Bare is `true`, absent `false`; `--name=<expression>` allowed |
| A3 | A `FIELD` with no `--kind` | Text, as a regex group is |
| A4 | A `STATE` with neither a value nor `--kind` | An error |
| A5 | An inferred list's kind | A list of its items' kind; an empty list, or mixed items, needs `--kind` |
| A6 | `null` | Admitted by a declared kind only when the declaration's value or default is `null` |
| A7 | `--for=10m`, `--timeout=2h` | A `duration` kind: a number and `s`, `m` or `h` |
| A8 | `ON CONDITION` in a build | Triggers at the `SET` that makes it true, and is replayed from a restored layer |
| A9 | A top-level `ON` with a target | Listens for the whole build |
| A10 | An `ON` in an `ON`'s body | Not allowed, as before |
| A11 | Declaring in a `REPEAT` or `WHILE` body | Not allowed, as in a `FOR`; a `TRY` body may |
| A12 | Where a code instruction may be used, in its `signature` | `build` and/or `launch`, as the kit's `usableIn`; wrappa expands them to contexts |
| A13 | A warning when stages run one after another because they share a state or signal | Dropped: never decided, and it fires on correct Wrappfiles |
| A14 | A third party's code instruction's steps | Any instruction that does work (`ADD` to `APP`), so one can return a process or mount |
| A15 | A literal `$` in a regex or a command runner's `--to` | `$$`, as everywhere |
| A16 | `AS` after a raw command | As decided (case-insensitive; the command ends at its last unquoted `AS <name>`; quote `"as"` to keep the word), stated plainly in syntax.md with `START say Save as draft` |
| A17 | A quoted word in a slot that isn't text (`--port="8123"`) | Bare too: quotes are only word syntax, and the slot decides how it's read |
| A18 | A word in an `any` slot | JSON if it parses as JSON, otherwise text |
| A19 | Arguments | The same as options: the slot decides |
| A20 | A bool option's `--default` | Allowed (`true` or `false`); absent means the default, or `false` |
| A21 | A duration's format | Docker's, which is Go's: decimals and compound forms (`1.5h`, `1h30m`) |
| A22 | JSON Schema type lists | Only to add `"null"` to a kind |
| A23 | Declaring in a `TRY`'s `ELSE` | Allowed, as in its body: each runs at most once |

## The work

Spec only: nothing is implemented. Each step is its own change, in this
order, each leaving the docs consistent.

1. **When a value is known, power by it, and contexts** (decisions 1 to 3):
   new sections, few changes to behaviour. They settle the ui plan's
   `REPEAT` and an `IF` among elements.

   **A doc on the execution model** (Callum, 2026-11-16):
   `docs/execution-model.md`, how a Wrappfile is run, from parsing to
   launch, in sections:
   - **The phases**, `lint`, `plan`, `build` and `launch` (the extension
     protocol's names), side by side: what each runs, what it may read and
     do, and what a caller follows of it. The key difference: **planning
     and building are deterministic**, as far as wrappa can make them (the
     same inputs and target give the same plan, the same steps in the same
     order, the same values read), **and a launch isn't** (it follows the
     person, the clock, processes).
   - **When a value is known** (decision 2).
   - **What may be computed when** (decision 1).

   It links out to building/planning.md, building/layers.md and
   app-runtime.md for the detail; decisions 10 to 13 are written against
   it. (Callum, 2026-11-16: one doc, named for more than the phases, over
   a `phases.md` and a `charter.md`.)
2. **A glossary** (Callum, 2026-11-16): `docs/glossary.md`, every term and
   concept the spec gives a meaning of its own, as the spec now stands
   (no record of earlier words: it's a draft, kept current).
   - **It starts with a summary table**: each term, its **area** (the
     Wrappfile language, building, launching, extensions, modules, the
     CLI, the Swift API) and a line saying what it means.
   - **Then a section for each term**, saying as much as it needs, for the
     rest of the spec to link to.
   - **A doc links a term to its section where it first uses it.** That's
     a repo-wide convention, so AGENTS.md says so.
   - The overview's "Terms" moves there, the overview linking to it;
     decision 8's and decision 12's terms are added. First after step 1, so
     each later step adds its terms there.
3. **Terms, naming, signals and states** (decisions 5, 6, 8, 10, 12 and 13): the
   renames below, the naming rule written down, one signal armed or not,
   one state with one value along the run order. Say plainly that a build's run
   order is fixed by its target, so whatever a step reads is the same in
   every build of that target (Callum, 2026-11-16: the spec reads as if it
   might depend on chance); and that wrappa may build stages side by side
   for speed only where that can't change anything a step reads or a caller
   follows.
4. **Returning handles** (decision 7).
5. **The line grammar and the name/value rule** (O1, O3, O7), once decided.
6. **Expressions and types** (decision 4, O4, O5).
7. **Signatures** (O2).
8. **The ui and wine plans rebased** ([Effect on other plans](#effect-on-other-plans)).

### Where it lands in `docs/`

| Doc | Change |
| --- | --- |
| `docs/execution-model.md` (new) | The phases and which are deterministic, when a value is known (decision 2), what may be computed when (decision 1) (step 1) |
| `docs/glossary.md` (new) | A summary table, then a section per term (step 2) |
| `docs/wrappfile/overview.md` | "Terms" replaced by a link to the glossary; the syntax only growing after the first release, and the error for something newer (O7); the naming rule, `AS`'s case; its "Syntax" section grows into the line grammar, or moves to a new `syntax.md` (O1); its page table gains `types.md` (and `syntax.md`, if made) |
| `docs/modules/overview.md` | A module's top level runs once, without a tree (decision 12) |
| `docs/wrappfile/blocks-and-scope.md` | The top level with and without a tree (decision 12); contexts replace "what can be written where" and the nesting table; a returned handle's lexical name; a `FOR`'s name, ending at its `END` (O14) |
| `docs/wrappfile/value-expressions.md` | A link to the execution model for when a value is known; expressions (O4); the `error.` namespace (O6); a `FOR`'s name as `const.` (O14); a trigger's data |
| `docs/wrappfile/types.md` (new) | The schema language and value model (decision 4, O5) |
| `docs/wrappfile/instructions.md` | `PARAM` moved out of the instructions to the signature context; `RETURN` (and `--kind`), `FIELD`, `REGISTER KIND`; loops (O14); `TRY … ELSE` and `${error.…}` (O6); `TRIGGER`; `ON`, `SIGNAL`, `RUN`, `START` for armed and watcher, `WHEN ACTIVE` gone, `--monitor-process` only for a signal with parameters (decision 6); `START`/`MOUNT`'s `AS` (O10) |
| `docs/wrappfile/states-and-signals.md` | "Not decided yet": a value read from a file left out (O8), and the entries now decided (`EMIT`/reporting every `SET`, decision 13; "An `ON` that changes how a step runs", O15; kinds a module declares, O5) removed; source → watcher, activation → arming, copies gone, `ON` only listens and when a signal is armed (decision 6); one state with one value along the run order, the run order fixed by the target (decision 10); a build's `ON` triggers signals only, `TRIGGER`, and a caller following signals rather than states (decision 13); "Known when planning" pointing at decision 2 |
| `docs/wrappfile/input.md` | `INPUT --kind` in the schema language |
| `docs/extensions/extension-points.md`, `executable-handlers.md`, `extension-protocol.md` | `WATCHABLE` (with the ui plan), the `signature` action (O2) and its schemas, `"returns"`, armed; "a state an `ON` sets" (protocol line 508, executable-handlers line 426) now a launch's only |
| `docs/implementation-notes.md` | "Code instructions": `START` to `APP` join `ADD`, `RUN` and `EDIT`, and signatures come from `signature` (O2); "Signals share watchers" removed; the parser and planner pipeline (review § P9 (`.local/reviews/2026-11-16-language-review.md`, local-only)) as an idea |
| `docs/cli.md` | `--events` reports signals' triggers, not states' changes (decision 13); `lint`'s list: `WHEN ACTIVE` and "only `SET`s" gone, new checks (a `-` without spaces, `=` without spaces, a lone `$`, a lower-case `as` after a raw command, declared below, a declaration in a `FOR` body, `ELSE IF` after `TRY`) |
| `docs/second-chance.md` | A deviation row for each change from Second Chance's language, the `WATCH` row's wording, and the `EMIT` row (decision 13) |
| `docs/building/planning.md` | The states listed for a caller, and "a state an `ON` sets" (lines 5, 32–36): a caller follows signals (decision 13) |
| `docs/building/layers.md` | What's replayed from a restored layer: triggers that follow the run order, not state changes (decision 13) |
| `docs/wrappfile/processes-and-mounts.md` | `AS` optional (O10); `--fail-when`, `--done-when` (O15); `--timeout`, `STALLED` (O16) |
| `docs/wrappfile/stores.md` | A returned store (O11) |
| `docs/app-runtime.md` | Loops (O14) and `TRY … ELSE` (O6) in a launch |
| `AGENTS.md` | A row for each new doc; linking a term to the glossary where a doc first uses it |

### Renames in the spec

| From | To | Where |
| --- | --- | --- |
| a signal's *source*, "a source written in place" | *watcher* | states-and-signals.md, instructions.md (`ON`, `SIGNAL`), extension-protocol.md |
| *activate*, *activation*, *active* | *arm*, *arming*, *armed* (and *disarmed*, *unarmed*) | states-and-signals.md ("Activating a signal", its table), instructions.md (`ON`, `RUN`, `START`, `SIGNAL`), executable-handlers.md |
| `WHEN ACTIVE` | — (`ON` only listens) | instructions.md, states-and-signals.md, second-chance.md |
| a stage's "own copy" of a state; a `SET` not reaching other stages | one state, one value along the run order | blocks-and-scope.md ("Inherited scope", "In a `REGISTER` block", the top level's example), states-and-signals.md ("States", "Stages that set the same state") |
| *fire*, *fires*, *firing* (a signal) | *trigger*, *triggers*, *trigger* (the noun as well) | states-and-signals.md, instructions.md, blocks-and-scope.md, value-expressions.md, app-runtime.md, second-chance.md, implementation-notes.md |
| a signal's "copies" | — (one signal, armed or not) | states-and-signals.md, implementation-notes.md |
| `--kind=flag` | `--kind=bool`, given bare | instructions.md (`PARAM`), examples |
| `ON <signal>` | `ON SIGNAL <signal>` (O3) | instructions.md, states-and-signals.md, examples |
| `ON ${state.<name>} CHANGED` | `ON STATE CHANGE <name>` (O22) | instructions.md, states-and-signals.md |
| `ON <condition>` | `ON CONDITION <expression>` (O23) | instructions.md, states-and-signals.md |
| `PROCESS ${process.x} END`, `PROCESS ${param.x} END` | `PROCESS x --end` (O3); `PROCESS --named="…"` for any process by name | states-and-signals.md, instructions.md |
| a condition's `=`; `${…}` around a condition | `==`; written bare where a whole expression is expected (O4), still in `${…}` in an option's value (`--when=${…}`), a word | instructions.md (`IF`, `ON … --when=`), examples everywhere |
| a value's text (`"true"`, quoted numbers) | JSON values (O5) | value-expressions.md, instructions.md, examples |

## Effect on other plans

The ui plan was rebased onto these, and the spec as it stands, on
2026-11-16; the wine plan hasn't been yet.

*[Post-implementation edit, 2026-11-21, Claude for Callum: links to the ui and wine plans, and to the removed "Signals share watchers" note, became plain text, as those plans are local until they're implemented.]*

| Plan | Item | Becomes |
| --- | --- | --- |
| ui | C1, a body of elements | A context an extension adds, its schema in the signature (O2), not asked of the handler by `fmt` |
| ui | C3, `WATCHER` | `WATCHABLE`; "a watch" (a live activation) becomes an armed signal; question 9's decision updated |
| ui | C3, `ON SIGNAL <name>` | Kept |
| ui | C6, `AND`/`OR`/`NOT` | Expressions (O4) |
| ui | Question 4, a live `IF` | Kept, by decision 2 |
| ui | Question 6, reusing elements | A custom instruction whose body is elements (decision 3) |
| ui | Question 14, loops | Decision 1, with O6 and O14 |
| ui | "Live" values | *Followed* |
| ui | A signal *firing* | *Triggered* (decision 13) |
| ui | `UI::WINDOW <name>`, `UI::MENU <name>` | Unchanged: named first |
| ui | A picker's `OPTION` | `CHOICE` (decision 3), as *option* means `--name` |
| ui | `STATE … = … --kept` | `STATE … --kept = …`: options come before `=` |
| ui | `--buttons=["…"]` | Unchanged: a list value, by the bracket rule ("The line grammar's words") |
| wine | `ON BUILD END`, `ON LAUNCH START`/`END` | Contexts (decision 3) |
| wine | `wine::session`, kinds a module declares | `REGISTER KIND` (O5) |
| wine | A `busy` signal for every Wine step | `WINE::BUSY-SIGNAL … AS <name>` (decisions 6, 7) |
| wine | R3, a watchdog; R4, ending an installer that won't exit | O16; O15 |
| ui | `ON SIGNAL … WHEN ACTIVE` | `ON SIGNAL …` (decision 6) |
| ui | `ON ${state.…} CHANGED`, conditions "staying as they are" | `ON STATE CHANGE` (O22); conditions as expressions (O4) |
| ui | The protocol's `fire` message | `trigger` (decision 13) |

## Checklist

- [ ] Each step of [the work](#the-work) done, with `docs/` consistent after
      it ([AGENTS.md § "Maintenance"](../../AGENTS.md#maintenance)).
- [ ] A row in [AGENTS.md](../../AGENTS.md)'s table for each new doc.
- [ ] A deviation row in [second-chance.md](../second-chance.md)
      for each change from Second Chance's language, with who decided it.
- [ ] Tests: none yet, as nothing is implemented. The implementation plans
      that follow cite these docs' requirements in their tests.
- [ ] This plan moved to `docs/historical-plans/` once done.
