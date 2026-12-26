# `WITH`: what's attached to one use of an instruction

Status: implemented 2026-12-27. Decided with Callum, 2026-12-26 ([Decided](#decided)).
It was a plan of its own, implemented before the ui module's, which relies on it for its
controls' events.

It uses today's names. `STATE` and `START` are to become `VAR` and `SPAWN`
(a plan of its own).

## Summary

An instruction can take a second part, opened by `WITH`, holding what's
attached to that one use of it, for as long as it lasts:

```wrapp
RUN --timeout=30m
  wine 'C:\setup\setup.exe' /S
WITH
  MOUNT wine::drive --letter=d --cdrom --source=${input.disc}
  ON OUTPUT MATCHES "Copying (?<done>\d+) of (?<total>\d+)"
    TRIGGER progress --done=${event.done} --total=${event.total}
  END
  ON WINE::CPU-IDLE 1m THEN FAIL "The installer is waiting for an answer"
END
```

It replaces `RUN` and `START`'s signal options and `--mount`, and with them the
only reason a signal has parameters or is armed by a step.

## Why

- **Watching a process takes three statements and a name today**, in an order
  that matters: a `SIGNAL` with a `PARAM`, an `ON SIGNAL` above the `RUN`, and
  `--monitor-process` on it. The guide has a section on the common mistake
  ([stop-a-hanging-installer.md](../guide/how-to/stop-a-hanging-installer.md)).
- **Similar things are written four ways**: `--fail-when` and its kin, a code
  instruction's own signals, `--mount`, and, as the ui module was planned,
  `ON UI::CLICK <window>.<id>`.
- **`--mount` packs several named settings into one word**, the only option
  that does, so it needs a second form, an object, for a value with a comma.

## The syntax

### Two parts

`WITH` divides a block in two, as `ELSE` divides an `IF`'s and a `TRY`'s, and
`END` closes it. Where it's written depends on the instruction's line:

| The line | The block | Such as |
| --- | --- | --- |
| **ends in a raw command** (`RUN`, `START`) | The line holds only options and `AS`. The command goes in the first part, and `WITH` is on a line of its own. | `RUN` … `WITH` … `END` |
| **is words** (a code instruction, a control) | `WITH` ends the line, and there's no first part. | `BUTTON "Remove" WITH` … `END` |

- **A raw command's line is never searched for `WITH`**, so no command can be
  mistaken for one, and nothing needs quoting. That's why the command moves.
- **`RUN` and `START` with no command on the line open a block**, as `LAUNCH`
  with no program does.
- **`WITH` may be left out**, for a command of several lines with nothing
  attached (Callum, 2026-12-26):

  ```wrapp
  RUN
    echo foo
    echo bar
  END
  ```

- **`START`'s `AS <name>` goes on the first line** in this form:

  ```wrapp
  START AS server
    Resources/server/run --port=8123
  WITH
    ON OUTPUT CONTAINS "Listening on" THEN READY
    ON OUTPUT CONTAINS "address already in use" THEN FAIL "Port 8123 is taken"
  END
  ```

- **An instruction whose block is its whole point** (`UI::WINDOW`, `PICKER`)
  has no `WITH`: its events are among what it holds.
- **The one-line forms stay**, for a `RUN` or `START` with nothing attached.

### The command as a block

- **It's raw text to a line holding only `WITH` or `END`**, its shared indent
  taken off. `${…}` is read as in a one-line command.
- **Its lines reach the shell as lines**, so it needs no `\`, and may hold a
  comment or a heredoc. A heredoc can't use `WITH` or `END` as its marker.
- **It stops at the first line that fails** (`sh -e`), or only the last line's
  result would count.
- **A command runner is asked about the whole text**, as about a one-line
  command. A later line that a runner would have taken is an error saying to
  give it a `RUN` of its own, so `wine` on a third line never reaches the shell
  as an unknown program.
- **The signature says what a first part holds**: `statements` or `text`. Any
  other instruction could ask for `text` (a long paragraph in a window's
  `TEXT`); none does in this plan.

### `ON … THEN`, and `${event.…}`

Both work on every `ON`, not only in a `WITH`:

- **`ON <event> THEN <statement>`** is an `ON` with one statement in its body
  and no `END`. The statement may not open a block of its own.
- **`${event.<field>}`** is the data of the trigger being handled, in any `ON`'s
  body. In an `ON` inside another's body it's the inner one's. An `ON` with its
  watcher written in place can read its data at last, which it can't today.
- **A regex group's text is read by the slot it's given to**, as a written word
  is, so `--done=${event.done}` is a number where a number is taken. A `SET`'s
  slot is its state's kind, field by field for an object, so
  `SET copy = {done: event.done}` is a number too when `copy.done` is one. Text
  that doesn't fit is an error. Anywhere else in an expression it stays text, so
  `event.done + 1` is an error.

## What a `WITH` holds

Each instruction's signature says what its `WITH` takes, as a body context
([blocks-and-scope.md § "Body contexts"](../wrapp/blocks-and-scope.md#body-contexts)).
There are three sorts of thing:

| | `RUN` | `START` | A code instruction | A ui control |
| --- | --- | --- | --- | --- |
| **Events** | `OUTPUT`, `EXIT`, `WINDOW` | the same | those it declares | `CLICK`, `CHANGE`, … |
| **Its own commands** | `STOP`, `FAIL` | `STOP`, `FAIL`, `READY` | `STOP`, `FAIL`, when it runs a process | none |
| **What lasts as long as it does** | `MOUNT` | none, as today | none, as today | none |

- **`ON OUTPUT MATCHES "<regex>"` or `CONTAINS "<text>"`** watches what the
  process writes, as `LOG` does a file. `--stdout` or `--stderr` narrows it.
- **`ON EXIT`** gives `${event.code}`. **`ON WINDOW`** is `PROCESS --window`.
- **Any other watcher may be used too** (`STALLED`, `FILE`, `SIGNAL`,
  `WINE::CPU-IDLE`). It watches from just before the process starts until the
  statement ends, and one that needs a process is given this one.
- **`ON QUIET --for=10m`**, naming no signals, means none of the other events
  in this `WITH` has triggered for that long.
- **`STOP`** ends the process and the step succeeds, as `--done-when` does.
  **`FAIL ["<why>"]`** ends it and the step fails, as `--fail-when` does, and
  its reason is in the error and `${error.message}`. **`READY`** lets what
  follows a `START` go on, as `--ready-when` does. `STOP <name>` is unchanged.
- **A `START` waits when its `WITH` holds a `READY`**, inside an `IF` included.
  Without one, a runner says when it's ready, and otherwise it's ready once
  started, as today.
- **A command runner's `RUN` works the same**: the `WITH` applies to the
  process the runner says it started, as the options do today.

### What a build's `ON` may do

In a build, an `ON` may report, or act on the statement it's in, and nothing
else: `TRIGGER`, that statement's own commands, and `IF`s around them. That's
no more than `--done-when` and `--fail-when` allow. In a launch, it holds any
launch step.

### Mounts

`MOUNT` takes its type as an argument and its settings as options, in a `WITH`
and on its own:

```wrapp
MOUNT fetch --url=https://cdn.openttd.org/… --sha256=928f… --target=opengfx.zip
MOUNT store --source=downloads --target=downloads/ --rebuild-on-contents-change=false
MOUNT wine::registry --source=store://settings/registry.reg --owns="HKCU\Software\Game"
```

- **The settings are those each type has now**, renamed nowhere. A bare one is
  `true`, one given twice is a list, and a value may be a list or an object, as
  for any option. So the `type=…,…` word and the object form both go.
- **In a `WITH`, a mount lasts for the statement**, placed before the process
  starts and removed after, whatever happens, as `RUN --mount`'s is. It takes
  no `AS`, as nothing can `UNMOUNT` it.

## What it replaces

| Goes | In its place |
| --- | --- |
| `--monitor-process=<signal>` | `ON OUTPUT …`, `ON EXIT` |
| `--fail-when=<signal>` | `ON … THEN FAIL` |
| `--done-when=<signal>` | `ON … THEN STOP` |
| `--ready-when=<signal>` | `ON … THEN READY` |
| `RUN --mount=…` | `MOUNT …` in the `WITH` |
| a mount as a `type=…` word, or as an object | `MOUNT <type> --<setting>=…` |
| `PARAM` in a `SIGNAL` | nothing needs it |
| `WINE::BUSY-SIGNAL` | `ON WINE::CPU-IDLE <duration>` |
| a code instruction's own signals (`steam::download`) | its events, in its use's `WITH` |
| `${signal.<name>.<field>}` | `${event.<field>}` |

**"Armed" mostly leaves the language.** Every signal left listens for as long
as it's in scope. `not-a-process-signal`, `armed-twice` and
`manual-trigger-with-params` go, as nothing can cause them.

**What stays**: `SIGNAL`, for a report triggered by hand and for naming a
watcher several `ON`s share; `ON` outside any `WITH`, for what isn't about one
statement; `TRY`, which is about what runs next; and options that are one word
known before the statement starts (`--network`, `--uses`, `--timeout`).

**Several statements report to one signal by triggering it** (Callum,
2026-12-26), two processes running at once included:

```wrapp
SIGNAL installed ON MANUAL TRIGGER

RUN
  wine setup.exe
WITH
  ON OUTPUT CONTAINS "Installation complete" THEN TRIGGER installed
END
```

## How it runs

- **Commands act as the trigger comes, ahead of any queue.** The launcher
  already does this for the options: `deliver` in
  `Sources/WrappaLaunch/LaunchSession+Signals.swift` ends the step before it
  queues a body. An `ON` holding only a command of its statement's, with `IF`s
  around it, keeps that path.
- **Each `WITH` has a queue of its own** for the rest. A launch has one queue
  for every `ON` body today. A button's steps would hold it while their `RUN`
  waited for its own `ON`s, which could then never run. In its own queue, a
  statement's triggers are still handled one at a time, in order.
- **An `ON`'s body may hold a statement with a `WITH`**. The rule that it never
  holds an `ON` becomes: never one that outlives the body.
- **A statement ends once its own queue is empty**, as a step now waits for its
  signals' `ON`s.
- **In a step's key**: the command, its mounts, and each `ON` holding a `STOP`,
  `FAIL` or `READY`. An `ON` that only reports isn't, so rewording a progress
  message never runs an installer again. Today the option naming the signal is
  in the key, as part of the step's text.

## Contracts it changes

- **`wrappa-plan/1`**: a `RUN`, `START` or use has a `with`, holding its `ON`s
  and mounts; `MOUNT`'s settings are options; a launch's `signals` lose their
  parameters.
- **`wrappa-events/1`**: a mount in a `WITH` is reported as `--mount`'s is. A
  `FAIL`'s reason is in the step's failure.
- **`launch.json`**: as the plan, with its format's major raised.
- **The extension protocol**: a signature gains `with`, listing its events with
  their data's schemas. `describe` no longer answers `signals`, and the
  `trigger` request names an event of the use. A watchable's `watch` is
  unchanged: it's still sent a `process` when it has one.
- **Check ids**: the three above go. New ones cover a command or event used
  outside the `WITH` that has it, `${event.…}` outside an `ON`, `WITH` on an
  instruction that takes none, and a later line a runner would have taken.

wrappa isn't released, so nothing reads the old forms, and no error for them is
kept beyond `unknown-option`.

## Implementation

In order. Each milestone leaves every check passing, with its tests and the
docs of its contracts in the same commits.

1. **`ON … THEN` and `${event.…}`**, on today's `ON`s. Useful alone.
2. **`MOUNT` with options**, `RUN --mount` still there and taking the old word.
3. **Blocks in two parts**: the parser, `fmt`, the highlighter and the grammar
   read a raw first part and `WITH`. `RUN` and `START` take a command as a
   block. Nothing can go in a `WITH` yet.
4. **`WITH` on `RUN` and `START`**: events, commands and mounts, in the
   planner, builder and launcher, with a queue for each.
5. **Code instructions' events**: the signature's `with`, the protocol, the
   Swift extension kit, and `WINE::CPU-IDLE` in place of `WINE::BUSY-SIGNAL`.
6. **The old forms removed**: the options, `--mount`, `SIGNAL`'s `PARAM`s, and
   the arming code. Every fixture, example and guide page moved over.

**Size**: around 50 files under `Sources/` and 130 fixture files mention the
signal options or arming, and there are about 190 mounts in `.wap` files. Those
are counts from `grep`, so rough.

### Tests

- **Parser and `fmt`**: a one-line `RUN`, and a block one with and without
  `WITH`; a command holding the
  words `WITH` and `END`; a heredoc; a missing `END`; formatting twice changes
  nothing.
- **Build**: each event and command; `FAIL`'s reason in the failure; an `ON`
  that only reports leaving the key alone, and one with a `STOP` changing it; a
  mount removed after a `STOP` and after a `FAIL`.
- **Launch**: the same, and a `RUN` with `ON … THEN STOP` inside an `ON`'s body
  ending, which is the deadlock above; two started processes triggering one
  signal; quitting while a `WITH`'s body runs.
- **The runner**: a `wine` command's `WITH`, as a block and on a later line.
- **Protocol**: a use's events checked against its signature's schemas.

### Docs

`run.md`, `start.md`, `mount.md`, `on.md`, `signal.md`, `param.md`,
`states-and-signals.md` (Arming a signal, Watching a process, and A code
instruction's signals mostly go), `processes-and-mounts.md`, `syntax.md`,
`blocks-and-scope.md`, `value-expressions.md`, `check-ids.md`, `glossary.md`
(*armed*), the plan, events and protocol pages, `extension-points.md`,
`executable-handlers.md`, the wine module's pages, and the guide's
show-progress, stop-a-hanging-installer, signals, faster-builds and
windows-installer pages.

## Decided

By Callum, 2026-12-26:

1. `RUN --mount` goes altogether, for `MOUNT` in a `WITH`.
2. A command written as a block stops at its first failing line. One that may
   fail is written `… || true`.
3. `${event.…}` replaces `${signal.<name>.…}`.
4. A regex group is read by the slot it's given to, as a written word is.
   Arithmetic on one (`event.done + 1`) is an error.
5. A signal's `PARAM`s go. Two `RUN`s watching for the same text each write the
   pattern.

## Later

- **`EDIT` with a block**, listing its changes with real values after `=`. Its
  one-line form is good for one or two, so there's no hurry:

  ```wrapp
  EDIT Resources/dosbox.conf --create WITH
    INI sdl.fullscreen = true
    INI dosbox.memsize = 16
  END
  ```

- **Events of a custom instruction's own**, and a custom instruction used
  inside a `WITH`. Nothing needs either yet.
- **`ADD` with events**, for a download's progress.

## Considered

- **For the opening word**: `HANDLING` (events only, where mounts belong too),
  `DO` (reads as steps), `WHERE` (reads as a condition), `DURING` and
  `MEANWHILE` (odd on a button).
- **For telling the block from the command**: a marker ending the command's
  line, whether a word or a symbol (`=>`, `(`), which is part of the raw text or
  looks like it; the block as a statement of its own beneath, which reads as
  unrelated to the `RUN`; an option or a word before the command. The command
  in a part of its own is Callum's.
