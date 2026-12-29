# Ideas

Open ideas for wrappa, not yet decided. Nothing here is a contract, and this page isn't
published. A plan that takes one up moves it into its own text; an idea dropped is deleted.

## The ui module

*Idea, from the ui module's plan (`.local/plans/in-progress/2026-11-16-ui-module.md`).*
Nothing of it is specified yet.

- **UI controls when the app runs.** A control is a watchable, watched by
  `ON` like any other (`ON UI::CLICK disc.continue`), and triggers nothing
  itself; its value is a variable. Choosing a value and the value changing
  differ: `ON UI::SELECT …` triggers on every pick, the same item again
  included (as AppKit's `NSPopUpButton` does), and `ON VAR CHANGE <name>`
  only when it differs.
- **A third point at which a value is known**, besides when planned and
  when reached: worked out again whenever what it reads changes, for a
  window's contents
  ([execution-model.md § "When a value is known"](execution-model.md#when-a-value-is-known)).

## Launch hooks

*Idea. Callum and Claude, 2026-11-15; parked 2026-11-22.* From the wine
module's plan, for a module whose set-up belongs to every launch.

- **`ON LAUNCH START` and `ON LAUNCH END`**, written where a step can be
  (a `REGISTER INSTRUCTION` block included) and inherited through `FROM`,
  so a module's instruction adds them and the `.wap` file never sees them.
- **Recorded with the app**, and run by the launcher around whichever
  launch it has: start bodies first-registered first, end bodies
  last-registered first, end bodies also when the launch fails or the
  person quits.
- **Why parked**: nothing needs them. The wine module deliberately doesn't,
  as a launch that never runs Wine mustn't ask for Rosetta, and an app
  with `APP --executable` has no launch of wrappa's to hook into.

## Launch logic in an embedded language

*Idea. Callum and Claude, 2026-11-16.* Set aside by the language review and
[the language core plan](historical-plans/2026-11-16-language-core.md)
that followed it (decisions 9 and 11: a build language first), which let a
launch loop and compute in the `.wap` file itself instead
([execution-model.md § "What may be computed when"](execution-model.md#what-may-be-computed-when)). Kept here in case
that ever proves too little.

- **The idea**: a launch's logic written in an existing language, run by
  the launcher, rather than grown in the `.wap` file: a `SCRIPT` step, say,
  with bindings to variables, signals and the launch's instructions.
- **The candidate is JavaScriptCore**: a system framework on every Mac, so
  the launcher can embed it with nothing installed, as the goal of working
  on a standard install needs. It has no file or network access unless
  the launcher gives it some, which fits isolation's rules, and it's a
  language people know. `osascript -l JavaScript` (JXA) is there too, but
  as a separate process. Lua would have to be compiled into the launcher
  (allowed, as that's done when wrappa is built, not for each app). Python
  isn't on a standard install.
- **Why not now**:
  - A launch is mostly the same instructions as a build (`RUN`, `START`,
    `EDIT`, code instructions, stores), so a script would need bindings to
    all of them, and would lose the plan's checks: every value resolved,
    every [body context](glossary.md#body-context) checked, isolation decided when the app is built.
  - One file in one language is what keeps a simple `.wap` file simple.
  - Code instructions are already the way to compute in another language,
    sandboxed.
- **When to reconsider**: when `.wap` files' launches start to read like
  programs written around the language's limits (long chains of `SET`s,
  `REPEAT`s and variables standing in for data structures), or when someone
  needs a library that only a real language has.
- **What others found**: Gradle's move from Groovy to Kotlin gave better
  tools at the cost of start-up time, and WezTerm's Lua configuration must
  be written to run more than once without harm. Both are worth reading
  before a binding is designed.

## A dialog for a launch waiting on a lock

*Idea. Callum and Claude, 2026-12-06.* From
[the store sharing plan](historical-plans/2026-12-06-store-sharing-and-module-params.md).
*Parked for v1 by Callum, 2026-12-10*: v1.x at the earliest. Until then
the wait and its holder go to the launch's log, with nothing on screen but
the launcher's Dock icon (no loading window since 2026-12-13)
([app-runtime.md § "Before the first step"](app-runtime.md#before-the-first-step)).

- **What happens now**: a launch that needs a store whose
  [lock](glossary.md#lock) another app holds waits until the lock is freed
  ([wrapp/stores.md § "How a lock is held"](wrapp/stores.md#how-a-lock-is-held)),
  with nothing on screen to say why it hasn't opened. A store locked with
  one key, such as a platform's sign-in for one account, lets only one app
  using it run at a time.
- **The idea**: after a short wait, the launcher shows a dialog saying what
  it's waiting for: the store, and what holds its lock (the holder recorded
  in the lock's file, an app and its process). The dialog has a way to
  bring that app forward or quit it, and to stop waiting.
- **Open questions**: whether it's the launcher's or the caller's to show
  (a caller may have its own progress screen, and a caller's own launcher
  waits through `WrappaRuntime`), so the runtime may only need to report the
  wait and its holder as an event. Also: how long to wait before showing
  it.

## A secret input kind

*Idea. Callum and Claude, 2026-12-20*, from the build output plan.

- **What happens now**: the build's output shows each value beneath its
  `${…}`, and the plan and the events hold every input's value. An input
  that holds a secret, such as a token for a download's headers, is
  printed with the rest.
- **The idea**: an input kind for a secret, whose value is shown as `***`
  wherever wrappa shows values: the table, the events, the plan and
  `launch.json`.
- **Open questions**: whether its value may reach a step's key (only as a
  hash), the layers log and the record that explains a miss, and how a
  value derived from it is marked.

## Stages built at once

*Idea. Callum and Claude, 2026-12-20*, from the build output plan.

- **What happens now**: a build runs one step at a time, so the table has
  one live group: the running step.
- **The idea**: stages that don't depend on each other built at once, the
  table drawing a live group for each running stage. The plan's flat
  `run-order`, each run nested by its `in` and never by its place in the
  list, already allows it, as do events that name their run.
- **Open questions**: the order finished rows are written in (as they
  finish, so the table stays append-only, or held back so a stage's rows
  stay together), and how `plain` interleaves two steps' output.

## `plain` for screen readers

*Idea. Callum and Claude, 2026-12-20*, from the build output plan.

- **What happens now**: `--reporter plain` is the table without redrawing,
  with the same gutter, rules and box-drawing characters as `pretty`.
- **The idea**: a form for screen readers, without the gutter's rules and
  with a status said in words, as a screen reader reads each `│` and `╰─`
  aloud.
- **When to reconsider**: when someone using one reports it. `plain` was
  kept to the same layout so it could change later for media that can't be
  redrawn.

## Hiding the developer tools in tests

*Idea; not used for now (Callum, 2026-12-09).* Tests that check wrappa and its apps work
without Xcode or the Command Line Tools
([goals-and-principles.md](goals-and-principles.md)) could run under a profile
that denies reading, checking and running `/Library/Developer/CommandLineTools`
and `^/Applications/Xcode[^/]*\.app`, **and** the Mach service
`com.apple.dt.CommandLineTools.installondemand`. The `/usr/bin` stubs
(`git`, `python3`, `swiftc`, `clang`, `make`, `xcrun`) then fail as on a
Mac without the tools ("xcode-select: error: No developer tools were
found…"). Without the Mach rule a stub opens macOS's install dialog. Don't
deny `/var/db/xcode_select_link`, which gives a different error.

It isn't used because a
build can't run inside this profile, as each `RUN`'s own sandbox can't
nest in it, and a step's deny-default profile already refuses the tools.
The no-Xcode goal is tested on a Mac without them instead. If it's taken
up for lint, plan or launch tests: the child also needs `DEVELOPER_DIR`,
`SDKROOT` and `TOOLCHAINS` cleared, or the stubs fail with another error
(`swift test` passes `SDKROOT` on).


## Checks on real Macs

To check on real Macs, any of which could change the design:

- **The image**: random reads on a large game, and attach time with a
  shadow (under a second); that a `--sign` build with a nested `.dmg`
  notarizes and staples; that a quarantined app's image attaches. Also
  that files on the volume appear owned by the person; that Wine's writes
  through links on the mounted image behave as on a folder; that a
  translocated or read-only copy of the app works.
- **Wine's own DLLs in each image**: whether the prefix can hold Wine's
  small placeholder DLLs instead of `wineboot`'s copies, Wine loading its
  own builtins from `SharedSupport/wine`; or else relative links to them
  through the `app` link beside the mount point ([modules/wine/drives-and-links.md § "Drives"](modules/wine/drives-and-links.md#drives)).
- **Disc labels**: that each Wine version reads `.windows-label` and
  `.windows-serial` at a drive's root.
- **Discs in the image or beside it**: whether a 650 MB disc copy is
  better compressed into the image, or cloned in `SharedSupport/discs`.
- **The Windows user**: that `wine-mac-builds`' builds, with CrossOver's
  fixes, take the name from `USER`, as upstream does.
- **`cabextract`**: that `wine-mac-builds`' x86_64 standalone build, run
  under Rosetta, extracts every `.cab` the verbs we use ask for (decided
  2026-12-12, in place of a stand-in on macOS's `tar`).

Still open: notarizing with the nested image, and a quarantined or
translocated copy (Gatekeeper refuses an ad hoc signed one before it
runs); random reads on a large game; Wine's own DLLs; discs in the image
or beside it; `cabextract`; and the labels and `USER` on the other
versions.

## Sandboxing Wine at launch

Nothing sandboxes Wine at launch ([isolation.md § "At launch"](isolation.md#at-launch)).
A spike found a deny-by-default profile workable, with one notification lost
([internals/wine.md § "What the spike found"](internals/wine.md#what-the-spike-found));
what such a profile would allow, and whether a game with a window, audio,
controllers or the network still works under it, is untried.

## A store's lock through a symlinked home

A store reaches its lock through a relative link worked out from the two paths'
text (`StoreLocation.relativePath`). Where a folder on either path is itself a
symlink (a home, or `$TMPDIR`), the link points at the wrong file and the lock is
refused. Resolving both paths' existing folders with `realpath` first would fix it,
if a Mac set up that way is found.

## The folder checksum against Nix

`NAR.swift`'s byte order for folder entries and `nix-hash`'s hex output are still
to confirm against Nix itself: the cross-check runs only where Nix is installed.

## A launch's processes found by a lock file

A launch's step could hold a lock file open, so a process that kept it (found with
`PROC_PIDLISTFDS`) is the step's even after leaving its session and clearing its
environment. It would also be a cheap "is anything left?" test. A daemon that closes
its files would still escape it.

## Handler processes reused across steps

A build's and a launch's work start a handler process for each step. If performance
asks, a launch could keep one per implementation (a launch block can run an instruction
many times, with no sandbox to match), and a build one per sandbox profile, reused
while the steps' needs are the same.

## Overriding more of what ADD keeps

`ADD` keeps what macOS's `cp -a` keeps: modes, modification times, extended
attributes, ACLs and flags. `--chmod` overrides the mode. If an app needs them:

- `--mtime=<time>`: one modification time for everything added (`now`, or an ISO-8601
  time), for builds that must come out byte for byte the same.
- `--xattrs=false`: leaves out extended attributes, ACLs and flags (`hidden`, `uchg`).
- Hard links: GNU's `cp -a` keeps them, macOS's doesn't, nor does `ADD`.

## Variables and signals: not decided yet

> **Not yet supported:** each of these is left out for now, and possible later.

- **Combining watchers**: one `ON` listening to several signals, a `SIGNAL`
  with several `ON`s (`--any`, `--all`), and which fields a combination
  has. A signal has one watcher for now.
  [`QUIET`](wrapp/variables-and-signals.md#quiet-nothing-for-a-while) is one watcher that reads several
  signals, with no data, so it leaves this open.
- **`WAIT --until=<signal>`**, waiting until a signal triggers rather than
  until a process ends, such as for Steam to be signed in.
- **Following a launch's signals**: in the launch's log, or by the app that built it.
- **A process by pattern** (a glob or regex), as well as `--named`'s exact
  name.
- **A guard that stops a launch when a loop looks endless**: many triggers,
  with nothing else happening, as an `ON VAR CHANGE` that sets its own
  variable can make. A build's limits on triggers ([Signals](wrapp/variables-and-signals.md#signals)) aren't
  a launch's.

## Processes and mounts: not decided yet

- **Whether a process that ends unexpectedly fails the build** as soon as
  wrappa notices, rather than at its `WAIT` or `STOP`.
- **The names**: `START` reuses Docker's container command; `SPAWN` would
  leave nothing of an old meaning behind.

## The download cache: not decided yet

Whether downloads are pruned, as layers are, and a command to
clear them. As the folder is shared, an account can remove only the files it
added.

## What a `.wap` file may compute: not decided yet

From [execution-model.md § "What may be computed when"](execution-model.md#what-may-be-computed-when).

- **User functions that return a value are left out for now**, not
  forbidden: a function returning a value is a second kind of callable, to
  take on when a `.wap` file needs one. There are no built-in functions yet
  either.
- **A value read from a file is left out for now**, while building and at
  launch. While building it would be a build feeding planning, as Nix's
  import from derivation is.

## Handlers: not decided yet

From [extension-points.md](extensions/extension-points.md).

- **An editor's block form**, which would need a `PARAM` that can be given
  more than once.
- **A mount type's block form**, with one body that places a mount and one
  that removes it.
- **Whether a watchable's handler may also be a block**, a watchable made of
  other watchers.
- **A `fetch` mount's unpacker chosen when built**, as an `ADD`'s is.

## Rosetta: not decided yet

- **To check on a Mac without Rosetta** (a VM): that starting an x86_64
  program from a native one fails with `EBADARCH` rather than offering
  Rosetta, that opening the helper does offer it, and what
  `LSOpenFromURLSpec` returns while macOS's prompt is up. It's asked to
  open the helper without waiting for it (`kLSLaunchDefaults`), so it may
  return before the person answers, and declining can't be told from the
  open. Either:
  - **it succeeds, with nothing installed**: a person who declines or
    ignores the prompt waits until they quit the app from its Dock menu,
    as a launch's wait has no time limit; or
  - **it fails at once**, with `kLSNoRosettaEnvironmentErr` (-10665), say,
    while the prompt is still up: the check once more finds no Rosetta,
    and the launch fails wrongly, while the person may still accept.

  A check in a VM decides which, and so whether a failed open should wait
  as a successful one does. This hasn't been checked yet.
