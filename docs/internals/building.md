# The builder

For people working on wrappa: how a build runs, beneath what the
[Reference](../building/planning.md) promises, and how the stores it shares with launches are
kept on disk. The code is the truth; this page explains why
it's built as it is.

## The build's output, drawn from its events

`wrappa build` draws its progress table from the builder's events alone. The events are
specified in [formats/events.md § "The builder's events"](../formats/events.md). The table is
only described, in [cli/build.md § "Progress"](../cli/build.md#progress): its exact layout is
the code's in `cli/Sources/wrappa/BuildTable/`, and its golden files' in
`cli/Tests/wrappaTests/GoldenText/`.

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

## Layer keys

What's in a step's key, as an author relies on it, is in
[building/what-builds-keep.md § "What makes a step run again"](../building/what-builds-keep.md#what-makes-a-step-run-again).
`KeyWorker` works keys out, as the SHA-256 of their inputs' JSON.

- **Every key holds its parent's**, the key before it. A stage's first step's
  parent is the last key of the stage it's built `FROM`, an empty tree's key,
  or, for `FROM <path>`, a key made from the folder's fingerprint.
- **A download's `headers` are left out** of an execute step's needs in its
  key, as they say how it's fetched, not what. A URL it didn't pin is in its
  needs only, as a `RUN`'s request is in its command.
- **A registered handler that's a block** is in the key as its steps are,
  planned. A command runner's steps are in it as an execute step's calls are:
  each with its sources, stores and programs.
- **What a path scheme's program resolved is keyed on the program**, by its
  hash, as its answer may change with it. That's why one that only resolves a
  path counts.
- **An `ADD` that unpacks holds every registered unpacker that could unpack
  each level**, newest first, rather than which one does. Which one does
  follows from them and the archive, which the key holds already. So the key is
  the same whether it's chosen while planning or when built, and a layer kept
  by a build that chose it when built is restored by one that chose it while
  planning.
- **An unpacker's program is in the key with the request context it's asked with.** Its
  folder is written from the `.wap` file's folder (`.`, `modules/zstd`), and in
  full only when it's outside it, so where the project is doesn't change that
  part of the key.
- **Fingerprinting a store doesn't take its lock**
  ([A store's lock file](#a-stores-lock-file)).

### The hash cache

A file or folder is hashed again only when it has changed. The hash cache,
beside the layer cache, keeps each file's hash by its device, inode, size, mode,
and modification and change times. It keeps each folder's by the same of every
entry beneath it. The change time shows a change of contents or mode even with
a modification time put back.

### An allowed path's entries

An allowed path's hash (`SourceHashing.allowedHash`) isn't the published folder
checksum. Each entry beneath the path is in it on its own, by its path and kind,
so one that can't be read never hides a change to the rest:

- a file by its hash and whether its owner may run it, a link by its target, a
  folder by its name;
- a file wrappa can't read by its size, mode and modification time, and a
  folder it can't list by the same;
- a special file (a FIFO, a socket, a device) by its kind alone, as reading one
  could wait forever or never end.

What's left out, wherever it is beneath the path
([building/what-builds-keep.md § "An allowed path's hash"](../building/what-builds-keep.md#an-allowed-paths-hash)),
is known so:

- **an app wrappa built** is a folder ending `.app` that holds
  `Contents/Resources/wrappa/launch.json`;
- **an app being staged** is `.<app name>.wrappa-staging-<build id>`, beside its
  destination ([swift-api.md § "Staging"](../swift-api.md#staging)). The
  destination is left out too;
- **wrappa's caches** are the layer cache, the hash cache, staging and the
  download cache.

### Finding a script's interpreter

The tree a step starts from is fixed by the key before it, so a script's
shebang is a fact of that key, and planning finds it without running anything:

1. **The interpreter record**, beside the layer cache, maps the key before and
   the script's path to its shebang. If it's there, the interpreter is resolved
   on this Mac, and the keys carry on.
2. **Otherwise, the layer at that key**, if one was kept, is read for the
   shebang.
3. **Otherwise, the step's source**, if an `ADD` of a file of the Mac's put the
   script there and nothing since could have changed it, is read.
4. **Only when none of these knows** does the key wait until the build reaches
   the step, and reads the script in its tree.

What's found is recorded. A plan reads the hash cache and the interpreter
record, to work out its keys, but writes neither, and nor does a build with
`--cache off`: only a build keeping layers does.

## A layer's folder

`LayerStore` keeps each layer in `~/Library/Caches/wrappa/layers/<key>/`: its
tree, a record of its key's inputs, its size and when it was made, and a file
whose modification time is when a build last used it.

- **A layer is made beside the cache, then renamed into place** under an
  exclusive lock on its key. A build restoring one holds a shared lock on the
  key, which pruning, taking it exclusively without waiting, skips.
- **Restoring clones the tree** with `clonefile`, and copies it where it can't
  (across volumes).

## Why a step ran

The reasons, and when each is given, are in
[building/what-builds-keep.md § "Why a step ran"](../building/what-builds-keep.md#why-a-step-ran).
This is how `Builder+Why.swift` finds one.

### The record of the step after each key

- **Each step that runs is recorded** under the key before it (its
  parent's key), together with the built
  `.wap` file's real path, the target and the stage's name in the run
  order. The record holds the step's own key, its key's inputs, and its
  statement's planned text: its `display` with its run's values in place
  ([formats/plan.md § "Content and spans"](../formats/plan.md#content-and-spans)),
  and the values themselves, so a `${…}` that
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
- **The record is kept beside the layer cache**, and pruned with it. A build
  with `--cache off` neither reads nor writes it.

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

## Run keys

A statement worked out while planning, such as an `IF` or a `FOR`, has no layer key. It
has a run key, which tells a later build whether it's unchanged. The spec is
[building/what-builds-keep.md § "Statements unchanged since an earlier build"](../building/what-builds-keep.md#statements-unchanged-since-an-earlier-build).

- **A statement's `unchanged` is known when it's reported.** The builder sets
  `unchanged` and `cache-miss-reason` in its walk of statements and stages.
  The restore point `openStage` chooses decides what's restored before the
  stage starts. A deeper restore only turns a step that would run into one
  restored.
- **No extra rule says which statements change later ones.** A statement
  whose change reaches a step's key makes that step run, and the steps' keys
  carry it on. One worked out while planning changes those after it, until the
  next step, as their run keys hold it.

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
([formats/plan.md § "The run order"](../formats/plan.md#the-run-order)). Where it was written (its file, line and
column) isn't in it, so a comment added above it changes nothing.

### The record of run keys

- **A build records the run key of every statement worked out while
  planning that it reaches**, with when it last reached it, as it ends, so
  two builds of a file at once never count each other's. A statement is
  unchanged when its run key is in the record and every step before it in
  its chain was restored.
- **The record is kept beside the layer cache** (`LayerStore`), and pruned
  with it. Each run key is a file named by its hash, whose modification time is
  when a build last reached it. One no build has reached for as long as an
  unused layer is kept (30 days) is removed, and `wrappa clean layers` removes
  every one.
- A build with `--cache off` neither reads nor writes it.

## The download cache

What an author or a caller relies on is in
[building/what-builds-keep.md § "The download cache"](../building/what-builds-keep.md#the-download-cache).
This is how `DownloadCache` and `Downloader` keep it.

- **The shared folder is writable by everyone, with the sticky bit set** (as
  `/tmp` is), so any account can add a file but only the one that added it can
  remove it. Each file is readable by every account. The account's own folder is
  used where the shared one can't be made or written, is a link, or can be
  written by others without the sticky bit, and for a file that didn't match its
  hash in the shared one.
- **A file an account added itself is taken to be what its name says**, so
  someone who changes one on purpose (to test something) gets what they asked
  for. The exception is a file with another name (a hard link, which another
  account could make) or in a folder another account owns (which could rename
  it): it's checked as another account's is.
- **A file another account added is cloned first**, and the clone hashed and
  used, so a change its owner makes after the check can't reach the build. Each
  account remembers which files it has checked, so a file is hashed once for
  each account that uses it.
- **A file is downloaded beside the cache** under a name of its own, checked,
  then moved into place in one step. A file already in place is never replaced:
  a build that finds one has appeared while it downloaded keeps that one and
  throws its own away.
- **A download in progress holds a lock on its hash.** The build holding it
  writes its holder into the lock's file, in the form a store's lock's
  [holder](#the-holder) takes: `pid`, `kind` `"build"`, `app`, `name` and
  `since`. A build that can only read the lock's file, as another account made
  it, writes no holder. A waiting build names a holder only while that holder's
  process is still running, so one left in the file by an earlier build is never
  named.
- **An interrupted download is resumed with `Range`** where the server allows
  it, asking with `If-Range` for the same file (its ETag or Last-Modified), and
  taking only a part that starts where the download ended. Otherwise it starts
  again. A download that isn't pinned is resumed only where the server names the
  file so, as no hash would catch two files joined together. Files are asked for
  as stored (`Accept-Encoding: identity`).

## The builder's revision

A layer key holds the builder's revision
([building/what-builds-keep.md § "Layers"](../building/what-builds-keep.md#layers)).
The revision must change with any of wrappa's code, the builder's and the
planner's included, or a fixed bug's layers would still be restored.

`Scripts/rebuild-revision` writes a hash of `Package.swift` and everything
under `Sources/`, but the DocC catalogs, dotfiles and the revision file itself, into `Sources/Wrappa/BuilderRevision.swift`, and a test fails
while it's stale. It's kept apart from the launcher's revision, so a builder
change doesn't need the launcher rebuilt. `Scripts/format` and
`Scripts/rebuild-launcher` run it.

It's one revision for all of wrappa, not one for each instruction. That's
coarser than the spec allows: any change to wrappa makes every old layer
unrestorable.

## Signing the app

What a build signs, and with which entitlements, is in
[cli/build.md § "Signing"](../cli/build.md#signing). `Signing` runs `codesign` on each file,
deepest first, and `MachOSignature` says which files an ad hoc build may leave as they are.

- **Signing rewrites a file**, so it stops sharing its blocks with its APFS clones in other
  apps and layers. For Wine's programs and libraries that's hundreds of megabytes in each
  app. So an ad hoc build leaves a file that already has what it would be given.
- **A program is left when it's signed ad hoc with exactly the entitlements it would be
  given**: none, when it would be given none.
- **A library is left whoever signed it.** It's given no entitlements, and an ad hoc app's
  programs have no hardened runtime, so they load a library signed by anyone (Wine's have
  wine-mac-builds' Developer ID).
- **What a file has is read from its own Mach-O signature**: its code directory's flags and
  its entitlements, alike in every architecture of a universal file. One the linker alone
  signed counts as not signed, as it can carry no entitlements.
- **Whether its signature still matches is checked in-process**, with the Security framework.
  A file a `RUN` or an `EDIT` changed since it was signed is signed again, as macOS would
  refuse it.
- **The app's executable and the app are always signed**, and a `--sign` build leaves nothing
  as it is.
- **A bundle wrappa adds itself**, which is signed with no entitlements, is known by its
  bundle identifier, which starts `cafe.cals.wrappa.`.

## Staging

Where a built app waits to be installed, and what a caller relies on, is in
[swift-api.md § "Staging"](../swift-api.md#staging). The code is `Staging.swift`,
`StagedApp.swift` and `Installing.swift`, in `Sources/Wrappa/`. A build has up to three things
on disk, each under `~/Library/Caches/wrappa/` or the caller's own caches folder:

| Path | Is |
| --- | --- |
| `builds/<build id>/` | Its trees, beside the layers, so restoring one is a clone. Removed when the build ends. |
| `staging/<build id>/` | Its staging folder, when it has no destination. With one, it's `.<app name>.wrappa-staging-<build id>/`, beside the destination. |
| `staging-index/<build id>` | A file holding the path of its staging folder. It's also the staging's lock. |

- **The index finds a staging folder beside a destination**, which could be
  anywhere. Its entry is written before either folder is made, and removed with the
  staging folder.
- **The entry is held with `flock`** for as long as the build or its `StagedApp` lives, so
  the kernel lets go of it however the process ends. One whose lock is free is abandoned.
  The build's `builds/` and `staging/` folders go with it, and the folder it names.
- **An entry that's empty, or under 5 seconds old, is left alone**, as it may be a build's
  that hasn't locked it yet.
- **A folder with no index entry is abandoned too**, in `builds/` or `staging/`, when it's
  named as wrappa names a build's (a lowercase UUID) and is at least a minute old.
- **`Wrappa.init` removes nothing on its caller's thread.** It renames an abandoned
  `staging/` folder aside, into `removing/`, and the rest is done in the background. What
  the build left running is stopped before its `builds/` folder is renamed too
  ([When wrappa ends mid-build](sandbox-and-processes.md#when-wrappa-ends-mid-build)).
- **A folder beside a destination is removed with its entry's lock held**, and the entry
  after it. So one that a process ending first didn't finish is found again by the next
  `Wrappa.init`.
- **An app is swapped into place with `renamex_np`'s `RENAME_SWAP`.** On a volume that can't
  swap, it's `FileManager.replaceItemAt`, which isn't one step.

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
