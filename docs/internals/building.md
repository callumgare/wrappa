# The builder

For people working on wrappa: how a build runs, beneath what the
[Reference](../building/planning.md) promises, and how the stores it shares with launches are
kept on disk. The code is the truth; this page explains why
it's built as it is.

## The build's output, drawn from its events

`wrappa build` draws its progress table from the builder's events alone. The spec for both
is [cli/build.md § "Progress"](../cli/build.md#progress) and
[formats/events.md § "The builder's events"](../formats/events.md).

- **The CLI draws only what the builder's events say.** `wrappa build`'s
  table (`--reporter pretty` and `plain`) is a function of the events and
  the time alone. The CLI never reads the builder's state, the plan's Swift
  types or the `.wap` file to draw it. So a caller of the Swift API, or a
  program reading `--reporter json`, can draw the same table, and the table
  is the test of whether the events say enough.
- **The plan carries what drawing needs**: each statement's display text
  (`fmt`'s layout, comments removed) and the spans its values go in. No
  reader needs a formatter or the instructions' signatures.
- **The drawing is tested by golden files.** Each is an event stream for one
  scenario (nothing changed, a step that fails, a cancelled build, …). Each
  is drawn at each detail level, plain and coloured, narrow and ASCII,
  through the code of [`wrappa replay`](../testing.md#wrappa-replay).
- **The scenarios a test can build are built for real**, from a copy of the
  example that builds with no network (`cli/Tests/wrappaTests/RealBuilds/`),
  with a fixed clock. Each tells the story its hand-written stream does, and
  draws what its checked-in copy (`real-<scenario>`) does.
- **The hand-written streams stay beside them** as the spec's own build of
  the example. They hold what a test doesn't make: the downloads, other
  volumes and other builds' locks.

## Run keys

A statement worked out while planning, such as an `IF` or a `FOR`, has a run key, which
tells a later build whether it's unchanged. The spec is
[building/what-builds-keep.md § "Statements unchanged since an earlier build"](../building/what-builds-keep.md#statements-unchanged-since-an-earlier-build).

- **A statement worked out while planning has no layer key**, so it gets a
  run key. That's a hash of two things. The first is the key of the last step
  before it in its chain (its stage's base for the first). The second is the
  planned forms, in order, of every statement worked out while planning since
  that step, its own last.
- **A planned form** is the statement's display text with its run's values,
  the branch an `IF` took, a `FOR`'s rounds' values and its result.
- **Run keys are worked out beside the step keys** (`KeyWorker`, with
  `StageKeys`), and recorded in `LayerStore`.
- **A statement's `unchanged` is known when it's reported.** The builder sets
  `unchanged` and `cache-miss-reason` in its walk of statements and stages.
  The restore point `openStage` chooses decides what's restored before the
  stage starts. A deeper restore only turns a step that would run into one
  restored.
- **No extra rule says which statements change later ones.** A statement
  whose change reaches a step's key makes that step run, and the steps' keys
  carry it on.
- **Each recorded run key is a file named by its hash.** Its modification time
  is when a build last reached it. The records are pruned by that time, as the
  records that explain misses are.

### The record of the step after each key

- **Each step that runs is recorded** under the key before it (its
  parent's key, above), together with the built
  `.wap` file's real path, the target and the stage's name in the run
  order. The record holds the step's own key, its key's inputs, and its
  statement's planned text: its `display` with its run's values in place
  ([planning.md](../building/planning.md)), and the values themselves, so a `${…}` that
  differs is named by its expression. Each holds the latest record only, so builds
  that alternate (`--input edition=cd`, then `floppy`) each find the
  other's, and say `changed`, which is true.
- **A step that ran looks up the record of the key before it**:
  - one with the step's own key: it ran though unchanged. It's `pruned`
    when a layer is kept after it and the cache holds none at its key, and
    has no reason when no layer is kept after it;
  - one with another key: `changed`, with each input that differs (the
    step's text, a source, a store, a program, its `PATH`, what's alive
    beside it, its unpacker, wrappa's revision). A source is named by its
    path, an input by its name, a store by its name, and a value by its
    expression; text and values are shown before and after, a hash never;
  - none, where the key before it is one an earlier build reached (the step
    before it was restored, or ran with its record's key, or the stage is
    built from nothing): `new`;
  - none, where the key before it is new: no reason. The step that changed
    it has one, or, for a stage's first step, `from` names the stage it's
    built `FROM` (`stage`), or the folder it's built `FROM` (`folder`), whose
    fingerprint is the key before it.
- **Restoring a step marks its record as reached**, without writing it
  again, so the record of a step that's always restored isn't pruned.
- **The record is kept beside the layer cache**, and pruned with it
  (above). A build with `--cache off` neither reads nor writes it.

### A different step

A step inserted before another, or one deleted, leaves a step finding the
record of a different step after the same key before it. That record isn't
compared with the step: the step is `new`, never `changed` with its text,
when the record's step is a different one:

- its instruction isn't the step's; or
- its planned text (its `display` with its run's values in place) is that
  of a step after it in its stage: a step was inserted before it.

A deleted step leaves the step after it finding the deleted one's record:
the same test says `new` when the two have different instructions, and
`changed`, with their texts, when they share one.

</details>

### A run key

Each run of a statement worked out while planning has a run key: a hash of

- the built `.wap` file's real path and the target, so a build of another
  file or target never finds one of this one's;
- the key of the last step before it in its chain, or its stage's base (the
  parent's key a first step has) when no step comes before it; and
- the planned form, in order, of every statement worked out while planning
  in its chain, or a target's top level, that the run order reaches since
  that step (or, with none before it, since the build's start), its own
  last.

A statement's planned form is its text as the plan shows it (as `fmt`
writes it, comments removed), its run's values, the branch an `IF` took, a
`FOR`'s rounds' values, and its result
([planning.md](../building/planning.md)). Where it was written (its file, line and
column) isn't in it, so a comment added above it changes nothing.

### The record of run keys

- **A build records the run key of every statement worked out while
  planning that it reaches**, with when it last reached it, as it ends, so
  two builds of a file at once never count each other's. A statement is
  unchanged when its run key is in the record and every step before it in
  its chain was restored.
- **The record is kept beside the layer cache**, and pruned with it: a run
  key no build has reached for as long as an unused layer is kept (30 days)
  is removed, and `wrappa clean layers` removes every one (above).
- A build with `--cache off` neither reads nor writes it.

</details>

## The builder's revision

A layer key holds the builder's revision
([building/what-builds-keep.md § "Layers"](../building/what-builds-keep.md#layers)).
The revision must change with any of wrappa's code, the builder's and the
planner's included, or a fixed bug's layers would still be restored.

`Scripts/rebuild-revision` writes a hash of `Package.swift` and everything
under `Sources/` into `Sources/Wrappa/BuilderRevision.swift`, and a test fails
while it's stale. It's kept apart from the launcher's revision, so a builder
change doesn't need the launcher rebuilt. `Scripts/format` and
`Scripts/rebuild-launcher` run it.

It's one revision for all of wrappa, not one for each instruction. That's
coarser than the spec allows: any change to wrappa makes every old layer
unrestorable.

## A store's folder

Where a store is, and what of it a `.wap` file or a program reaches, is in
[wrapp/stores.md § "Where each lives"](../wrapp/stores.md#where-each-lives). The code is
`WrappaRuntime`'s, in `Sources/WrappaRuntime/Stores/`. The builder, the launcher and a
caller's own launcher all open a store through it, so they agree.

```text
<key>/
  contents/     the store's folder, as everything that reaches the store sees it
  lock          a link to its lock's file; only if it's --exclusive
  store.json    its recorded declaration
  set-asides/   what a launch's mount set aside in contents/ and hasn't put back yet
```

A step is given `contents/` only, so it can't reach the lock or the declaration. Nothing a
key could be named shares a level with a store's own files.

- **`store.json` records the declaration**, so a store declared otherwise later is refused,
  and a program that has only the store can work out its lock's file:
  `{"format": "wrappa-store/1", "key": "<key>", "retention": "keep" | "cache" | "session", "shared-by": "app-bundle-id" | "key", "app": "<app id>" | null, "lock": {"key": "<key>", "shared-by": "app-bundle-id" | "key"} | null}`.
  - `app` is the app id for a store shared by `app-bundle-id`. It's `null` for one shared
    by `key`, and for a build's session store, which has no app id.
  - `lock` is `null` for a store without `--exclusive`. It's the lock's key and sharing,
    never a `.wap` file's name for a `LOCK`.
- **The `stores/` level keeps wrappa's folders apart** from what the app's own program
  writes. A program run in the launcher's place has the app's bundle id, so macOS points it
  at the same folders.
- **Each app with a store is indexed.** Making a store whose `store.json` records an app adds
  an empty file named after the app's id to `~/Library/Application Support/wrappa/apps/`.
  It's one file each, so no two writers share a file. `wrappa store list` reads the index,
  then those apps' `stores/`. It never looks through other apps' folders, which macOS may
  protect. An entry for an app that's gone is harmless, as its folder is missing.

### Set-asides

`set-asides/` holds a record for each path in `contents/` that a launch's mount type has set
aside and not yet put back
([extensions/protocol/needs.md § "`set-aside`: moving a target's contents aside"](../extensions/protocol/needs.md#set-aside-moving-a-targets-contents-aside)).
It's made when first needed. The next launch reads it to put back what a crash left.

**A record is claimed before it's acted on**, as two launches of a store without
`--exclusive` hold no lock and may recover it at once:

1. A record is `<id>.json`. A launch recovering it renames it to
   `<id>.claimed-<pid>-<started>.json`, with its own process id and when that process
   started (`<seconds>-<microseconds>`, as macOS records it). Only one launch can make that
   rename, as the old name is then gone.
2. The launch that made it reads the record again, and checks that what was set aside is
   still there. If it's gone, it was put back already, and the record is just cleared.
3. It puts it back and clears the record. If it can't, it renames the record back to
   `<id>.json`, for a later launch.

A claim whose process isn't running was left by a launch that ended while recovering. So was
one whose process id now belongs to a process started at another time. The next launch claims
either again, the same way. Others' claims are left alone while their process runs.

## A store's lock file

The rules a `.wap` file's author relies on are in
[wrapp/stores.md § "How a lock is held"](../wrapp/stores.md#how-a-lock-is-held). This is how
`WrappaRuntime` keeps them (`StoreLock`, `StoreLocation`). A lock is a file, locked with
`flock`. Everything that uses a store takes its lock through `WrappaRuntime`, a launcher of
one's own included, so there's one implementation of what follows.

### The file and its link

The lock's file is in Application Support for every retention:

| Shared by `app-bundle-id` | Shared by `key` |
| --- | --- |
| `~/Library/Application Support/<app id>/locks/<key>` | `~/Library/Application Support/wrappa/locks/<key>` |

Cleaning tools sometimes empty `~/Library/Caches` while apps run. With the file there, a
waiter on the old file and a newcomer making a new one could both hold the lock. Here, only
a cache store's link is lost, and the link made again leads to the same file.

A store reaches its lock at `<store>/lock`, a symlink to the file. So whatever checks or
takes a store's lock opens one path, and `flock` follows the link to the one file that every
store using the lock shares.

- **A kept or cache store's link is relative**, so it survives the home folder being renamed
  or moved: `../../../../Application Support/wrappa/locks/<key>` from a cache store,
  `../../locks/<key>` from a kept one. A session store's is absolute, as `$TMPDIR` doesn't
  move with the home folder.
- **It never changes**: it follows from the declaration, and a store declared otherwise is
  refused.
- **A session store with `--exclusive` on its own has no lock file**, and no link. Only its
  own build or launch can reach it, so the lock is that process's own. With
  `--exclusive=<lock>`, it links to that lock as any store does, unless the `LOCK` has the
  store's own key and sharing, which is the same as `--exclusive` on its own.

### Making or opening a store

1. Check a `store.json` that's already there, so a store declared otherwise is refused
   before anything is added to it.
2. Add the app to the index, then make the lock's folder, the store's folder and its link. A
   maker that finds the link already made (`EEXIST`) uses it.
3. Take the lock, as below.
4. Make or check `contents/` and `store.json`, which is written with `O_EXCL`. A maker that
   finds one already written reads it and compares.

A folder that vanishes while a remove runs (`ENOENT`, `EINVAL` from APFS, or `ENOTDIR`) is
made again. A holder that took the lock after waiting makes the store again if it's gone, as
it may have been removed meanwhile.

### Taking, holding and releasing it

- **To take it**, open `<store>/lock` (its file made if it's missing, mode `0644`) and check
  it's the real file. Its `fstat` device and inode must match a `stat` of the lock's file,
  worked out from the lock's key and sharing, or taking it fails, naming both. A link leading
  elsewhere (`~/Library/Caches` a symlink to another volume) would otherwise make a second
  file, and a second holder. Then `flock(fd, LOCK_EX | LOCK_NB)`.
- **Taken**, the holder is written into it.
- **Refused**, the holder is read and reported: by a build once, as one of the builder's
  events, and by a launch in its log, again whenever the holder changes. It's tried again each second until the lock wait ends. A launch's never
  does.
- **To hold it, the file is kept open**, with close-on-exec set. A program the holder starts
  doesn't inherit it, so it can't hold the lock past the holder's own end (a `wineserver`
  that lingers). Within one build or launch, every step that needs it shares the one open
  file.
- **To release it, the file is closed**, or its process ends. The lock's file is never
  removed: a file removed while another opens it would let two holders each lock a different
  file.
- **To remove a store**, take its lock, rename the store's folder aside (to a hidden sibling,
  `.removing-<key>-<random>`, which is atomic), release the lock, then delete what was
  renamed. Its link goes with it, and the lock's file stays.

`fcntl` locks wouldn't do: they're released when the process closes *any* descriptor of the
file, which a library can do without the holder knowing.

### The holder

The holder is a JSON object written over the file's contents once it's locked, so whoever is
refused can name it:
`{"pid": 4182, "kind": "build" | "app", "app": "<app id>", "name": "<app name>", "since": "<time>"}`.

- `kind` is `"build"` for the builder, with `app` the id of the app being built, and `"app"`
  for a launch.
- `name` is the app's name, written when the holder knows it.
- `pid` is always the process holding the open file.
- `since` is written as RFC 3339 does (`2026-12-01T10:00:00+11:00`).

It's only a description. The lock is the `flock`: a file with a holder written in it and
nobody holding the lock is free, and names its last holder until the next writes over it.

**Something that takes the lock only for a moment**, to read or remove the store
(`wrappa store list` and `remove`, a module's tool), isn't a holder. It empties the file
rather than writing one, so a taker refused meanwhile isn't told of a holder that's gone.
