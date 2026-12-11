# The app at runtime

What an [app](glossary.md#app) wrappa built does when someone opens it. It is what a Second
Chance wrapp does (`~/repos/second-chance/docs/wrapp-launch.md`), for the [launch](glossary.md#launch)
the core starts, and wrappa changes nothing of it except where
[Deviations from Second Chance](#deviations-from-second-chance) records a
decision to. The [Wrappfile](glossary.md#wrappfile) [instructions](glossary.md#instruction) that configure it (`LAUNCH`, `APP`,
`STORE`) are specified in
[wrappfile/instructions.md § "LAUNCH"](wrappfile/instructions.md#launch), [§ "APP"](wrappfile/instructions.md#app) and
[§ "Stores"](wrappfile/stores.md).

> **Status: built** (updated 2026-12-12, closing M6): a one-program
> launch and a `LAUNCH` block, their windows, stores and locks, and core
> modules' work at launch. A launch is a program the
> app carries (`LAUNCH MacOS/tool`), or a `LAUNCH` [block](glossary.md#block)'s [steps](glossary.md#step), which may
> start programs of their own and run [code instructions](glossary.md#code-instruction). What Second
> Chance's engines add at runtime (a Wine desktop, Steam, a save warning) is
> set aside ([second-chance-modules.md](second-chance-modules.md)); a
> [module](glossary.md#module) may do such things again with wrappa's own tools.

## The person's files

An app keeps everything of the person's in one folder named by its bundle id,
as a Mac app does:

```text
~/Library/Application Support/<bundle id>/
  stores/<key>/      the app's kept stores: the program's saves, and the settings it keeps beside them
  locks/<key>        the lock files of the locks it shares by app (wrappfile/stores.md § "How a lock is held")
  wrapp-settings/    wrappa's own settings for the app
```

- **These are the app's own [stores](glossary.md#store)**, which its launch reads by their paths
  ([wrappfile/stores.md § "At launch"](wrappfile/stores.md#at-launch)).
  Its cache stores are in `~/Library/Caches/<bundle id>/stores/`, and the
  stores it shares with other apps by key are in wrappa's own folders
  ([wrappfile/stores.md § "Where each lives"](wrappfile/stores.md#where-each-lives)).
- **The app's bundle is never written to** by its launch: a program that
  writes its files beside itself, or to the folder it starts in, is started
  by a `LAUNCH` block from a store's folder
  ([wrappfile/instructions.md § "LAUNCH"](wrappfile/instructions.md#launch)).
- **`wrapp-settings/` is made by the launcher at every launch**, empty if
  it isn't there, so an app whose launch reads no store still has it.
  Nothing goes in it yet. An app with
  [`APP --executable`](#another-executable) has no launcher, and its
  program owns its folders.

## Launching

The app's executable is wrappa's [launcher](glossary.md#launcher). It starts the program as its build
recorded it (`Contents/Resources/wrappa/launch.json`, from the Wrappfile's
`LAUNCH`es), recorded in the [plan](glossary.md#plan)'s JSON form
([building/planning.md § "The plan as JSON"](building/planning.md#the-plan-as-json)). For a launch of one program, a path in
the app or an absolute path on this Mac, it:

1. **Shows its [loading window](glossary.md#loading-window)** at once, and
   keeps it up until the program's first window appears: its own, or that
   of a process it started, however far down (Wine's windows are a
   grandchild's, which may have left its session)
   ([The loading and error windows](#the-loading-and-error-windows)). It
   stays up while the launch's stores are made and their
   [locks](glossary.md#lock) taken, a wait for a lock included
   ([Before the first step](#before-the-first-step)).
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
4. **When the program's window appears**, the loading window closes and the
   program is brought to the front, if the app is still in front: if the
   person has gone to another app meanwhile, macOS doesn't let the launcher
   take the front from it, and the program's window opens behind; choosing
   the app again brings it forward ([The Dock](#the-dock)). A launch that
   ends before any window appeared gets the
   [error window](glossary.md#error-window) in the loading window's place,
   rather than the app vanishing: whatever it ended with, an exit status
   of 0 included, as the person opened an app and nothing appeared. One
   the person quit shows nothing, as they asked for it to go
   ([Quitting](#quitting)). One
   that fails after its window appeared is logged and shows nothing.
   Exactly (clarified 2026-12-12): a window counts once it's an ordinary
   window (not a menu, a panel or the Dock's) on screen, owned by one of
   the launch's processes, at least 2 points wide and 2 high, and not
   wholly transparent. A program's hidden or 1×1 window (Wine's own,
   which it makes before the game's) never closes the loading window.
5. **Quitting the app** (Quit in its Dock menu, ⌘Q while the launcher is
   in front, closing the loading window, or a SIGTERM, SIGINT or SIGHUP to
   the launcher) ends the program ([Quitting](#quitting)). That is a quit,
   not a failure, whatever signal the program got. Once the program is in
   front, ⌘Q is the program's own, and quitting it is the program ending.
6. **When the program has ended**, and everything it started with it
   ([The launch's processes](#the-launchs-processes)), the launcher exits,
   with the program's exit status (0 after a quit,
   [When a launch ends](#when-a-launch-ends)).

**A launch of steps.** A `LAUNCH` written as a block runs its steps in
order, each when the one before it ends, in place of starting one program
([wrappfile/instructions.md § "The block form"](wrappfile/instructions.md#the-block-form)).
The launch is all of them: the stores its steps read are made or checked
once, before the first, and their [locks](glossary.md#lock) held until the last ends
([Before the first step](#before-the-first-step)); the
loading window waits for the first window any of them opens, or a process
one of them started, or an `ON` body's step; quitting ends
the one running; a step that fails is a program that fails, unless it's in
a [`TRY`](wrappfile/instructions.md#try), whose `ELSE` runs instead,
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
([wrappfile/states-and-signals.md § "Where `ON` can be written"](wrappfile/states-and-signals.md#where-on-can-be-written)).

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
  ([wrappfile/stores.md § "Where each lives"](wrappfile/stores.md#where-each-lives)).
  Then it makes this launch's.
- **Makes `wrapp-settings/`** if it isn't there
  ([The person's files](#the-persons-files)).
- **Makes or checks each store the launch reads, and takes their locks**,
  all of them, before anything starts
  ([wrappfile/stores.md § "At launch"](wrappfile/stores.md#at-launch)):
  each `launch.json` marks `launch: true`, whatever the launch's form, one
  program included, though a one-program `LAUNCH` the planner plans never
  reads one. A store declared otherwise than it was made fails the launch,
  naming the store's key and both declarations (what its `store.json`
  records, and what the launch declares).
  A lock another holds is waited for without end, the loading window staying
  up and the log naming the holder; nothing on screen says what it's
  waiting for.
- **Puts back what a crashed launch set aside** in those stores: what a
  mount type's `set-aside` moved, recorded in the store's `set-asides/`,
  whose launch isn't still running
  ([extensions/extension-protocol.md § "`set-aside`: moving a target's contents aside"](extensions/extension-protocol.md#set-aside-moving-a-targets-contents-aside);
  clarified 2026-12-11).
- **Checks the programs the launch is sure to use**, for a block: each
  program a `RUN` or `START` uses (its first word and its `--uses`, as its
  node's `programs` record them), and, for a script, the interpreter its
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
  ([wrappfile/processes-and-mounts.md § "In a `LAUNCH` block"](wrappfile/processes-and-mounts.md#in-a-launch-block)).
  Its exit status, and so whether it failed, is its command's.
- **What a step started is found as best the launcher can**, as a launch is
  unsandboxed: a program that leaves its session, closes its files and
  clears its environment may be missed, and left running when the launch
  ends
  ([wrappfile/processes-and-mounts.md § "A `RUN`'s processes"](wrappfile/processes-and-mounts.md#a-runs-processes)).

### The loading and error windows

- **The loading window** shows the app's icon and its name, a spinner
  that says nothing of how far along the launch is, and a Quit button. It's
  shown as the launch starts, and closes when the launch's first window
  appears. Closing it quits. It says what the launch is waiting for only
  where a core module says so, for a wait on the person
  ([modules/rosetta.md](modules/rosetta.md): Rosetta being installed); a
  wait for a lock shows nothing more than the spinner, its holder named in
  the log.
- **The error window** is an alert in the loading window's place, shown
  when the launch ends before any window appeared, by a failure or not. It
  says what happened: the program and its exit status or the signal that
  ended it, or the step that failed, by its keyword and its line, as
  `${error.step}` gives it (`RUN at Wrappfile:12 failed: its command
  exited with status 3`), with its message, or the
  launcher's own message (a launch it can't read, a store refused, a
  program missing), or, for a launch that succeeded, that the app ended
  before it opened a window. Its buttons are **Show Log**, which shows the
  launch's log in the Finder, and **Quit**. The launcher exits once it's
  dismissed, however it is. A quit never shows it: the launch the person
  quit ends with the loading window closing
  ([Quitting](#quitting)).
- **Every failure before a window appears shows it**: one in reading the
  launch, making its stores or checking its programs, as much as a step's.
  Nothing fails with the app just vanishing. A launch that only opens
  something else (`open https://…`) and ends shows it too, as it opened
  nothing of its own.

### Quitting

- **A quit sends the signal the launcher was given to every process of
  the launch**: SIGTERM for Quit in the Dock menu, ⌘Q, closing the loading
  window or the quit Apple event macOS sends at log out, and SIGINT or
  SIGHUP as the launcher got it. Ten seconds later, whatever is left gets
  SIGKILL, as a [`STOP`](wrappfile/instructions.md#stop) does. The one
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
  window is shown, even before any window appeared, and the launcher exits
  with 0 once everything has ended.

### When a launch ends

The launcher exits once everything the launch started has ended, its locks
released and its session's folder removed, with the status below. A launch
that shows the [error window](#the-loading-and-error-windows) keeps its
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

The launcher stays in the Dock beside the program. Clicked
there, or chosen in ⌘-Tab, it brings forward the newest process of the
launch with a window on screen; with none, the launcher's own window, if
one is showing; otherwise nothing. A program that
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
  line (`RUN at Wrappfile:12 started`), each
  trigger, each failure, a quit, and the exit status.
- **And everything the launch's processes write**, to their standard
  output and error, as they write it.
- **The newest 10 are kept**, this one included: older ones are removed as
  a launch starts.

## Another executable

An app built with [`APP --executable`](wrappfile/instructions.md#app) has
that program as its executable, and no launcher: it runs when the app is
opened, and the app is whatever it does. wrappa records no launch for it,
but does record its stores, in the app's `launch.json`, whose `launch` is
then `null` ([building/planning.md](building/planning.md)): those the
build uses, and those the Wrappfile names with `APP --store`.

```dockerfile
APP --executable=MacOS/second-chance-launcher \
    --store=saves --store=wine::prefix-data --store=wine::temp --store=wine::gstreamer
```

What the launcher would have done that touches what wrappa's builds share
is the program's to do the same way:

- **A store is found by its key, retention, sharing and lock**, which
  the program can give itself, or look up by the store's name in the
  Wrappfile (`platform::sign-in`) in what the app records. The record holds
  each store's [store key](glossary.md#store-key) as the build worked it
  out, so a program needn't repeat a key the Wrappfile made from an input
  or a module's param.
- **Only a recorded store is found by its name.** One the build doesn't
  use is recorded only if `APP --store` names it, so the Wrappfile says
  which of its stores the program reaches. A session store can't be named,
  as nothing makes or removes a session for the program
  ([wrappfile/instructions.md § "APP"](wrappfile/instructions.md#app)).
- **A store's folder** is where
  [wrappfile/stores.md § "Where each lives"](wrappfile/stores.md#where-each-lives)
  says, from the app's id and the store's key, made as
  [wrappfile/stores.md § "How a lock is held"](wrappfile/stores.md#how-a-lock-is-held)
  says if it's missing.
- **A store's lock** is held exactly as
  [wrappfile/stores.md § "How a lock is held"](wrappfile/stores.md#how-a-lock-is-held)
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
  waits for it ([wrappfile/stores.md](wrappfile/stores.md)).
- **An app makes, checks and locks only the stores its launch reads**, so
  a cache store only its build uses never holds up rebuilding the app while
  it runs ([wrappfile/stores.md § "At launch"](wrappfile/stores.md#at-launch)).

## Isolation

A program the core starts runs as the person, unsandboxed, starting in the
app's `Contents/`, as does each step of a `LAUNCH` block: in wrappa's first
version, a launch isn't sandboxed, by decision
([isolation.md § "At launch"](isolation.md#at-launch)).

## Deviations from Second Chance

Each place an app wrappa built differs from a Second Chance wrapp, and the
decision behind it. Nothing else may differ.

| Deviation | Decided |
| --- | --- |
| Second Chance's engines are left out, so a launch has no Wine desktop, Steam, save warning, launch-stall detection beyond the window appearing, or diagnostics bundle of its own. A launch is a program in the app or a `LAUNCH` block's steps, which can run code instructions; a module that needs more (Wine) builds it from these. | Callum, 2026-11-13: Second Chance's module features are set aside ([second-chance-modules.md](second-chance-modules.md)); 2026-11-15, the `LAUNCH` block and code instructions in it. |
| A launch mounts nothing into the app, and there's no `files=`: the app is signed, and a [mount](glossary.md#mount) or a link placed in it would change it. A launch reaches a store through its folder, `${store.<name>}`, which a `LAUNCH` block's `RUN` passes to the program ([wrappfile/stores.md § "At launch"](wrappfile/stores.md#at-launch)), or through a module's [mount type](glossary.md#mount-type) whose target is outside the app (a Wine prefix's attached image). In Second Chance, a launch mounts stores into the bundle, and `files=` links a store's files in beside the program. | Callum, 2026-11-15; a module's mount types at launch, Callum, 2026-11-22. |
| A launch's program starts in the app's `Contents/`, in either form, rather than in its folder in Application Support; one that writes to the folder it starts in is started by a `LAUNCH` block from a store's folder ([wrappfile/instructions.md § "LAUNCH"](wrappfile/instructions.md#launch)). | Callum, 2026-11-21: so a relative path means the app in both forms, and the two don't start in different folders. |
| An app can have another executable in place of wrappa's launcher (`APP --executable`), which then does everything at launch, holding stores' locks as wrappa's builds do ([Another executable](#another-executable)). In Second Chance, the app's executable is always its own launcher. | Callum, 2026-11-21: so Second Chance can move to wrappa keeping its own launcher (the save warning, starting Wine after it) until wrappa's launch can do what it does. |
| What is Second Chance's own is left out: its reports, its update check, its puppet control, its moving of files from older bundle ids (`former-bundle-ids`). Folders named after Second Chance are named after wrappa (`~/Library/Logs/wrappa/`). | Callum, 2026-11-21 (proposed earlier, confirmed in the spec review). |
