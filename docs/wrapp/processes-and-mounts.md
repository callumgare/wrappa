# Processes and mounts

A `RUN`'s [process](../glossary.md#process) lives only for its step.
Something that should outlive a step, such as a server that many steps use,
is started with
[`START`](instructions/start.md) and ended with [`STOP`](instructions/stop.md)
or [`WAIT`](instructions/wait.md). Something a process should reach for a
while, such as a store or a file of the Mac's, is placed in the
[tree](../glossary.md#tree) with [`MOUNT`](instructions/mount.md) and removed
with
[`UNMOUNT`](instructions/unmount.md).

```wrapp
USE wine      # its command runner runs `wine C:\…` (unquoted, the shell would take the `\`)
MOUNT bind --source=assets/setup.iss --target=setup.iss AS answers
START wineserver --foreground --persistent AS wineserver
RUN wine C:\setup\setup.exe /s      # reads the answers mounted at setup.iss
UNMOUNT answers
RUN wine C:\setup\patch.exe /s
STOP wineserver
```

- **They're pairs of [statements](../glossary.md#statement), not blocks.**
  This is the escape hatch for what a line of `RUN`s can't do, so it's the
  most flexible shape. A process can be stopped in one branch of an `IF`
  and later in another, and two lifetimes can overlap without one being inside the other, as the mount and
  the server's above do. A block would fix each lifetime to its lines.
- **`AS` names one, and is optional.** A named process or mount is a
  [handle](../glossary.md#handle), ended by its name (`STOP wineserver`,
  `UNMOUNT answers`). An unnamed one lasts until its stage's end
  ([What ends them](#what-ends-them)):

  ```wrapp
  USE wine
  START wineserver --foreground --persistent
  RUN wine C:\setup\setup.exe /s
  # the server is stopped at the stage's end
  ```

- **`RUN --mount` is the one-step form**: a `MOUNT` before the step and an
  `UNMOUNT` after it, written in one
  ([RUN](instructions/run.md)).
- **A mount's type is wrappa's or a module's**: `store`, `bind` and
  `fetch`, or one a module registers, such as the wine module's drives
  ([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](../extensions/extension-points.md#register-mount-type)).
  A module's type that replaces its target is the one mount whose target
  may exist, which wrappa sets aside while it's in place.
- **They need a tree**, and are skipped where there's none
  ([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).
- **What's alive while a step runs can be reached by it**: a started
  process's server socket, a mount's files
  ([MOUNT](instructions/mount.md) says which mounts a
  sandbox allows).
- **A process is watched through signals**: `--monitor-process` and
  `--ready-when` arm a signal with it
  ([states-and-signals.md § "Watching a process"](states-and-signals.md#watching-a-process)),
  and `--fail-when` and `--done-when` end it when one triggers
  ([Ending a process early](#ending-a-process-early)).

## Known when planning

What's alive at each line of a build is known when planning, as every `IF`
in a build is decided then
([execution-model.md § "When a value is known"](../execution-model.md#when-a-value-is-known)).
So the plan shows, for every step, the processes and mounts alive beside it
(in JSON, the step's `alive`,
[formats/plan.md § "A step's run"](../formats/plan.md#a-steps-run)),
and a `STOP`, `WAIT` or `UNMOUNT` of one not alive there (never started or
mounted, or already stopped, waited for or unmounted) fails the plan.

## Layers

A `RUN`'s mounts in its `WITH` are its own, as a `--mount` is, so a layer is
kept after it.

- **No layer is kept while a process is alive or a mount is in place.** A
  running server may hold changes it hasn't written yet (Wine's registry),
  and a mount's target isn't part of the tree. So everything from a `START`
  to its `STOP` or `WAIT`, or a `MOUNT` to its `UNMOUNT`, is in one layer,
  kept at the first point after where nothing is alive
  ([building/what-builds-keep.md](../building/what-builds-keep.md#layers)). A `.wap` file that wants a
  layer between stops and starts again, which says plainly what it costs.
- **A step's key includes what's alive beside it**, as planned: each
  started process's command and options, and each mount. `RUN wine a.exe`
  with a server started and without one are different steps.

## What ends them

- **What's still alive at the end of a stage is stopped or unmounted** by
  wrappa, newest first. That's where an unnamed one is meant to end; for a
  named one, lint warns, as each should end where its author means. A
  process can't outlive its stage: a stage built `FROM` it starts
  from its layers, and a layer never has one alive.
- **A store a mount links to stays locked while a process started beside
  the mount is alive.** The process's sandbox lets it write the store for
  as long as it runs. So an `UNMOUNT` removes the link at once, but the
  store's lock is let go only when the last such process ends (its `STOP`
  or `WAIT`, or its stage's end), as it's still using the store
  ([stores.md § "How a lock is held"](stores.md#how-a-lock-is-held)).
- **A failed step, or a cancelled build**, stops everything alive, newest
  first, each as its command runner says, so nothing is left running.
- **A process that ends by itself before a `WAIT` or `STOP`** isn't an error
  when it happens, though the build reports how it ended then
  ([formats/events.md § "The builder's events"](../formats/events.md)).
  Its `WAIT` fails as the process did, and its `STOP` doesn't.

## Ending a process early

A signal, or a time limit, can end a process before it ends by itself, for
a program that's finished but won't exit, or one that's stopped making
progress. An `ON` in the statement's `WITH` ends it on something it does or
that happens beside it, with [`STOP`](instructions/stop.md) or
[`FAIL`](instructions/fail.md):

```wrapp
RUN --timeout=2h
  ./install-data.sh
WITH
  ON OUTPUT CONTAINS "Installation complete" THEN STOP      # it never exits by itself
  ON STALLED "Resources/games" --for=10m THEN FAIL "The installer is stuck"
END
```

- **A `STOP` lets the statement succeed, and a `FAIL` fails it**, whatever
  step is running then, for a started process. The first to come decides
  ([states-and-signals.md § "Events of a statement's own"](states-and-signals.md#events-of-a-statements-own)).
- **The process is ended as a [`STOP <name>`](instructions/stop.md) ends one.**
  In a build a `RUN`'s, and what it started, gets `SIGTERM`, then `SIGKILL`
  ten seconds later.
- **`RUN --fail-when=<signal>`** ends the process when the signal triggers,
  and fails the step, naming the trigger.
- **`RUN --done-when=<signal>`** ends it and lets the step succeed: an
  installer that has finished but never exits.
- **`START --fail-when=<signal>`** ends a started process when the signal
  triggers, and fails, naming the trigger, whatever step is running then,
  or none (a trigger its watchers' last read finds as its stage's end stops
  it). Once the process has ended, its signal no longer fails anything.
- **A signal found in a `RUN`'s last read**, after its process has exited
  ([states-and-signals.md § "Watching a process"](states-and-signals.md#watching-a-process)),
  ends the step as one found before would: `--fail-when`'s fails it, and
  `--done-when`'s lets it succeed, whatever its exit status.
- **Each arms its signal as `--ready-when` does**: one with parameters is
  armed with the process, and one without is armed already, so its next
  trigger is waited for
  ([states-and-signals.md § "Arming a signal"](states-and-signals.md#arming-a-signal)).
- **`STALLED <path> --for=<duration>`** is a watcher that triggers when the
  folder's size hasn't changed for that long, a
  [duration](types.md#text-with-a-meaning) such as `10m`, so `--fail-when`
  given a signal watching it fails a step that's stopped making progress.
  Where progress shows in several ways (a log, a folder growing), `QUIET`
  over the signals watching each does the same
  ([states-and-signals.md § "`QUIET`: nothing for a while"](states-and-signals.md#quiet-nothing-for-a-while)).
- **`RUN --timeout=<duration>`** ends the process and fails the step once
  it has run that long in all, progress or not, a duration such as `2h`.
  It's the command's alone ([A `RUN`'s processes](#a-runs-processes)).

```wrapp
STAGE game FROM wine::macfixes-11.23-build4
  WINE::PREFIX --create
  SIGNAL install-stalled ON STALLED "SharedSupport/wine-prefix/drive_c/Program Files" --for=10m
  SIGNAL install-finished
    PARAM installer --kind=process
    ON LOG "${param.installer.output}" CONTAINS "Installation complete"
  END
  RUN --fail-when=install-stalled --done-when=install-finished --timeout=2h wine setup.exe
END
```

## A `RUN`'s processes

In a build, a `RUN` is contained: when its command exits, wrappa waits up to ten
seconds for the rest of what it started to end, then stops what's left, with
`SIGTERM`, then `SIGKILL` ten seconds later, as a `STOP` does. That wait
is part of the step, which isn't over, nor its time counted, until what it
started is, but it isn't counted against `--timeout`, which is the
command's own. A program a `RUN` starts
that belongs to a started process instead (Wine's own services, started by
a Wine program but serving the server) is left: the command runner's work
names it, and it's stopped with that process
([extensions/protocol/needs.md § "`belongs-to`"](../extensions/protocol/needs.md#belongs-to-a-started-processs-programs)).

- **In a build, wrappa finds all of it.** What a step starts stays in its
  sandbox ([isolation.md § "RUN's sandbox"](../isolation.md#runs-sandbox))
  whatever it does to leave its session, and the sandbox is how wrappa
  finds it. Its `SIGKILL` can't be outrun by one starting another as it's
  sent: each is stopped first, then all are killed. One that still won't
  end (stuck in the kernel, which no signal ends) is reported as a
  [warning](../formats/events.md) naming it, and
  doesn't fail the step, as its command succeeded and nothing in the
  `.wap` file could have made it end.
- **In a build, it's stopped even if wrappa isn't there to stop it.** When the
  process running wrappa ends mid-build without cancelling it (killed, crashed,
  the CLI's second Ctrl-C), what the build's steps started is stopped as a
  `STOP` stops it, and the disk images the build attached are detached, within
  seconds. If that can't happen then either, the next `Wrappa.init` over the
  same caches does it, before it removes the build's folders
  ([swift-api.md § "Staging"](../swift-api.md#staging)).
- **In a launch, finding it is best effort**, as a launch is unsandboxed: a program
  that detaches itself fully (leaves its session, closes its files and
  clears its environment) may be missed and left running. And what's left
  isn't stopped after ten seconds, but waited for
  ([In a `LAUNCH` block](#in-a-launch-block)).

## In a `LAUNCH` block

The same instructions, but a mount is only of a module's type usable at
launch, whose target is outside the app, as a launch changes nothing in
the signed app
([LAUNCH § "The block form"](instructions/launch.md#the-block-form)).
A Wine prefix's links to stores, made in its attached image, are one.

```wrapp
LAUNCH
  START 'C:\Program Files (x86)\Steam\steam.exe' -silent AS steam
  RUN wine 'C:\Program Files (x86)\Steam\steamapps\common\OpenTTD\openttd.exe'
  STOP steam
END
```

- **What's alive at a line is known only as the launch runs**, as an `IF`
  there is decided then. A `STOP` or a `WAIT` of a process never started, or
  already stopped or waited for, does nothing. A `WAIT` of one that has ended by
  itself returns at once, and fails if the process did
  ([WAIT](instructions/wait.md)).
- **A started process's output is kept** in the launch's session folder,
  as `${process.<name>.stdout}`, `stderr` and `output`, and written to the
  launch's log as well
  ([states-and-signals.md § "Watching a process"](states-and-signals.md#watching-a-process)).
- **A `RUN` ends when its command and everything it started have ended**,
  unlike a build's: nothing is stopped ten seconds after the command exits.
  At launch, a program often starts the real one and exits (a game's own
  launcher, a script that leaves the game running in the background,
  Steam's stub), and stopping what it left would end the game. So the step
  waits for it, and the launch's next step starts only once it has gone.
  - **Its exit status is its command's**: a command that exits 0 and leaves
    the game running succeeds once the game ends, and one that fails is a
    failed step once what it started has ended too.
  - **What a `RUN` leaves running by accident is waited for too.** A
    process meant to run beside the steps after it is started with
    [`START`](instructions/start.md) instead, and one that belongs to a
    started process (a command runner's `belongs-to`) is left to it, as in
    a build.
  - **A step ended early is ended whole**: its `--timeout`, counted
    against its command alone as in a build, a `--fail-when` or a
    `--done-when` ends its command and what the command started, with
    `SIGTERM`, then `SIGKILL` ten seconds later.
  - **The one program of a one-program `LAUNCH` is the same**: the launch
    ends when it and everything it started have ended
    ([app-runtime.md § "The launch's processes"](../app-runtime.md#the-launchs-processes)).
- **What's alive when the launch ends is stopped or removed**, newest
  first, each ended before the next is stopped: when its last step ends,
  and when a step fails, as a build's failed step stops what's alive
  ([What ends them](#what-ends-them)). An unnamed process or mount lasts
  until then. An `ON` body still running at the launch's end is left to
  finish first, its signals still working for it (`--ready-when`,
  `--done-when`), and the triggers still waiting are dropped. When the
  launch failed, the steps running (the main one and the body's) are
  ended whole first, and the body's next step doesn't run.
  - **When the person quits**, every process of the launch is sent the
    quit's signal at once, and what's left is killed ten seconds later
    ([app-runtime.md § "Quitting"](../app-runtime.md#quitting)), as a
    quit at log out can't wait for each in turn. What's alive is then
    removed from the table newest first, and its mounts removed.

## Command runners

A command runner that takes a `START`'s command runs it as it would a
`RUN`'s, one of its steps marked as the process, and can also say
([extensions/executable-handlers.md § "As a process"](../extensions/executable-handlers.md#as-a-process)):

- **when it's ready**, used when `--ready-when` isn't given (Wine: the
  server answers);
- **how to stop it gracefully**, which every `STOP`, and every stop wrappa
  makes, asks for first; wrappa ends what's left only if it fails;
- **what the steps beside it need to reach it**: a runner is told what's
  alive when it's asked about a command, so for a Wine program run while a
  Wine server is alive it allows the server's socket.

A `RUN` a runner handles keeps its `--timeout`: it covers all of the
runner's steps, or its work, at build and at launch, and what's still
running when it's reached is ended as a `RUN`'s command is, failing the
step: `SIGTERM`, then `SIGKILL` ten seconds
later. What its work handed to a started process (`belongs-to`) is never
sent either: it's left to that process.
