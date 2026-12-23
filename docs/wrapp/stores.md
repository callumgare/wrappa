# Stores

A **[store](../glossary.md#store)** is a named folder kept outside the app,
so what's in it survives a rebuild: a game's saves, a cache a build keeps, a
sign-in several apps share. A launch reads a store by its path, and build
steps mount one, except a kept store, which a build never reaches. The
builder never looks inside one.

```wrapp
# Beneath a Steel Sky: the person's saved games, kept outside the app.
STORE saves --key=com.example.beneath-a-steel-sky.saves

LAUNCH
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 \
      --savepath=${store.saves} --auto-detect
END
```

```wrapp
# modules/platform.wap, a game platform's module: one sign-in for every game using the same account
PARAM account --default=default
STORE sign-in --retention=cache --shared-by=key --key=com.example.platform.sign-in.${param.account} --exclusive
```

**Which retention do I want?**

| For | Retention | Lasts | A build can reach it |
| --- | --- | --- | --- |
| What the person makes: saves, settings | `keep`, the default | Until someone removes it | No, only a launch |
| What a build or launch can make again: downloads, shader caches | `cache` | Until macOS needs the space | Yes |
| Scratch space for one build or launch | `session` | Until that build or launch ends | Yes |

**Good to know**

- **A build never reaches a kept store.** A kept store holds what the person
  made, so nothing of theirs gets into an app built on their Mac. A build's
  own data goes in a `cache` or `session` store.
- Give every store a `--key`. Without one, the key is the store's name, so
  renaming the store leaves its data behind in the old folder.
- `${store.<name>}` is read only in a `LAUNCH` block. A build step mounts a
  store instead (`RUN --mount=type=store,source=<store>,target=<path>`).
- Apps share a store only when a `.wap` file says `--shared-by=key`, with a
  key it chose.

> **Familiar with Docker?** A store is like a named volume: data kept apart
> from the image, which survives a rebuild. A `cache` store mounted in a
> `RUN` does the job of `RUN --mount=type=cache`.

A `.wap` file declares its own stores, at the top level, in a stage or in a
`REGISTER` block, or names one a custom instruction returns
([A returned store](#a-returned-store)). What's below the declaration can
mount it, by its name, as any [handle](../glossary.md#handle) is named
([STORE](instructions.md#store), [LOCK](instructions.md#lock),
[Scope](blocks-and-scope.md#scope)).

<details>
<summary>Full rules: sharing, store keys, names and two declarations</summary>

- **Who shares one is said by `--shared-by`**: `app-bundle-id` or `key`.
  `app-bundle-id`, the default, is one store for each app id, so every
  build and copy of an app has the same one. `key` is one store for every
  app that declares its [store key](../glossary.md#store-key), so a
  platform module's sign-in serves every game that imports the module with the same account. Where
  the store is declared doesn't matter (an app's `.wap` file, a module, an
  instruction's body): apps share a store only when a `.wap` file says
  `--shared-by=key`, with a key it chose.
- **Its store key, `--key`, says which store it is**: which folder it's
  in, and which lock its `--exclusive` means
  ([Where each lives](#where-each-lives), [How a lock is held](#how-a-lock-is-held)).
  - **Shared by `app-bundle-id`, it defaults to the store's name.**
    `lint` warns about one with no `--key`, naming the key it falls back
    to, unless it's a session store: renaming a store with no key moves it
    to a new, empty folder, leaving its data behind, and two unrelated
    declarations with the same name share one.
  - **Shared by `key`, it's required**, and one without fails `lint`, so
    sharing between apps is always a key chosen on purpose. `lint` warns
    about one with no `.`, as these keys are one namespace for every app on
    the Mac: reverse DNS (`com.example.platform.sign-in.alice`) keeps them
    apart.
  - **It's ASCII letters, digits, `.`, `-` and `_`**, and doesn't start with
    `.`; anything else fails the plan, or `lint` when it's written out.
  - **It's case-insensitive**, and lower-cased for everything on disk
    (folders, lock files, `store.json`), so `Saves` and `saves` are one
    store, in `saves/`.
  - **It must be known when the build is planned**: written out, or an
    input, a const, or a param whose value is, never a state
    ([execution-model.md](../execution-model.md)). It decides the store's
    folder, its lock and the key of every step that reaches it.
- **A store is named in a `.wap` file by its name**, as anything is: its
  short name in the file that declares it, and through the module's
  [namespace](../glossary.md#namespace) elsewhere (`platform::sign-in`). Its
  key only says which folder it is, so renaming a store that has one keeps
  its data. The CLI names a store by its key ([cli.md § "wrappa store"](../cli.md#wrappa-store)).
- **Two declarations of one store**, which land on the same folder (the
  same retention, sharing and key), are one store if they declare it the
  same way (the same lock), and fail the plan, naming both, if they don't.
  `lint` warns about two from different files unless both give `--key`,
  which shows the sharing is meant, at the second.

</details>

<details>
<summary>Full rules: what a build may reach, mounting, store paths and snapshots</summary>

- **A build never reaches a kept store** (`--retention=keep`, the
  default): no step mounts one, seeds one, or reads a snapshot of one, and
  a mount of one fails the plan, and `lint`. A kept store holds what the
  person made (their saves, their settings), so nothing of theirs gets into
  an app built on their Mac, which they might share, and no build changes
  it. A launch seeds a kept store itself, with a step
  ([At launch](#at-launch)). A build's own data goes in a `cache` or
  `session` store.
- **"The store's folder" is its `contents/`** everywhere it's reached: a
  mount's link and its snapshot, `store://`, `${store.<name>}`, and a
  handler's `stores` need and its sandbox. Beside it are the store's lock
  and its recorded declaration, which no step reaches
  ([Where each lives](#where-each-lives)).
- **A step mounts a cache or session store with `--mount=type=store,source=<store>,target=<path>`**,
  or a [`MOUNT`](instructions.md#mount) for as long as several steps need it:
  the target is a link to the store's folder while the step runs, so what the
  step changes there it changes in the store, then the link goes. A target
  the tree has already is an error.
- **A store's path is `store://<store>/<path>`**
  ([paths.md § "`store://`"](paths.md#store)): its folder, or something
  in it. `ADD` reads one, and a mount's `source=` takes one
  (`source=store://sign-in/config`, a folder within the store), with the
  same lock, and the same part in the step's key, as a mount of the
  store. A kept store's path in a build fails the plan, as a mount of it
  does.
- **A handler that uses a store itself declares it** in its `stores` need,
  rather than having it mounted in its tree. Its sandbox reaches the
  store's folder, and writes it only if the need says so, with the same
  lock and the same part in the step's key as a mount
  ([extensions/extension-protocol.md § "What it needs"](../extensions/extension-protocol.md#what-it-needs)).
- **`snapshot`**, a word on its own among the mount's settings
  (`--mount=type=store,source=downloads,target=downloads/,snapshot`), leaves a clone of what the store holds at the target
  instead, so what the step changes there is thrown away.

</details>

<details>
<summary>Full rules: locks in a build, layer keys, the recorded declaration and session stores</summary>

- **A lock is held by a build while a step uses the store**, or while a
  `MOUNT` of it is in place, for the build's
  token, so another step of the same build shares it and another build or app
  waits. One that finds it taken says so (one of the builder's events, saying
  something else is using it), waits, and fails after the lock wait (30
  minutes, or `wrappa build --lock-wait`, or the [Swift API](../swift-api.md)'s equivalent,
  [cli.md § "wrappa build"](../cli.md#wrappa-build)), naming who held it.
- **A step that reaches a store has the store's identity in its key, and a
  fingerprint of what it holds**, so a layer made from another store, or
  from other contents, isn't restored ([building/layers.md](../building/layers.md)):
  - **Its identity** is its retention, its sharing, its key, and its app id
    when it's shared by `app-bundle-id`: what decides its folder. A build's
    session stores have no app id ([Where each lives](#where-each-lives)).
    So a step that reaches a store shared by app is keyed to that app, and
    its layer is never shared with another app's build.
  - **`rebuild-on-contents-change=false`** leaves the fingerprint out,
    keeping the identity: a step reaching a store whose changes don't change
    what it writes (a sign-in whose tokens are refreshed, a plugin cache)
    isn't run again each time they change. It's a setting of a store mount
    (`--mount`, `MOUNT`, a `bind` of a `store://` path, and a module's
    mount type whose source is a store), an option of `ADD store://…`, and part of a handler's `stores`
    need (`"rebuild-on-contents-change": false`), for any store a build
    can reach. `true` is the default: a step whose output does depend on
    the store gets stale layers restored without it.
- **A store's declaration is recorded beside it** (`store.json`). One
  declared otherwise later (another retention, sharing or lock) is refused,
  naming both: it fails the step that would use the store
  (`step-failed`), as only the store shows it. A store that changes gets a
  new key, or the old one is removed. Its lock is recorded as the lock's
  key and sharing, never a
  `.wap` file's name for a `LOCK`, so `--exclusive` and an
  `--exclusive=<lock>` whose `LOCK` has the store's own key and sharing are
  the same declaration.
- **A build's session stores are removed when it ends**, and a launch's
  when it ends, however it ends ([Where each lives](#where-each-lives)).

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `kept-store-in-build` | A build step reaching a kept store: a mount of one, its `store://` path, or a handler's need. |
| `store-key-needed` | A store or `LOCK` shared by key with no `--key`. |
| `bad-store-key` | A key that isn't ASCII letters, digits, `.`, `-` and `_`, or starts with `.`. |
| `session-shared-by-key` | A session store shared by key. |
| `store-declared-differently` | Two declarations of one store with different locks. |
| `lock-shared-differently` | A store shared by key whose `--exclusive=<lock>` names a `LOCK` shared by `app-bundle-id`. |
| `rebuild-without-store` | `rebuild-on-contents-change=false` where the source isn't in a store. |
| `wrong-context` | A `${store.<name>}` read outside a `LAUNCH` block. |
| `store-no-key` | A warning: a store shared by `app-bundle-id`, other than a session store, with no `--key`. |
| `store-key-no-dot` | A warning: a key shared by key with no `.` in it. |
| `store-in-two-files` | A warning: one store declared in two files, unless both give `--key`. |

</details>

## A returned store

A custom instruction can return a store, which the caller names with `AS`
([instructions.md](instructions.md)):

```wrapp
# Part of the wine module
REGISTER INSTRUCTION download-cache
  PARAM key --option
  RETURN STORE --retention=cache --key=${param.key}
END

# putty.wap, using it
WINE::DOWNLOAD-CACHE --key=com.example.putty.downloads AS downloads
RUN --mount=type=store,source=downloads,target=downloads/ ./fetch.sh
```

- **`RETURN STORE` must give `--key`**, and one without fails `lint`. The
  module gives the store's shape (retention, sharing, lock) and its key, and
  the caller's `AS` name is only its name in the caller's file. A module
  that gives each caller a store of its own takes the key, or part of it,
  as a param, as above.
- **It's declared where the caller names it**, as a `STORE` written there
  would be, and recorded beside it by that declaration.

## At launch

A launch changes nothing in the app, as it's signed: wrappa's own mounts,
which place a store in the app, aren't taken there
([LAUNCH](instructions.md#launch)). A module's mount type usable at
launch, whose target is outside the app, may take any store as its
source (`source=store://saves`, a Wine prefix's link to the person's
saves). Otherwise a launch reaches a store through its folder:

```wrapp
STORE saves --key=com.example.beneath-a-steel-sky.saves
LAUNCH
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --savepath="${store.saves}" \
      --path=Resources/bass-cd-1.2 --auto-detect
END
```

**Good to know**

- **Only the stores a launch reads are the launch's**: the launcher makes,
  checks and locks those before the first step, and no others. A cache store
  only the build uses never holds up opening the app.
- A launch seeds a store itself, with a step that copies from the app.

<details>
<summary>Full rules: making, checking and locking a launch's stores</summary>

- **`${store.<name>}` is the store's folder** (its `contents/`), an absolute
  path on the Mac the app is opened on ([Where each lives](#where-each-lives)). It's read
  only in a `LAUNCH` block, when the app reaches it, as a state is; read in a
  build, it fails the plan, as a build step mounts a store instead. A
  module's is `${wine::store.<name>}`.
- **A store a launch reads is the launch's**, whether by `${store.…}`, a
  `store://` path, or a handler's `stores` need: before its first step, the
  launcher makes each one that doesn't exist yet, empty, and checks the
  declaration of each that does. The plan marks these
  ([building/planning.md § "Its schema"](../building/planning.md#its-schema),
  `stores[].launch`), and **only these are the launch's**: a store only the
  build uses is neither made, checked nor locked when the app is opened, so
  a cache store a build keeps never holds up rebuilding the app while it
  runs.
- **A store declared otherwise fails the launch**, naming both
  declarations, before anything starts: the error names the store's key,
  what its `store.json` records and what the launch declares. The launcher
  checks every store the launch reads before it takes any lock.
- **This is whatever the launch's form**: the launcher makes, checks and
  locks each store `launch.json` marks, before a one-program launch's
  program as before a block's first step, though the planner marks none
  for a one-program `LAUNCH`, which reads no store.
- **Their locks are taken before the first step, all of them**, in their
  keys' order ([How a lock is held](#how-a-lock-is-held)), and held until
  the launch ends, being released before the launcher exits. A lock another
  holds is waited for without end, each refusal named with its holder in
  the launch's log, until the person quits
  ([app-runtime.md § "Before the first step"](../app-runtime.md#before-the-first-step)).
- **A launch seeds a store itself**, with a step, from what the build put
  in the app: a build never reaches a kept store, and one it could reach
  would be on the Mac that built the app, which needn't be the one it's
  opened on.

</details>

## Where each lives

The builder and the app work out where a store is the same way, so they
agree. `<app id>` is the app's bundle id, and `<key>` the store's key,
lower-cased. A store shared by one app is in that app's own folders, and
only one shared by key is in wrappa's:

| Retention | Shared by `app-bundle-id` | Shared by `key` |
| --- | --- | --- |
| `keep` | `~/Library/Application Support/<app id>/stores/<key>/` | `~/Library/Application Support/wrappa/stores/<key>/` |
| `cache` | `~/Library/Caches/<app id>/stores/<key>/` | `~/Library/Caches/wrappa/stores/<key>/` |
| `session`, a build's | `$TMPDIR/wrappa/sessions/<session>/stores/<key>/` | A session store is never shared by `key` |
| `session`, a launch's | `$TMPDIR/<app id>/sessions/<session>/stores/<key>/` | |

`<session>` is the build's or launch's own. A build belongs to wrappa, so its
session stores are in wrappa's folder; a launch is the app running, so its
are in the app's.

<details>
<summary>Full rules: a launch's session folder</summary>

**A launch's [session](../glossary.md#session)** is named by a new UUID
each time the app is opened. Its folder, `$TMPDIR/<app id>/sessions/<session>/`,
holds its session stores under `stores/`, and beside them what else lasts
only as long as the launch: its processes' output files
(`${process.<name>.stdout}` and the rest,
[states-and-signals.md § "Watching a process"](states-and-signals.md#watching-a-process)),
and `session.lock`, which the launcher holds with `flock` while the launch
runs.

- **It's removed when the launch ends**, however it ends: by itself, by a
  failure, or by a quit.
- **One a launch couldn't remove** (the launcher was killed, or the Mac
  lost power) is removed by the app's next launch, which removes each
  session folder whose `session.lock` no one holds before it makes its own.
  One with no `session.lock` is removed too, as nothing holds a lock that
  isn't there: a launch's own folder appears under its name only once its
  lock is held.

</details>

A store's folder holds these:

```text
<key>/
  contents/     the store's folder, as everything that reaches the store sees it
  lock          its lock, a link (How a lock is held); only if it's --exclusive
  store.json    its recorded declaration
  set-asides/   what a launch's mount set aside in contents/ and hasn't put back yet
```

<details>
<summary>Full rules: store.json, set-asides, and the folders around a store</summary>

- **`store.json`** records the declaration, so a program that has only
  the store (a caller's own launcher) can check and lock it:
  `{"format": "wrappa-store/1", "key": "<key>", "retention": "keep" | "cache" | "session", "shared-by": "app-bundle-id" | "key", "app": "<app id>" | null, "lock": {"key": "<key>", "shared-by": "app-bundle-id" | "key"} | null}`.
  `app` is the app id for a store shared by `app-bundle-id`, and `null`
  for one shared by `key` and for a build's session store, which has no
  app id; `lock` is `null` for a store without `--exclusive`.
- **`set-asides/`** holds a record for each path in `contents/` that a
  launch's mount type has set aside and not yet put back, so the next
  launch can put it back after a crash
  ([extensions/extension-protocol.md § "`set-aside`: moving a target's contents aside"](../extensions/extension-protocol.md#set-aside-moving-a-targets-contents-aside)).
  It's made when first needed, and is empty, or missing, while nothing is
  set aside.
- **A record is claimed before it's acted on**, as
  two launches of a store without `--exclusive` hold no lock and may
  recover it at once. A record is `<id>.json`; a launch recovering it
  renames it to `<id>.claimed-<pid>-<started>.json`, its own process id
  and when that process started (seconds and microseconds, as macOS
  records it), a rename only one launch can make, as the record's old
  name is gone once it's made. Only the launch whose rename succeeded goes
  on. It reads the record again, checks again that what was set aside is
  still there (gone, it was put back already, and the record is just
  cleared), puts it back and clears the record. If it can't put it back,
  the record is renamed back to `<id>.json`, for a later launch. A claim whose process
  isn't running, or is a later process given the same id (it started at
  another time), was left by a launch that ended while recovering, and is
  claimed again the same way by the next launch that reads the folder.
  Others' claims are left alone while their process runs.
- **Nothing a key could be named shares a level with a store's own
  files**, and a step is given `contents/` only, so it can't reach the lock
  or the declaration.
- **The `stores/` level** keeps wrappa's folders apart from what the app's
  own program writes in its folders: a program run in the launcher's place
  ([app-runtime.md § "Another executable"](../app-runtime.md#another-executable))
  has the app's bundle id, so macOS points it at the same ones.
- **An app id of `wrappa` is refused**, so an app's folders are never the
  ones stores shared by key use.
- **Each app with a store is indexed**: whatever makes a store shared by
  `app-bundle-id` (the builder, the launcher, `WrappaRuntime`) adds an
  empty file named after the app's id to
  `~/Library/Application Support/wrappa/apps/`, one file each, so no two
  writers share a file. `wrappa store list` reads the index, then those
  apps' `stores/`, and never looks through other apps' folders, which macOS
  may protect. An entry for an app that's gone is harmless: its folder is
  missing.

</details>

`wrappa store list` shows the kept and cache stores on the Mac, with their
sizes and whether one's lock is held; `wrappa store remove <key>` removes
one, with `--app <id>`, `--all-apps` or `--shared` saying whose. A store whose
lock is held is left alone, and one without `--exclusive`, having no lock,
is removed even while something uses it ([cli.md](../cli.md)). Clearing
the layer cache leaves stores alone.

## How a lock is held

A lock is a file, locked with `flock`, so the builder, a built app, and a
caller's own launcher that runs the app instead
([app-runtime.md § "Another executable"](../app-runtime.md#another-executable)) all hold the same one, and any of them
can implement it. This is the whole of it; something that holds a lock any
other way can corrupt a store another is using.

**Good to know**

- **Every program that takes a store's lock must follow the steps below
  exactly**: open `<store>/lock`, check it's the real file, then `flock` it.
- A lock is named by a key, as a store is, so stores with one key and
  sharing are locked together.
- A held lock is waited for: up to 30 minutes in a build (`--lock-wait`), and
  without end in a launch.
- Locks work on a local disk only. A home folder on a network volume isn't
  supported.

> **Not yet supported:** a home folder, or `$TMPDIR`, reached through a
> symlink. A store's lock is then refused.

<details>
<summary>Full rules: lock files, links, taking, holding and releasing a lock</summary>

- **A lock is named by a key**, as a store is, and belongs to no one store:
  every store and `LOCK` with the same key, shared the same way, uses the
  same lock, whatever their retention. `--exclusive` on its own is the lock
  with the store's own key, shared as the store is; `--exclusive=<lock>`
  names a [`LOCK`](instructions.md#lock), which takes `--shared-by` and
  `--key` as a store does. A kept store and a cache store with one key are
  locked together: giving them one key asks for it.
- **A store shared by `key` has a lock shared by `key`**: every app's
  declaration reaches the one folder and its one link, so the lock can't
  be each app's own. `--exclusive=<lock>` naming a `LOCK` shared by
  `app-bundle-id` on such a store fails the plan, and `lint`.
- **Its file** is in Application Support for every retention:

  | Shared by `app-bundle-id` | Shared by `key` |
  | --- | --- |
  | `~/Library/Application Support/<app id>/locks/<key>` | `~/Library/Application Support/wrappa/locks/<key>` |

  Cleaning tools sometimes empty `~/Library/Caches` while apps run; with
  the file there, a waiter on the old file and a newcomer making a new one
  could both hold the lock. Here, only a cache store's link is lost, and
  the link made again leads to the same file.
- **A store reaches its lock at `<store>/lock`**, a symlink to the lock's
  file, so whatever checks or takes a store's lock opens one path, and
  `flock` follows the link to the one file every store using the lock
  shares. A store without `--exclusive` has none.
  - **The link is relative** (`../../../../Application Support/wrappa/locks/<key>`),
    so it survives the home folder being renamed or moved. A kept store's
    is relative too, the same form from its own depth
    (`../../locks/<key>`, as its lock is in the same app's or wrappa's
    folder); a session
    store's is absolute, as `$TMPDIR` doesn't move with it.
  - **It never changes**: it follows from the declaration, and a store
    declared otherwise is refused.
  - **A session store with `--exclusive` on its own has no lock file**:
    only its own build or launch can reach it, so the lock is that
    process's own, and isn't shared with a kept or cache store of the same
    key. With `--exclusive=<lock>`, it links to that lock as any store
    does.
- **To make or open a store**: check a `store.json` that's already there
  first, so a store declared otherwise is refused before anything is added
  to it (no link). Then make the lock's folder, then the store's folder and
  its link, trying again if a folder vanishes (`ENOENT`) while
  a remove runs; a maker that finds the link already made (`EEXIST`) uses
  it. Take the lock (below), then make or check `contents/` and
  `store.json`, which is written with `O_EXCL`: a maker that finds one
  already written reads it and compares. A holder that took the lock after
  waiting checks the store again, and makes it if it's gone, as it may
  have been removed meanwhile.
- **To take it**: open `<store>/lock` (made if it's missing, mode
  `0644`), then check it's the real file. Its `fstat` device and inode must
  match a `stat` of the lock's file, worked out from the lock's key and
  sharing (as the declaration gives them, or `store.json` records them for
  a program that has only the store), or taking it fails, naming both. A
  link leading elsewhere (`~/Library/Caches` a symlink to another volume)
  would otherwise make a second file, and a second holder. Then
  `flock(fd, LOCK_EX | LOCK_NB)`. Taken, write the holder (below) into it.
  Refused, read the holder, report it (one of the builder's events, or a
  line in a launch's log), and
  try again each second, until the lock wait ends: a build's 30 minutes, or
  what `--lock-wait` says; a launch's never.
- **To hold it, keep the file open**, with close-on-exec set, so a program
  the holder starts doesn't inherit it and hold the lock past the holder's
  own end (a `wineserver` that lingers). Within one build or launch, every
  step that needs it shares the one open file.
- **The locks a step takes at once are taken in their keys' order**, as
  are a launch's before its first step (by key, then sharing,
  `app-bundle-id` first). They're taken one at a time: each is waited for
  until it's taken before the next is tried, so two builds whose steps need
  the same locks never each hold one the other waits for. Two stores with
  the same lock share the one open file, so it's taken once. A `MOUNT`
  holds its store's lock while later steps take others, which no order can
  cover: two builds that each keep one store mounted while a later step
  uses the other's wait for each other until a lock wait ends. `.wap` files
  that keep one locked store mounted while a step uses another avoid it by
  reaching the two in the same order.
- **To release it, close the file**, or end. The lock's file is never
  removed: a file removed while another opens it would let two holders
  each lock a different file. The holder written in it stays until the
  next holder writes over it, or something taking it for a moment empties
  it (below): with nobody holding the lock, it names the last holder.
- **To remove a store**: take its lock, rename the store's folder aside
  (to a hidden sibling, `.removing-<key>-<random>`, which is atomic), release
  the lock, then delete what was renamed. Its link goes with it; the lock's
  file stays.
- **The holder** is a JSON object written over the file's contents once it's
  locked, so whoever is refused can name it:
  `{"pid": 4182, "kind": "build" | "app", "app": "<app id>", "name": "<app name>", "since": "<ISO 8601 time>"}`,
  `since` written as RFC 3339 does (`2026-12-01T10:00:00+11:00`).
  `kind` is `"build"` for the builder, with `app` the id of the app being
  built, and `"app"` for a launch; `name` is the app's name, written when
  the holder knows it; `pid` is always the process holding the open file. It's only a description. The lock is the `flock`: a file with a holder
  written in it and nobody holding the lock is free.
- **Something that takes the lock only for a moment**, to read or remove
  the store (`wrappa store list` and `remove`), isn't a holder: it empties
  the file rather than writing one, so a taker refused meanwhile isn't told
  of a holder that's gone.
- **Not `fcntl` locks**: they're released when the process closes *any*
  descriptor of the file, which a library can do without the holder
  knowing.
- **On a local disk only**: `flock` isn't reliable on a network volume, so a
  home folder on one isn't supported.

</details>
