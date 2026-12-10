# The app at runtime

What an [app](glossary.md#app) wrappa built does when someone opens it. It is what a Second
Chance wrapp does (`~/repos/second-chance/docs/wrapp-launch.md`), for the [launch](glossary.md#launch)
the core starts, and wrappa changes nothing of it except where
[Deviations from Second Chance](#deviations-from-second-chance) records a
decision to. The [Wrappfile](glossary.md#wrappfile) [instructions](glossary.md#instruction) that configure it (`LAUNCH`, `APP`,
`STORE`) are specified in
[wrappfile/instructions.md § "LAUNCH"](wrappfile/instructions.md#launch), [§ "APP"](wrappfile/instructions.md#app) and
[§ "Stores"](wrappfile/stores.md).

> **Status: draft spec, nothing implemented yet.** A launch is a program the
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
- An app whose launch reads no store still has `wrapp-settings/`.

## Launching

The app's executable is wrappa's [launcher](glossary.md#launcher). It starts the program as its build
recorded it (`Contents/Resources/wrappa/launch.json`, from the Wrappfile's
`LAUNCH`es), recorded in the [plan](glossary.md#plan)'s JSON form
([building/planning.md § "The plan as JSON"](building/planning.md#the-plan-as-json)). For a launch of one program, a path in
the app or an absolute path on this Mac, it:

1. **Shows its loading window** until the program's first window appears:
   its own, or that of a process it started, however far down (Wine's
   windows are a grandchild's, which may have left its session).
2. **Starts the program**: the file at its place under the app's `Contents/`,
   or at its absolute path, which the launcher first checks is on this Mac,
   failing the launch naming it if it isn't, with the launch's [arguments](glossary.md#argument). It starts in the
   app's `Contents/`, as a `LAUNCH` block's `RUN` does, so a relative path
   means the app wherever a launch is written, and with the launcher's own
   environment. It mustn't write there: one that writes to the folder it
   starts in is started by a `LAUNCH` block from a store's folder instead.
   Its output goes to the launch's log. A program that isn't there, or can't
   be run, fails the launch.
3. **The program is the game's own [process](glossary.md#process).** The core shows no save warning.
4. **When the program's window appears**, the loading window closes and the
   program is brought to the front, if the app is still in front: if the
   person has gone to another app meanwhile, macOS doesn't let the launcher
   take the front from it, and the program's window opens behind; choosing
   the app again brings it forward (**The Dock**, below). A program that ends before its window
   appears gets the error window in the loading window's place, rather than
   the app vanishing. One that fails after its window appeared is logged and
   shows nothing.
5. **Quitting the app** (Quit in its Dock menu, ⌘Q while the launcher is
   in front, or a SIGTERM, SIGINT or SIGHUP to the launcher) terminates the
   program. That is a quit, not a failure, whatever signal the program
   got. Once the program is in front, ⌘Q is the program's own, and
   quitting it is the program ending.
6. **When the program has ended**, the launcher exits, with the program's
   exit status (0 after a quit).

**A launch of steps.** A `LAUNCH` written as a block runs its steps in
order, each when the one before it ends, in place of starting one program
([wrappfile/instructions.md § "The block form"](wrappfile/instructions.md#the-block-form)).
The launch is all of them: the stores its steps read are made or checked
once, before the first, and their [locks](glossary.md#lock) held until the last ends
([wrappfile/stores.md § "At launch"](wrappfile/stores.md#at-launch)); the
loading window waits for the first window any of them opens; quitting ends
the one running; a step that fails is a program that fails, unless it's in
a [`TRY`](wrappfile/instructions.md#try), whose `ELSE` runs instead,
reading the failure as `${error.…}`; and the launch
ends when the last one ends. Before the first, the launcher checks that each program the steps use
outside the app (a `RUN`'s, a script's interpreter) is on this Mac, and
fails the launch naming one that isn't, as the Mac that opens an app may
not be the one that built it. A code
instruction among them is run by the launcher
([extensions/executable-handlers.md § "In a launch"](extensions/executable-handlers.md#in-a-launch)).
Its [values](glossary.md#value) are [known when reached](glossary.md#known-when-reached), so a launch may compute and loop as a
build may not: `WHILE`, `REPEAT … UNTIL` and `BREAK`, a `FOR` over a list
known only when reached, and `SET` to any [expression](glossary.md#expression)
([execution-model.md § "What may be computed when"](execution-model.md#what-may-be-computed-when)).
It's still a launch, not a program: past a point, the right answer is a
script the app launches
([execution-model.md § "A build language first"](execution-model.md#a-build-language-first)).
Its `ON`s react while it runs, but don't keep it running: when it ends, an
`ON` [body](glossary.md#body) that's running finishes and the [triggers](glossary.md#trigger) still waiting are dropped.
Its [states](glossary.md#state) and [signals](glossary.md#signal) are its own: nothing outside the app follows them
([wrappfile/states-and-signals.md § "Where `ON` can be written"](wrappfile/states-and-signals.md#where-on-can-be-written)).

None of these waits has a time limit. A launch that may still work is waited
for until it does, or until the person gives up. A wait ends early only when
what it waits on can no longer arrive.

**The Dock.** The launcher stays in the Dock beside the program. Clicked
there, or chosen in ⌘-Tab, it brings the program forward. A program that
has a Dock icon of its own (Wine's does) shows it as well: the launcher
can't hide another program's. It keeps App Nap off
for as long as it runs, as a napped launcher behind the program couldn't see the
program end or quit when asked.

**Logs.** Every launch keeps its log in
`~/Library/Logs/wrappa/<bundle id>/launch-<time>.log` (the newest 10).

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
