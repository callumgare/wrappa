# A launcher of your own

An app built with [`APP --executable`](wrapp/instructions/app.md) has
that program as its executable, and no launcher of wrappa's. It runs when the app is
opened, and the app is whatever it does. This page is for a
[caller](glossary.md#caller) writing one: how it reaches the app's
[stores](glossary.md#store) as wrappa's own launcher would.

```wrapp
APP --executable=MacOS/my-launcher \
    --store=saves --store=wine::prefix-data --store=wine::temp --store=wine::gstreamer
```

- **Its stores are the program's to make, check and lock**, through the
  package's `WrappaRuntime` product ([WrappaRuntime](#wrapparuntime)).
- **Everything else is the program's own**: its windows, its log, starting
  programs, a save warning, cleaning up.
- **The app records its stores.** wrappa writes the app's `launch.json` as in
  any app, its `launch` `null`
  ([formats/plan.md § "Its schema"](formats/plan.md#its-schema)). It holds the stores the
  build uses, and those the `.wap` file names with `APP --store`.

For Wine and Rosetta, the package has libraries that do what wrappa's launch
does ([Wine and Rosetta](#wine-and-rosetta)).

## WrappaRuntime

A small public product, with no planner and no AppKit. It finds a store's
folder, checks the declaration the store was made with, and takes, holds and
releases its [lock](glossary.md#lock). wrappa's builds and its launcher do
the same through it, so they and the program agree.

```swift
import WrappaRuntime

// by its key, retention, sharing and lock, which the program gives itself
// (STORE saves --key=com.example.beneath-a-steel-sky.saves --exclusive)
let saves = try StoreLocation(
  app: bundleID, key: "com.example.beneath-a-steel-sky.saves", retention: .keep, sharedBy: .appBundleID,
  lock: StoreLockKey(key: "com.example.beneath-a-steel-sky.saves", sharedBy: .appBundleID))
// or by its name in the .wap file, looked up in what the app records
let signIn = try StoreLocation(app: appURL, named: "platform::sign-in")
try saves.prepare()   // checks its recorded declaration, and makes its folder ready for the lock
let lock = try await StoreLock.take(for: saves, holder: .app(bundleID))
defer { lock.release() }
try saves.complete()  // holding the lock, makes or checks what's in the folder
```

- **Locks and stores are taken through `WrappaRuntime`, never by a store's
  files.** How a lock and a declaration are kept on disk isn't a contract. A
  program that locks a store another way can corrupt one a build is using.
- **A store is found by its key, retention, sharing and lock.** The lock is
  its key and sharing, or none for a store without `--exclusive`.
- **Or by its name**, with `StoreLocation(app:named:)`, which reads those from
  what the app records. The record holds each store's
  [store key](glossary.md#store-key) as the build worked it out, so a program
  needn't repeat a key the `.wap` file made from an input or a module's param.
- **Only a recorded store is found by its name**: one the build uses, or one
  the `.wap` file names with [`APP --store`](wrapp/instructions/app.md). Any
  other name fails, saying so, though the store may exist. A session store
  can't be named, as nothing makes or removes a session for the program.
- **A name is written as the `.wap` file names the store**: `saves` for one
  of its own, and through a module's namespace for a module's
  (`wine::prefix-data`, `platform::sign-in`).
- **The store's folder**, `contents` of its `StoreLocation`, is where
  [wrapp/stores.md § "Where each lives"](wrapp/stores.md#where-each-lives)
  says. It's made if it's missing.
- **A store declared otherwise than it was made is refused**, as wrappa's
  launcher refuses it.
- **A lock is held for as long as the program uses the store**, so a build and
  the app never use one at once
  ([wrapp/stores.md § "How a lock is held"](wrapp/stores.md#how-a-lock-is-held)).
- **`StoreLock.take` waits without end** while another holds the lock, trying
  each second, so the program should show that it's waiting. `onWaiting:` is
  told the holder once, as the wait starts. `wait:` limits the wait: it then
  throws `LockTimedOut`, with the holder. Cancelling the task ends it too.
- **To try without waiting**, `StoreLock.tryTake(for:holder:)` gives `.taken`
  or `.refused`, with the holder. `StoreLock.state(of:)` says whether a lock
  is held, and by whom, without keeping it.
- **Any other failure of a store or its lock is a `StoreError`**, with a
  `message` and a `kind`, extensible as `WrappaError`'s codes are:

  | `kind` | When |
  | --- | --- |
  | `declared-otherwise` | the store was made with another declaration, or its record can't be read |
  | `unrecorded` | the app records no store of that name |
  | `no-lock` | the store has no lock to take |
  | `lock-elsewhere` | the store's link to its lock leads somewhere else |
  | `invalid` | a key or app id breaks the rules, or the declaration can't be |
  | `failed` | a file operation failed |

- **A store without a lock is only made**, with `make()`, which does what
  `prepare()` and `complete()` do. `StoreLock` refuses one.
- **Taking a lock for a moment**: `StoreLock.tryTakeForAMoment(for:)` tries
  once to take the lock of a store that's there, to read or change what's in
  it. The program isn't then named as the lock's holder to others that wait. It makes nothing of
  the store, so one whose lock was never made fails, naming it.
  The wine module's tools take `prefix-data`'s lock this way
  ([modules/wine/prefix.md § "Tools"](modules/wine/prefix.md#tools)).

> **Not yet supported:** a home folder, `~/Library/Caches` or `$TMPDIR`
> reached through a symlink. A store's lock is then refused.

How a store and its lock are kept is in
[internals/building.md § "A store's lock file"](internals/building.md#a-stores-lock-file).

## Wine and Rosetta

- **For Wine**, `WineKit` opens the session wrappa's launch would and runs
  programs in it, and `WineHostKit` shows their windows as the app's own
  ([modules/wine.md § "A caller's own launcher"](modules/wine.md#a-callers-own-launcher)).
  `WineKit`'s article
  [*A caller's own launcher*](../Sources/WineKit/WineKit.docc/OwnLauncher.md)
  has an example launcher.
- **For Rosetta**, `RosettaKit` checks for it and has macOS offer it
  ([modules/rosetta.md § "A caller's own launcher"](modules/rosetta.md#a-callers-own-launcher)).
  `WineKit` doesn't check for Rosetta itself, so a launcher that runs Wine
  does this first.
