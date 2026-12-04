# Stores

A **[store](../glossary.md#store)** is a named folder kept outside any app,
which a launch reads by its path and build steps mount, a kept one never:
a game's saves, a cache a build keeps, a sign-in several apps share. The builder never looks
inside one. A Wrappfile declares its own, at the top level, in a stage or in
a `REGISTER` block, or names one a custom instruction returns
([A returned store](#a-returned-store)), and what's below the declaration can
mount it, by its name, as any [handle](../glossary.md#handle) is named
([STORE](instructions.md#store), [LOCK](instructions.md#lock),
[Scope](blocks-and-scope.md#scope)).

```dockerfile
# modules/steam.wrappfile
MODULE com.example.steam
LOCK steam --shared-by=module
STORE sign-in --shared-by=module --exclusive=steam

# Wrappfile
STORE saves
```

- **Who shares one is said by `--shared-by`**: `app`, the default, one store
  for each app id; or, for a module's store, `module`, one for every app
  that uses the module, so a Steam module's sign-in serves every game that
  imports it. Only a module, which states its id with
  [`MODULE`](instructions.md#module), can share a store this way, so apps
  share one only through a module made for it, never by happening to use
  the same name. Two modules that must share a store import a third that
  declares it.
- **A store's [owner](../glossary.md#owner) is what it belongs to, and
  never changes by accident**:
  - **a Wrappfile's own store**, shared by `app`, is owned by `app`, so its
    full name is `app::saves`;
  - **a module's**, shared by `app`, is owned by the module's id, which the
    module states with [`MODULE`](instructions.md#module)
    (`com.example.wine::prefix-cache`), whatever name the importer gives the
    module, so renaming an import keeps its stores;
  - **one shared by `module`** is owned by the module's id too, one store
    for every app (`com.example.steam::sign-in`), so the full name says
    which store it is, and its declaration whether it's shared;
  - **one a custom instruction's body declares** is the using stage's, as
    everything else its body declares is
    ([blocks-and-scope.md § "In a `REGISTER` block"](blocks-and-scope.md#in-a-register-block)),
    so it's owned by whoever owns that stage: `app` where a Wrappfile uses
    the instruction, the module's id where a module's own stage does,
    wherever the instruction was defined. A module's instruction that
    declares `STORE saves`, used by an app's Wrappfile, gives that app
    `app::saves`.

  In a Wrappfile, a store is named as anything is: by its short name in the
  file that declares it, and through the module's
  [namespace](../glossary.md#namespace) elsewhere (`wine::prefix-cache`). Its
  full name is what the CLI shows and takes ([cli.md § "wrappa store"](../cli.md#wrappa-store)).
- **A lock is held by a build while a step uses the store**, or while a
  `MOUNT` of it is in place, for the build's
  token, so another step of the same build shares it and another build or app
  waits. One that finds it taken says so (one of the builder's events, saying
  something else is using it), waits, and fails after the lock wait (30
  minutes, or `wrappa build --lock-wait`, or the [Swift API](../swift-api.md)'s equivalent,
  [cli.md § "wrappa build"](../cli.md#wrappa-build)), naming who held it.
- **A build never reaches a kept store** (`--retention=keep`, the
  default): no step mounts one, seeds one, or reads a snapshot of one, and
  a mount of one fails the plan, and `lint`. A kept store holds what the
  person made (their saves, their settings), so nothing of theirs gets into
  an app built on their Mac, which they might share, and no build changes
  it. A launch seeds a kept store itself, with a step
  ([At launch](#at-launch)). A build's own data goes in a `cache` or
  `session` store.
- **A step mounts a cache or session store with `--mount=type=store,source=<store>,target=<path>`**,
  or a [`MOUNT`](instructions.md#mount) for as long as several steps need it:
  the target is a link to the store's folder while the step runs, so what the
  step changes there it changes in the store, then the link goes. A target
  the tree has already is an error.
- **A store's path is `store://<store>/<path>`**
  ([paths.md § "`store://`"](paths.md#store)): its folder, or something
  in it. `ADD` reads one, and a mount's `source=` takes one
  (`source=store://sign-in/config`, a folder within the store), with the
  same lock, and the same fingerprint in the step's key, as a mount of the
  store. A kept store's path in a build fails the plan, as a mount of it
  does.
- **A handler that uses a store itself declares it** in its `stores` need,
  rather than having it mounted in its tree: its sandbox reaches the
  store's folder, and writes it only if the need says so, with the same
  lock and fingerprint as a mount
  ([extensions/extension-protocol.md § "What it needs"](../extensions/extension-protocol.md#what-it-needs)).
- **`snapshot`**, a word on its own among the mount's settings
  (`--mount=type=store,source=downloads,target=downloads/,snapshot`), leaves a clone of what the store holds at the target
  instead, so what the step changes there is thrown away.
- **A step that mounts a store has a fingerprint of what it holds in its
  key**, so a layer made from other contents isn't restored
  ([building/layers.md](../building/layers.md)). The one exception is a
  cache store a handler's `stores` need declares out of the key, as only
  saving it time.
- **A store's declaration is recorded beside it** (`<name>.store.json`). One
  declared otherwise later (another retention, sharing or lock) is refused,
  naming both: a store that changes gets a new name, or the old one is
  removed.
- **A build's session stores are removed when it ends.**

## A returned store

A custom instruction can return a store, which the caller names with `AS`
([instructions.md](instructions.md)):

```dockerfile
# Part of the wine module
REGISTER INSTRUCTION download-cache
  RETURN STORE --retention=cache
END

# A Wrappfile using it
WINE::DOWNLOAD-CACHE AS downloads
RUN --mount=type=store,source=downloads,target=downloads/ ./fetch.sh
```

- **The caller's `AS` name becomes the store**, owned by the caller's app:
  above, `app::downloads`, not a store of the wine module's. A store is
  identified by its name, so the module gives its shape (retention, sharing,
  lock) and the caller its identity.
- **It's declared where the caller names it**, as a `STORE` written there
  would be, and recorded beside it by that declaration.

## At launch

A launch changes nothing in the app, as it's signed: wrappa's own mounts,
which place a store in the app, aren't taken there
([LAUNCH](instructions.md#launch)). A module's mount type usable at
launch, whose target is outside the app, may take any store as its
source (`source=store://saves`, a Wine prefix's link to the person's
saves). Otherwise a launch reaches a store through its folder:

```dockerfile
STORE saves
LAUNCH
  RUN Resources/game/drift --saves="${store.saves}"
END
```

- **`${store.<name>}` is the store's folder**, an absolute path on the Mac
  the app is opened on ([Where each lives](#where-each-lives)). It's read
  only in a `LAUNCH` block, when the app reaches it, as a state is; read in a
  build, it fails the plan, as a build step mounts a store instead. A
  module's is `${wine::store.<name>}`.
- **A store a launch reads is the launch's**, whether by `${store.…}`, a
  `store://` path, or a handler's `stores` need: before its first step, the
  launcher makes each one that doesn't exist yet, empty, and checks the
  declaration of each that does. A store's lock (`--exclusive`) is held from
  the first step until the launch ends.
- **A launch seeds a store itself**, with a step, from what the build put
  in the app: a build never reaches a kept store, and one it could reach
  would be on the Mac that built the app, which needn't be the one it's
  opened on.

## Where each lives

The builder and the app work out where a store is the same way, so they
agree. `<app id>` is the app's bundle id, and `<owner>` and `<name>` the
store's full name:

| Retention | Shared by `app` | Shared by `module` |
| --- | --- | --- |
| `keep` | `~/Library/Application Support/<app id>/stores/<owner>/<name>/` | `~/Library/Application Support/wrappa/modules/<module id>/stores/<name>/` |
| `cache` | `~/Library/Caches/wrappa/stores/apps/<app id>/<owner>/<name>/` | `~/Library/Caches/wrappa/stores/modules/<module id>/<name>/` |
| `session` | `$TMPDIR/wrappa/sessions/<session>/stores/<owner>/<name>/`, where `<session>` is the build's or launch's own | A session store is never shared by `module` |

`wrappa store list` shows the kept and cache stores on the Mac, with their
sizes and whether one's lock is held; `wrappa store remove <owner>::<name>`
removes one (an app's from every app, unless `--app` names one). A store whose
lock is held is left alone ([cli.md](../cli.md)). Clearing the layer cache leaves
stores alone.

## How a lock is held

A lock is a file, locked with `flock`, so the builder, a built app, and a
caller's own launcher that runs the app instead
([app-runtime.md § "Another executable"](../app-runtime.md#another-executable)) all hold the same one, and any of them
can implement it. This is the whole of it; something that holds a lock any
other way can corrupt a store another is using.

- **Its file** is in the same place for every retention, as a `LOCK` can be
  shared by a kept store and a cache store:

  | Lock | Shared by `app` | Shared by `module` |
  | --- | --- | --- |
  | A store's own (`--exclusive`) | `~/Library/Application Support/<app id>/locks/<owner>/store/<name>` | `~/Library/Application Support/wrappa/modules/<module id>/locks/store/<name>` |
  | A `LOCK` (`--exclusive=<lock>`) | `~/Library/Application Support/<app id>/locks/<owner>/lock/<name>` | `~/Library/Application Support/wrappa/modules/<module id>/locks/lock/<name>` |

  `<owner>` and `<name>` are the store's or lock's full name
  ([the top of this page](#stores)). A session store's lock has no file:
  only its own build or launch can reach the store, so the lock is that
  process's own.
- **To take it**: make the file's folders if they're missing, open the file
  (made if it's missing, mode `0644`), and `flock(fd, LOCK_EX | LOCK_NB)`.
  Taken, write the holder (below) into it. Refused, read the holder, report
  it (one of the builder's events), and try again each second, until the
  lock wait ends: a build's 30 minutes, or what `--lock-wait` says; a
  launch's never.
- **To hold it, keep the file open**, with close-on-exec set, so a program
  the holder starts doesn't inherit it and hold the lock past the holder's
  own end (a `wineserver` that lingers). Within one build or launch, every
  step that needs it shares the one open file.
- **To release it, close the file**, or end. The file is never removed: a
  file removed while another opens it would let two holders each lock a
  different file.
- **The holder** is a JSON object written over the file's contents once it's
  locked, so whoever is refused can name it:
  `{"pid": 4182, "kind": "build" | "app", "app": "<app id>", "since": "<ISO 8601 time>"}`.
  It's only a description. The lock is the `flock`: a file with a holder
  written in it and nobody holding the lock is free.
- **Not `fcntl` locks**: they're released when the process closes *any*
  descriptor of the file, which a library can do without the holder
  knowing.
- **On a local disk only**: `flock` isn't reliable on a network volume, so a
  home folder on one isn't supported.

