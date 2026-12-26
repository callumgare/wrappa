# States and signals

States and signals let a `.wap` file report its progress, and react to what
happens while it runs: a progress bar for a long installer, or a build that
fails at once when an installer is stuck, in place of waiting forever.

```wrapp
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
  [trigger](../glossary.md#trigger), which an [`ON`](instructions/on.md)
  listens for ([Signals](#signals)).

Whoever runs a build follows it through its signals' triggers ([Following a
build](#following-a-build)), and nothing a step reads depends on when a
signal triggers during a build, as a build's `ON` may only trigger signals
([Where `ON` can be written](#where-on-can-be-written)).

## States

A state is declared with [`STATE`](instructions/state.md), which makes one
state, a [handle](../glossary.md#handle) written by its name
(`SET phase`, `ON STATE CHANGE phase`). Its value is read as
`${state.<name>}` ([value-expressions.md](value-expressions.md)), and changed
by [`SET`](instructions/set.md).

```wrapp
STATE phase = "starting"
SET phase = "installing"
RUN echo ${state.phase}      # "installing"
```

- **It has one value along the build's run order, and inherited scope**:
  what a step reads, and which stages can name it, are
  [`STATE`](instructions/state.md)'s rules.
- **A step reads a state's value when it's reached.** In a build that's
  where the run order reaches it, worked out when it's planned. In a
  [`LAUNCH` block](instructions/launch.md#the-block-form) it's when the app gets
  there.
- **A step that reads one keys its layer by the value**
  ([building/what-builds-keep.md](../building/what-builds-keep.md#layers)), so a stage built for two
  targets, which reach it with different values, may build twice.
- **A custom instruction can return one**, which the caller names with `AS`
  ([RETURN](instructions/return.md)).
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
  plan, before the step runs ([building/what-builds-keep.md](../building/what-builds-keep.md#layers)),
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
  ([formats/plan.md § "Its schema"](../formats/plan.md#its-schema)).
- **In a `LAUNCH` block, a `SET` in an `ON` body makes its state known only when
  reached**, from the `ON`'s line on, as when it runs and what it sets
  depend on what happens while the app runs. What reads it is left for the
  launch to work out.
- **A step in a `LAUNCH` block may read any state**: it has no key, and runs
  when the app does.

## Following a build

Whoever runs a build (the person running `wrappa build`, or a program using
the [Swift API](../swift-api.md)) can follow it as it runs, through its
events and its signals' triggers.

The builder reports what it's doing as it happens, in one stream with the
build's triggers: what `wrappa build --reporter json` prints and a caller
of the Swift API reads. Each trigger is a `signal-triggered` event, with
its data, the run it happened in, and what caused it (`by`): a `TRIGGER`,
an `ON` that heard another trigger or a state's change and the `TRIGGER`
in its body, a watcher, or a code instruction's handler. The events and their JSON are in
[formats/events.md § "The builder's events"](../formats/events.md).

### Its signals

- **A caller follows a build's signals, not its states**: each trigger is
  reported with its data ([A trigger's data](#a-triggers-data)). A progress
  bar keeps the last trigger's data. A `.wap` file publishes a state it wants
  followed with an `ON STATE CHANGE` that triggers a signal
  ([Where `ON` can be written](#where-on-can-be-written)).
- **Whoever runs a build can follow any signal in its plan**, by name. A
  signal in an `IF` branch not taken, or in a stage the target doesn't need,
  isn't in the plan, so a caller can check before the build starts that it
  has the signals it needs ([formats/plan.md](../formats/plan.md)).
  An `ON` with its watcher written in place is an unnamed signal, so it has
  no name to follow: it isn't in the plan, and its own triggers aren't
  reported, only the signals its body triggers.
- **A trigger that follows the run order is reported when the build reaches
  it**, before the line after it. A [`TRIGGER`](instructions/trigger.md) between
  steps is reported there. One from a state changing or a condition
  becoming true is reported at the `SET` that does it. One an
  `ON SIGNAL`'s body triggers on hearing a lasting trigger is reported
  right after the trigger it heard. It's *lasting*: when a layer is
  restored, the lasting triggers of the steps it covers are reported again,
  in order, from the plan being built, not from the layer, each marked
  `replayed`, as is what an `ON` triggers on hearing one. So a caller
  hears the same whether the build ran or was restored, and hears the data
  the `.wap` file gives in this build even when it has changed since the
  layer was made ([building/what-builds-keep.md](../building/what-builds-keep.md#layers)).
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
  [formats/plan.md](../formats/plan.md)). So a caller that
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

```wrapp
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

## Signals

