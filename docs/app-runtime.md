# The app at runtime

What an [app](glossary.md#app) wrappa built does when someone opens it. It is what a Second
Chance wrapp does (`~/repos/second-chance/docs/wrapp-launch.md`), for the [launch](glossary.md#launch)
the core starts, and wrappa changes nothing of it except where
[Deviations from Second Chance](#deviations-from-second-chance) records a
decision to. The [`.wap` file](glossary.md#wap-file) [instructions](glossary.md#instruction) that configure it (`LAUNCH`, `APP`,
`STORE`) are specified in
[wrapp/instructions.md § "LAUNCH"](wrapp/instructions.md#launch), [§ "APP"](wrapp/instructions.md#app) and
[§ "Stores"](wrapp/stores.md).

A launch is a program the app carries (`LAUNCH MacOS/tool`), or a
`LAUNCH` [block](glossary.md#block)'s [steps](glossary.md#step), which may
start programs of their own and run
[code instructions](glossary.md#code-instruction). What Second Chance's
engines add at runtime (a Wine desktop, Steam, a save warning) is set aside
([second-chance-modules.md](second-chance-modules.md)); a
[module](glossary.md#module) may do such things again with wrappa's own tools.

## The person's files

An app keeps everything of the person's in one folder named by its bundle id,
as a Mac app does:

```text
~/Library/Application Support/<bundle id>/
  stores/<key>/      the app's kept stores: the program's saves, and the settings it keeps beside them
  locks/<key>        the lock files of the locks it shares by app (wrapp/stores.md § "How a lock is held")
  app-settings/    wrappa's own settings for the app
```

- **These are the app's own [stores](glossary.md#store)**, which its launch reads by their paths
  ([wrapp/stores.md § "At launch"](wrapp/stores.md#at-launch)).
  Its cache stores are in `~/Library/Caches/<bundle id>/stores/`, and the
  stores it shares with other apps by key are in wrappa's own folders
  ([wrapp/stores.md § "Where each lives"](wrapp/stores.md#where-each-lives)).
- **The app's bundle is never written to** by its launch: a program that
  writes its files beside itself, or to the folder it starts in, is started
  by a `LAUNCH` block from a store's folder
  ([wrapp/instructions.md § "LAUNCH"](wrapp/instructions.md#launch)).
- **`app-settings/` is made by the launcher at every launch**, empty if
  it isn't there, so an app whose launch reads no store still has it.
  Nothing goes in it yet. An app with
  [`APP --executable`](#another-executable) has no launcher, and its
  program owns its folders.

## Launching

The app's executable is wrappa's [launcher](glossary.md#launcher). It starts the program as its build
recorded it (`Contents/Resources/wrappa/launch.json`, from the `.wap` file's
`LAUNCH`es), recorded in the [plan](glossary.md#plan)'s JSON form
([building/planning.md § "The plan as JSON"](building/planning.md#the-plan-as-json)). For a launch of one program, a path in
the app or an absolute path on this Mac, it:

1. **Makes the launch's stores** and takes their [locks](glossary.md#lock)
   ([Before the first step](#before-the-first-step)), its Dock icon
   showing meanwhile ([The Dock](#the-dock)).
2. **Starts the program**: the file at its place under the app's `Contents/`,
   or at its absolute path, which the launcher first checks is on this Mac
   and can be run, failing the launch naming it if it isn't, with the launch's [arguments](glossary.md#argument). It starts in the
   app's `Contents/`, as a `LAUNCH` block's `RUN` does, so a relative path
   means the app wherever a launch is written, and with the launcher's own
   environment, plus `WRAPPA_LAUNCH` ([The launch's processes](#the-launchs-processes)).
   It mustn't write there: one that writes to the folder it
   starts in is started by a `LAUNCH` block from a store's folder instead.
   Its output goes to the launch's log ([Logs](#logs)). A program that isn't there, or can't
   be run, fails the launch.
3. **The program is the game's own [process](glossary.md#process).** The core shows no save warning.
4. **A launch that fails** (its program exiting non-zero or ended by a
   signal it wasn't sent by a quit, or the launcher failing before it, as
   below) gets the [error window](glossary.md#error-window), rather than
   the app vanishing ([The error window](#the-error-window)). One the
   person quit shows nothing, as they asked for it to go
   ([Quitting](#quitting)).
5. **Quitting the app** (Quit in its Dock menu, ⌘Q while the launcher is
   in front, or a SIGTERM, SIGINT or SIGHUP to
   the launcher) ends the program ([Quitting](#quitting)). That is a quit,
   not a failure, whatever signal the program got. Once the program is in
   front, ⌘Q is the program's own, and quitting it is the program ending.
6. **When the program has ended**, and everything it started with it
   ([The launch's processes](#the-launchs-processes)), the launcher exits,
   with the program's exit status (0 after a quit,
   [When a launch ends](#when-a-launch-ends)).

**A launch of steps.** A `LAUNCH` written as a block runs its steps in
order, each when the one before it ends, in place of starting one program
([wrapp/instructions.md § "The block form"](wrapp/instructions.md#the-block-form)).
The launch is all of them: the stores its steps read are made or checked
once, before the first, and their [locks](glossary.md#lock) held until the last ends
([Before the first step](#before-the-first-step)); quitting ends
the one running; a step that fails is a program that fails, unless it's in
a [`TRY`](wrapp/instructions.md#try), whose `ELSE` runs instead,
reading the failure as `${error.…}`; and the launch
ends when the last one ends. A code
instruction among them is run by the launcher
([extensions/executable-handlers.md § "In a launch"](extensions/executable-handlers.md#in-a-launch)).
Its [values](glossary.md#value) are [known when reached](glossary.md#known-when-reached), so a launch may compute and loop as a
build may not: `WHILE`, `REPEAT … UNTIL` and `BREAK`, a `FOR` over a list
known only when reached, and `SET` to any [expression](glossary.md#expression)
([execution-model.md § "What may be computed when"](execution-model.md#what-may-be-computed-when)).
It's still a launch, not a program: past a point, the right answer is a
script the app launches
([execution-model.md § "A build language first"](execution-model.md#a-build-language-first)).
Its `ON`s react while it runs, beside its steps, but don't keep it running: when it ends by
itself, an `ON` [body](glossary.md#body) that's running finishes and the
[triggers](glossary.md#trigger) still waiting are dropped; a quit gives a
body's running step ten seconds ([Quitting](#quitting)).
Its [states](glossary.md#state) and [signals](glossary.md#signal) are its own: nothing outside the app follows them
([wrapp/states-and-signals.md § "Where `ON` can be written"](wrapp/states-and-signals.md#where-on-can-be-written)).

None of these waits has a time limit. A launch that may still work is waited
for until it does, or until the person gives up. A wait ends early only when
what it waits on can no longer arrive.

### Before the first step

Before it starts the program, or a block's first step, the launcher:

- **Reads the launch**, failing it if `launch.json` can't be read, is of a
  format's major it doesn't know (naming it), or records no launch (an app
  built with `APP --executable` whose launcher was run anyway).
- **Removes what an earlier launch left**: the folders of the app's
  earlier [sessions](glossary.md#session) whose lock is free, as a launch
  that crashed couldn't remove its own
  ([wrapp/stores.md § "Where each lives"](wrapp/stores.md#where-each-lives)).
  Then it makes this launch's.
- **Makes `app-settings/`** if it isn't there
  ([The person's files](#the-persons-files)).
- **Makes or checks each store the launch reads, and takes their locks**,
  all of them, before anything starts
  ([wrapp/stores.md § "At launch"](wrapp/stores.md#at-launch)):
  each `launch.json` marks `launch: true`, whatever the launch's form, one
  program included, though a one-program `LAUNCH` the planner plans never
  reads one. A store declared otherwise than it was made fails the launch,
  naming the store's key and both declarations (what its `store.json`
  records, and what the launch declares).
  A lock another holds is waited for without end, the log naming the
  holder; nothing on screen says what it's waiting for, and Quit in the
  Dock menu ends the wait.
- **Puts back what a crashed launch set aside** in those stores: what a
  mount type's `set-aside` moved, recorded in the store's `set-asides/`,
  whose launch isn't still running
  ([extensions/extension-protocol.md § "`set-aside`: moving a target's contents aside"](extensions/extension-protocol.md#set-aside-moving-a-targets-contents-aside);
  clarified 2026-12-11).
- **Checks the programs the launch is sure to use**, for a block: each
  program a `RUN` or `START` uses (its first word and its `--uses`, as its
  statement's `programs` record them), and, for a script, the interpreter its
  first line names, read as the app is opened, a script in the app
  included, as its interpreter is the Mac's (`#!/usr/bin/env python3`
  looks for `python3`); each reached whatever happens, outside every `IF`,
  `TRY`, loop and `ON`. One that isn't on this Mac, or can't be run, fails
  the launch, naming it and the step that uses it, as the Mac that opens an app may not be the one
  that built it. A bare name is looked for on the launcher's own `PATH`.
  The others are checked as they're reached, failing that step as a program
  that can't be run does, so one in an `IF` that isn't taken never fails
  the launch, and one in a `TRY` can be handled (`${error.exit-code}` is
  `null`, as no command ran). So is a first word or `--uses` that reads a
  value known only when reached, which the launcher works out, and looks
  for, as it reaches the step. A program that an earlier step of the
  launch makes or installs is looked for before that step has run, so,
  reached whatever happens, it fails the launch: put the step that uses
  it in a `TRY` (or an `IF`), or name it by a value known only when
  reached (`RUN ${state.tool}`), and it's looked for as it's reached.

### The launch's processes

- **Each process the launch starts gets the launcher's environment plus
  one variable, `WRAPPA_LAUNCH`**, naming the launch and which of its
  steps started it, so the launcher can find what it started. Its value
  is wrappa's own, to be passed on and not read. A `RUN`'s command that
  sets it itself, as it can any variable, hides what it starts from the
  launcher.
- **A step, or the one program, ends when its command and everything it
  started have ended**: a game's own launcher that starts the game and
  exits, or a script that leaves the game running in the background, is
  waited out with the game. Nothing is stopped after ten seconds, as a
  build's `RUN`'s leftovers are; what's left running is stopped only when
  the launch ends, or the person quits
  ([wrapp/processes-and-mounts.md § "In a `LAUNCH` block"](wrapp/processes-and-mounts.md#in-a-launch-block)).
  Its exit status, and so whether it failed, is its command's.
- **What a step started is found as best the launcher can**, as a launch is
  unsandboxed: a program that leaves its session, closes its files and
  clears its environment may be missed, and left running when the launch
  ends
  ([wrapp/processes-and-mounts.md § "A `RUN`'s processes"](wrapp/processes-and-mounts.md#a-runs-processes)).

### The error window

- **The error window** is an alert shown when a launch fails. It
  says what happened: the program and its exit status or the signal that
  ended it, or the step that failed, by its keyword and its line, as
  `${error.step}` gives it (`RUN at app.wap:12 failed: its command
  exited with status 3`), with its message, or the
  launcher's own message (a launch it can't read, a store refused, a
  program missing). Its buttons are **Show Log**, which shows the
  launch's log in the Finder, and **Quit**. The launcher exits once it's
  dismissed, however it is. A quit never shows it
  ([Quitting](#quitting)).
- **Every failure shows it**: one in reading the launch, making its stores
  or checking its programs, as much as a step's or the program's. Nothing
  fails with the app just vanishing.
- **It's the launcher's only window.** What a launch waits for (a lock, or
  a core module's wait on the person, such as [Rosetta](modules/rosetta.md)
  being installed) is written to the log ([Logs](#logs)), and Quit in the
  Dock menu ends the wait ([The Dock](#the-dock)).

### Quitting

- **A quit sends the signal the launcher was given to every process of
  the launch**: SIGTERM for Quit in the Dock menu, ⌘Q or the quit Apple event macOS sends at log out, and SIGINT or
  SIGHUP as the launcher got it. Ten seconds later, whatever is left gets
  SIGKILL, as a [`STOP`](wrapp/instructions.md#stop) does. The one
  exception is a step an `ON`'s body is running, below: it gets nothing at
  the quit.
- **In a block, no later step runs**, and the started processes still
  alive have been sent the signal with everything else, not one after
  another as at a launch's end by itself; once they've ended, its mounts
  are removed, newest first.
- **An `ON` body's step that's running is given ten seconds to finish**,
  its command and what it started sent nothing until then, then stopped
  the same way: SIGTERM, then SIGKILL ten seconds later. Nothing after it
  in the body runs, and the triggers still waiting are dropped.
- **A quit isn't a failure**: no `TRY`'s `ELSE` runs for it, no error
  window is shown, and the launcher exits
  with 0 once everything has ended.

### When a launch ends

The launcher exits once everything the launch started has ended, its locks
released and its session's folder removed, with the status below. A launch
that shows the [error window](#the-error-window) keeps its
locks and its session's folder until the window is dismissed, however it
failed, then lets them go.

| The launch | Exit status |
| --- | --- |
| quit by the person | 0 |
| one program, ended by itself | the program's: its exit status, or 128 + n when signal n ended it |
| a block whose steps all ran | 0 |
| a block whose step failed, outside a `TRY` | the failed command's status, 128 + n for a signal |
| a failure that isn't a command's: a launch it can't read, a store refused, a program missing, a value that can't be worked out or isn't of its kind, a step its `--timeout` ended, a `--fail-when` signal's trigger, a watcher's data that doesn't fit its signal, an `EDIT` that failed, a code instruction's step that failed | 1 |

A quit while the error window is up only dismisses it: the launch had
already ended, so its status stays what the table says for how it ended,
not 0, and Quit can't hide a failure. A quit that comes before the error
window is shown is a quit, and shows none.

### The Dock

The launcher stays in the Dock beside the program, from the moment the app
is opened, with Quit in its Dock menu. Clicked there, or chosen in ⌘-Tab, it brings forward the newest process of
the launch with a window on screen; with none, the error window, if one is
showing; otherwise nothing. Exactly (clarified 2026-12-12): a window counts
once it's an ordinary window (not a menu, a panel or the Dock's) on screen,
owned by one of the launch's processes (its own, or that of a process it
started, however far down: Wine's windows are a grandchild's, which may have
left its session), at least 2 points wide and 2 high, and not wholly
transparent, so a program's hidden or 1×1 window (Wine's own) never counts. A program that
has a Dock icon of its own (Wine's does) shows it as well: the launcher
can't hide another program's. It keeps App Nap off
for as long as it runs, as a napped launcher behind the program couldn't see the
program end or quit when asked.

### Logs

Every launch keeps its log in
`~/Library/Logs/wrappa/<bundle id>/launch-<time>.log`:

- **`<time>` is when it started, in local time**, `YYYYMMDD-HHMMSS`
  (`launch-20261210-143005.log`), with `-2`, `-3` and so on added for a
  second launch that starts within the same second.
- **It holds the launcher's own lines**, each starting `[wrappa] ` and the
  time, in local time to the millisecond (`[wrappa] 2026-12-10 14:30:05.123
  quit (SIGTERM): …`): the launch starting, each store made or checked, a wait for a lock
  and its holder, each step starting and ending, named by its keyword and
  line (`RUN at app.wap:12 started`), each
  trigger, each failure, a quit, and the exit status.
- **And everything the launch's processes write**, to their standard
  output and error, as they write it.
- **The newest 10 are kept**, this one included: older ones are removed as
  a launch starts.

## Another executable

An app built with [`APP --executable`](wrapp/instructions.md#app) has
that program as its executable, and no launcher: it runs when the app is
opened, and the app is whatever it does. wrappa records no launch for it,
but does record its stores, in the app's `launch.json`, whose `launch` is
then `null` ([building/planning.md](building/planning.md)): those the
build uses, and those the `.wap` file names with `APP --store`.

```dockerfile
APP --executable=MacOS/second-chance-launcher \
    --store=saves --store=wine::prefix-data --store=wine::temp --store=wine::gstreamer
```

What the launcher would have done that touches what wrappa's builds share
is the program's to do the same way:

- **A store is found by its key, retention, sharing and lock**, which
  the program can give itself, or look up by the store's name in the
  `.wap` file (`platform::sign-in`) in what the app records. The record holds
  each store's [store key](glossary.md#store-key) as the build worked it
  out, so a program needn't repeat a key the `.wap` file made from an input
  or a module's param.
- **Only a recorded store is found by its name.** One the build doesn't
  use is recorded only if `APP --store` names it, so the `.wap` file says
  which of its stores the program reaches. A session store can't be named,
  as nothing makes or removes a session for the program
  ([wrapp/instructions.md § "APP"](wrapp/instructions.md#app)).
- **A store's folder** is where
  [wrapp/stores.md § "Where each lives"](wrapp/stores.md#where-each-lives)
  says, from the app's id and the store's key, made as
  [wrapp/stores.md § "How a lock is held"](wrapp/stores.md#how-a-lock-is-held)
  says if it's missing.
- **A store's lock** is held exactly as
  [wrapp/stores.md § "How a lock is held"](wrapp/stores.md#how-a-lock-is-held)
  says, for as long as the program uses the store, so a build and the app
  never use one at once. This is the part that must match: a program that
  locks another way can corrupt a store a build is using.
- **A store's recorded declaration** (its `store.json`) is
  checked, and a store declared otherwise left alone, as the launcher
  would.

The package's `WrappaRuntime` product does these as the builder does,
for a program written in Swift to link
([swift-api.md § "WrappaRuntime"](swift-api.md#wrapparuntime)).
Everything else (its windows, its log, starting a program, a save warning,
cleaning up) is its own. It's how Second Chance's launcher runs a wrappa
app, for what wrappa's launch can't do yet.

## Stores and locks

- **A store's recorded declaration is checked at every launch.** One declared
  otherwise than it was made is refused, naming both.
- **A store's lock is held by its user for as long as it uses it**, by a build
  for each step and by an app while its launch runs. Another build or app
  waits for it ([wrapp/stores.md](wrapp/stores.md)).
- **An app makes, checks and locks only the stores its launch reads**, so
  a cache store only its build uses never holds up rebuilding the app while
  it runs ([wrapp/stores.md § "At launch"](wrapp/stores.md#at-launch)).

## Isolation

A program the core starts runs as the person, unsandboxed, starting in the
app's `Contents/`, as does each step of a `LAUNCH` block: in wrappa's first
version, a launch isn't sandboxed, by decision
([isolation.md § "At launch"](isolation.md#at-launch)).

## Licence

wrappa is licensed under the Apache License 2.0 with a runtime exception
(the repository's `LICENSE`). An app wrappa builds carries parts of wrappa:
its [launcher](glossary.md#launcher), its generic icon, and a core module's
helper (the rosetta module's). The exception lets the app be shipped without
crediting wrappa or including its licence, whatever the app's own licence.
wrappa itself, its library or its CLI, shared or changed, is under the
licence's terms. What a build puts in an app from elsewhere, such as Wine and
the programs a `.wap` file downloads, comes under its own licence.

## Deviations from Second Chance

Each place an app wrappa built differs from a Second Chance wrapp, and the
decision behind it. Nothing else may differ.

| Deviation | Decided |
| --- | --- |
| Second Chance's engines are left out, so a launch has no Wine desktop, Steam, save warning, launch-stall detection, or diagnostics bundle of its own. A launch is a program in the app or a `LAUNCH` block's steps, which can run code instructions; a module that needs more (Wine) builds it from these. | Callum, 2026-11-13: Second Chance's module features are set aside ([second-chance-modules.md](second-chance-modules.md)); 2026-11-15, the `LAUNCH` block and code instructions in it. |
| A launch mounts nothing into the app, and there's no `files=`: the app is signed, and a [mount](glossary.md#mount) or a link placed in it would change it. A launch reaches a store through its folder, `${store.<name>}`, which a `LAUNCH` block's `RUN` passes to the program ([wrapp/stores.md § "At launch"](wrapp/stores.md#at-launch)), or through a module's [mount type](glossary.md#mount-type) whose target is outside the app (a Wine prefix's attached image). In Second Chance, a launch mounts stores into the bundle, and `files=` links a store's files in beside the program. | Callum, 2026-11-15; a module's mount types at launch, Callum, 2026-11-22. |
| A launch's program starts in the app's `Contents/`, in either form, rather than in its folder in Application Support; one that writes to the folder it starts in is started by a `LAUNCH` block from a store's folder ([wrapp/instructions.md § "LAUNCH"](wrapp/instructions.md#launch)). | Callum, 2026-11-21: so a relative path means the app in both forms, and the two don't start in different folders. |
| An app can have another executable in place of wrappa's launcher (`APP --executable`), which then does everything at launch, holding stores' locks as wrappa's builds do ([Another executable](#another-executable)). In Second Chance, the app's executable is always its own launcher. | Callum, 2026-11-21: so Second Chance can move to wrappa keeping its own launcher (the save warning, starting Wine after it) until wrappa's launch can do what it does. |
| The launcher shows no loading window, and nothing waits for the program's first window: a launch shows nothing of its own while it starts but its Dock icon, and the [error window](#the-error-window) is shown for a failure, whenever it comes, and never for a launch that succeeded without opening a window. In Second Chance, a loading window stays up until the game's window appears, and a launch that ends before then shows the error window. | Callum, 2026-12-13: a window while launching becomes something an app opts into, through the ui module, rather than the core's. Until then, a script that only shows a dialog, or opens something else, is a launch that worked. |
| What is Second Chance's own is left out: its reports, its update check, its puppet control, its moving of files from older bundle ids (`former-bundle-ids`). Folders named after Second Chance are named after wrappa (`~/Library/Logs/wrappa/`). | Callum, 2026-11-21 (proposed earlier, confirmed in the spec review). |