To react to one `RUN`'s or `START`'s own process, write an `ON` in its `WITH`
([Events of a statement's own](#events-of-a-statements-own)): it needs no
signal.

A signal triggers each time its [watcher](../glossary.md#watcher) finds
something: a [watchable](../glossary.md#watchable), such as `LOG` or
`PROCESS`, written with its arguments. An [`ON`](instructions/on.md) runs its
body each time what it names triggers:

| `ON` … | Triggers when |
| --- | --- |
| `SIGNAL <signal>` | the named signal does, while it's armed: `ON SIGNAL copying`, its name written as a store's or a stage's is |
| `STATE CHANGE <state>` | the state's value changes: a `SET` to the value it already has isn't a change |
| `CONDITION <expression>` (`ON CONDITION state.copied == state.total`), as [`IF`](instructions/if.md) takes one | the expression becomes true |
| `LOG <path> MATCHES "<regex>"` or `CONTAINS "<text>"` | a line written to the file after the `ON` began listening has the text, or matches the regex |
| `FILE <path>` | the file appears |
| `GROWS <path>` | the folder's size changes |
| `STALLED <path> --for=<duration>` | the folder's size hasn't changed for that long, a [duration](types.md#text-with-a-meaning) (`--for=10m`) |
| `QUIET <signal>… --for=<duration>` | none of the named signals has triggered for that long ([`QUIET`](#quiet-nothing-for-a-while)) |
| `PROCESS <process> --start` | a matching process starts |
| `PROCESS <process> --end` | a matching process ends |
| `PROCESS <process> --window` | a matching process puts a window on screen |

A signal is declared with [`SIGNAL`](instructions/signal.md), which names a
watcher and gives its parameters and the fields of its data. Its watcher may
also be `MANUAL TRIGGER`: it triggers only when a
[`TRIGGER`](instructions/trigger.md) names the signal.

How an `ON` is written, how it names a process, its `--when` and `--latest`,
and the order `ON`s run in are on [ON](instructions/on.md)'s page.

**Good to know**

- **A build's `ON` may only trigger signals**, so nothing a build makes
  depends on when a signal triggers.
- Triggers queue, and each is handled by every `ON` listening to it, in the
  order they're written, before the next.
- wrappa looks at each watcher once a second, and never misses a `LOG` line.

<details>
<summary>Full rules: triggers without end, and how watchers are read</summary>

- **Triggers without end fail a build**: an `ON` that triggers a signal it hears,
  directly or through others, would trigger for ever. More than 50,000
  triggers that follow the run order fail the plan
  ([`too-many-steps`](../check-ids.md#too-many-steps)).
  More than 50,000 coming, one after another, from one trigger as a
  build runs (a moment, and what the `ON`s hearing it trigger, and what
  those trigger) fail the build, naming the signals, as a step failing
  does, whatever step is running then. A body that triggers its own signal
  only while an `IF` holds can stop, so neither is an error before it
  happens. **Neither limit applies to a launch**: an `ON STATE CHANGE` that
  sets its own state may loop there for as long as it's written to.

wrappa looks at each watcher once a second, and reads a `LOG` in order, so no
line is missed. A line ends at a line feed, a carriage return and a line
feed, or a carriage return alone, as a progress bar redraws its line with
one; a line longer than 1 MiB is read as lines of that length. A file that
starts with a UTF-16 byte order mark is read as UTF-16, as a Windows program
may write its log; any other as UTF-8. A watcher that can tell sooner may
trigger sooner: `PROCESS <process> --end` for a process wrappa started may
trigger as it ends.

</details>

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
  alive, at most**. Once it ends, however it ends (by itself, at its `STOP`
  or `WAIT`, at its stage's end), its watchers are read a last time and
  disarmed. From then on, its `--fail-when` doesn't fail the build. A `LOG` armed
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

- **A watcher's own fields have kinds of their own**. A `FILE`'s `path` is
  text, the path it watches as a plan writes a path (in the app, from its
  `Contents/`, as `Resources/done.flag`; outside it, in full). A `GROWS`'s
  `size` is an integer, the folder's size in bytes; a `PROCESS … --end`'s
  `code` an integer, its exit status. A `MATCHES`'s named group is its
  `FIELD`'s kind, or [text it found](#text-a-watcher-found).
- **A `TRIGGER`'s data holds every field**: one it doesn't give has its
  `FIELD`'s `--default`.
- **It's read as `${event.<field>}`, and only in an `ON`**: in its body, and
  in its `--when`. `event` is the trigger the `ON` is running for, whether
  the `ON` listens to a named signal or has its watcher written in place.
  Read anywhere else, it fails the plan, so a trigger's data is never stale
  or missing.
- **A custom instruction's block doesn't see it.** One used in an `ON`'s body
  is given what it needs as an argument or an option.
- **A field is checked when planning**: a regex is known by then, so an
  `${event.flie}` where the group is `file` fails the plan.
- **A field an optional group left out is `null`**, for a group with no
  `FIELD`.
- **An `ON`'s `TRIGGER` is checked as the build runs**, as it would be
  when planned: data that doesn't fit the signal's `FIELD`s, or a value
  that can't be worked out, fails the build, naming the line.
- **Data from several signals is brought together in states**, at launch:
  an `ON` for each sets a state, and another reads them.

```wrapp
ON SIGNAL copying THEN TRIGGER progress --done=${event.done} --total=${event.total}
```

#### Text a watcher found

A `MATCHES`'s named group with no `FIELD` is text, as nothing says what else
it is. That's every group of an `ON` with its watcher written in place.

- **Given to a slot that takes another kind, it's read as that kind**, as a
  word written there is ([types.md § "A value in a word"](types.md#a-value-in-a-word)),
  except that a number may have zeros or a `+` before it (`05` is 5), as a
  `FIELD` reads one.
  So `--done=${event.done}` is a number where the signal's `done` is one. A
  field of an object and an item of a list are read by their own kinds. Text
  that can't be read as the kind is an error when it's reached, naming the
  line.
- **On its own as a condition, it's read as `true` or `false`**, as in
  `--when=${event.ok}` or `IF event.ok`.
- **In an expression it's only text.** Arithmetic, `<` and its like, `AND`,
  `OR` and `NOT` on it fail the plan, as do `==`, `!=` and `+` with a value
  that isn't text, except `==` and `!=` with `null`. A signal whose `FIELD` gives the group a kind can be used
  in any of them.

```wrapp
ON LOG setup.log MATCHES "Copied (?<done>\d+)" THEN TRIGGER progress --done=${event.done}
```

### `QUIET`: nothing for a while

`QUIET <signal>… --for=<duration>` is one of wrappa's own watchables. It
triggers once that long, a [duration](types.md#text-with-a-meaning), passes
with no trigger of any of the signals it names: a step that has stopped
making progress, by whatever its signals say progress is.

```wrapp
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
- **In a `WITH`, it can name no signals** (`ON QUIET --for=10m`). It then
  listens to every other event of that `WITH`, and counts from the process's
  start ([Events of a statement's own](#events-of-a-statements-own)).
- **It's one watcher that reads several signals**, so a signal watching it
  still has one watcher ([SIGNAL](instructions/signal.md)).
- **`STALLED` stays as it is**, watching one folder's size; `QUIET` is for
  progress that other signals report.

### Events of a statement's own

An `ON` in a `RUN`'s or `START`'s `WITH`
([syntax.md § "`WITH`: what's attached to a statement"](syntax.md#with-whats-attached-to-a-statement))
hears what happens to that statement's process:

```wrapp
RUN
  ./install-data.sh
WITH
  ON OUTPUT --stderr CONTAINS "No space left" THEN FAIL "The disk is full"
  ON EXIT --when=${event.code == 3} THEN STOP     # 3: already installed
END
```

| `ON` … | Triggers when |
| --- | --- |
| `OUTPUT MATCHES "<regex>"` or `CONTAINS "<text>"` | a line the process writes has the text, or matches the regex, from its first line on. `--stdout` or `--stderr` keeps it to one of the two. A progress line redrawn with carriage returns is a line each time |
| `EXIT` | the process has ended, and all it wrote has been read. Its data is `code`, an integer: its exit status, or 128 plus the signal that ended it |
| `WINDOW` | the process first puts a window on screen: the statement's own, not one it starts, so a shell's last command is given with `exec` (`exec ./server`) |
| `QUIET --for=<duration>` | none of the `WITH`'s other events has triggered for that long, while the process runs |

Any other `ON` can be written there too: a named signal, a watcher such as
`FILE`, or a module's watcher, which is given this process when it takes one.

- **It listens while the process is alive**, and is armed before the process
  runs anything, so nothing it does is missed.
- **`QUIET` naming no signals listens to every other event of the `WITH`.**
  It counts from the process's start until the process ends, and leaves out
  another `QUIET` naming none. A `WITH` with no other event for it to listen
  to is an error (`wrong-argument-count`).
- **Its body may give the statement commands**: `STOP`, `FAIL` and, for a
  `START`, `READY`. In a build it may hold only those,
  [`TRIGGER`](instructions/trigger.md)s, and `IF`s around them. In a launch it may hold
  anything a launch's `ON` may
  ([Where `ON` can be written](#where-on-can-be-written)).
- **An `ON` holding only commands acts as the trigger comes**, `IF`s
  around them included, ahead of any body that's waiting or running.
- **The first `STOP` or `FAIL` decides how the statement ends.** Later ones
  do nothing. Lines are heard in the order they were written, on whichever
  stream, and all of them before the process's exit is. So a line that calls
  for one, found in the last read after the process has exited, decides
  whatever the exit status was.
- **They do nothing once something else is ending the process**: a
  `STOP <name>`, its stage's or launch's end, a `--timeout`. So
  `ON EXIT THEN FAIL` in a `START` fails for a server that ends by itself,
  never for one that's stopped.
- **Each `WITH`'s other bodies run one at a time**, in the order their
  triggers came, beside those of any other. A `RUN` ends only once its own are
  done, and, among a launch's main steps, once whatever they triggered in turn
  is done too. A `STOP <name>` or `WAIT <name>` among them waits the same way
  for a started process's.
- **In a launch, a step in an `ON`'s body can have a `WITH`** of its own.
- **An event in place has no name**, so whoever follows a build sees only the
  signals its body triggers ([Its signals](#its-signals)).

### A code instruction's signals

A [code instruction](../extensions/executable-handlers.md#code-instructions)
can report its own progress while its work runs (a download's bytes, a
file it's unpacking), with signals of its own, which it declares when it's
planned and triggers while its step runs.

```wrapp
USE ./modules/steam.wap
ON SIGNAL steam::download
  TRIGGER progress --done=${event.received} --total=${event.total}
END
STEAM::INSTALL --app=12345
```

- **Its `describe` answer, when it's planned, lists the signals it may
  trigger**, each with its data's schema, as a `FIELD` gives one
  ([extensions/protocol/actions.md § "The actions"](../extensions/protocol/actions.md#the-actions)).
  So they're in the build's plan, a caller can follow them, and each
  `${event.<field>}` read is checked when planning, as any signal's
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
  signal name nothing in any `.wap` file declares is held when it's read
  through a module that registers a code instruction (or, for a name
  alone, in a file that registers one itself). It's held until the stage's
  statements are planned, its `LAUNCH` block's included: an `ON SIGNAL`
  in a `LAUNCH` block may come above the use there that declares it, as at
  the top level. An `ON` in a build's `WITH` comes below the use, as its
  statement is planned where it's written. Once they're planned, `plan`
  fails at the read if no use declared it, and `lint`, where it can't plan,
  lists the read as unchecked rather than wrong.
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

```wrapp
SIGNAL copying
  PARAM installer --kind=process
  ON LOG "${param.installer.output}" MATCHES "Copying (?<done>\d+) of (?<total>\d+)"
  FIELD done --kind=number
  FIELD total --kind=number
END
ON SIGNAL copying
  TRIGGER progress --done=${event.done} --total=${event.total}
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
- **A step ends only once its signals' `ON`s are done**. After the process
  exits, wrappa reads each watcher a last time, so the output written just
  before it exited isn't missed. Then the step waits for every trigger of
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
  `SET` ([ON § "`ON BUILD END`"](instructions/on.md#on-build-end)).
- **In a stage, or at the top level, its body may only
  [`TRIGGER`](instructions/trigger.md) signals**, with `IF`s around its `TRIGGER`s,
  and nothing else; `--when=` and `--latest` work as anywhere. It can't
  `SET`, so nothing a step reads depends on when a trigger happens: this is
  how a build reports progress. Ending or failing a step on a signal is a
  `RUN` option instead
  ([processes-and-mounts.md § "Ending a process early"](processes-and-mounts.md#ending-a-process-early)).
  - **It listens from its line to the end of its stage, in the run order**,
    and hears whatever happens in that time, in any stage, as the run order
    fixes what that is ([The run order](../execution-model.md#the-run-order)). So no `ON` hears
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

    ```wrapp
    ON STATE CHANGE phase THEN TRIGGER phase-changed --name=${state.phase}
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
  ([LAUNCH § "The block form"](instructions/launch.md#the-block-form)). It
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
    (`ON SIGNAL`, `--monitor-process` and the like, `TRIGGER`). The build
    records its declaration with the launch
    ([formats/plan.md § "Its schema"](../formats/plan.md#its-schema),
    `launch.signals`). One with no parameters is armed afresh as the launch
    starts, and nothing the build triggered reaches it.
  - **`ON STATE CHANGE <state>`'s body** hands it no data: it reads
    `${state.<name>}`, the value where the body is reached, not the previous
    one. A body that sets the state it listens to is allowed, and loops if
    written to: there's no `lint` error, and an `ON` hears its own body's
    changes.
