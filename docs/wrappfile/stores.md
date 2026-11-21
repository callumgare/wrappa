# Stores

A **[store](../glossary.md#store)** is a named folder kept outside any app,
which build steps mount and a launch reads by its path: a game's saves, a
cache a build keeps, a sign-in several apps share. The builder never looks
inside one. A Wrappfile declares its own, at the top level, in a stage or in
a `REGISTER` block, or names one a custom instruction returns
([A returned store](#a-returned-store)), and what's below the declaration can
mount it, by its name, as any [handle](../glossary.md#handle) is named
([STORE](instructions.md#store), [LOCK](instructions.md#lock),
[Scope](blocks-and-scope.md#scope)).

```dockerfile
LOCK client --shared-by=group:com.example.sign-in
STORE client --retention=cache --shared-by=group:com.example.sign-in --exclusive=client
STORE saves
```

- **Who shares one is said by `--shared-by`**: `app`, the default, one store
  for each app id; `group:<group id>`, one for every app that declares it
  with that group, as macOS's app groups share a container. A group's id is
  reverse-DNS, as a bundle id is (`com.example.sign-in`), so two
  Wrappfiles share a store only when both name the same group on purpose.
- **A store's [owner](../glossary.md#owner) is what it belongs to, and
  never changes by accident**:
  - **a Wrappfile's own store**, shared by `app`, is owned by `app`, so its
    full name is `app::saves`;
  - **a module's**, shared by `app`, is owned by the module's id, which the
    module states with [`MODULE`](instructions.md#module)
    (`com.example.wine::prefix-cache`), whatever name the importer gives the
    module, so renaming an import keeps its stores;
  - **one shared by a group** is owned by the group, whoever declares it
    (`com.example.sign-in::client`);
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
- **A step mounts one with `--mount=type=store,source=<store>,target=<path>`**,
  or a [`MOUNT`](instructions.md#mount) for as long as several steps need it:
  the target is a link to the store's folder while the step runs, so what the
  step changes there it changes in the store, then the link goes. A target
  the tree has already is an error.
- **`snapshot`**, a word on its own among the mount's settings
  (`--mount=type=store,source=saves,target=saves/,snapshot`), leaves a clone of what the store holds at the target
  instead, so what the step changes there is thrown away.
- **A build step may seed a kept store, never change one**, as it lasts
  beyond the build. A step that mounts a kept store that doesn't exist yet
  fills it: the step writes into a new folder, which becomes the store only if
  the step succeeds, so a failed step leaves no half-filled store, and if
  another build made the store meanwhile, this one's is discarded. If the store
  already exists, the step gets a snapshot of it instead, and what it changes
  there is discarded, so the person's copy is left as it was. A step that
  would seed a store is never restored from the layer cache while the store
  doesn't exist, so the store is always seeded. A step that mounts one that
  exists has a fingerprint of what it holds in its key, so a layer made from
  other contents isn't restored
  ([building/layers.md](../building/layers.md)).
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

A launch mounts nothing, as the app is signed and a mount would change it
([LAUNCH](instructions.md#launch)). It reaches a store through its folder:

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
- **A store a launch reads is the launch's**: before its first step, the
  launcher makes each one that doesn't exist yet, empty, and checks the
  declaration of each that does. A store's lock (`--exclusive`) is held from
  the first step until the launch ends.
- **A launch seeds a store itself**, with a step: a store the build seeded
  is on the Mac that built the app, which needn't be the one it's opened
  on.

## Where each lives

The builder and the app work out where a store is the same way, so they
agree. `<app id>` is the app's bundle id, and `<owner>` and `<name>` the
store's full name:

| Retention | Shared by `app` | Shared by a group |
| --- | --- | --- |
| `keep` | `~/Library/Application Support/<app id>/stores/<owner>/<name>/` | `~/Library/Application Support/wrappa/groups/<group id>/stores/<name>/` |
| `cache` | `~/Library/Caches/wrappa/stores/apps/<app id>/<owner>/<name>/` | `~/Library/Caches/wrappa/stores/groups/<group id>/<name>/` |
| `session` | `$TMPDIR/wrappa/sessions/<session>/stores/<owner>/<name>/`, where `<session>` is the build's or launch's own | A session store is never shared by a group |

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

  | Lock | Shared by `app` | Shared by a group |
  | --- | --- | --- |
  | A store's own (`--exclusive`) | `~/Library/Application Support/<app id>/locks/<owner>/store/<name>` | `~/Library/Application Support/wrappa/groups/<group id>/locks/store/<name>` |
  | A `LOCK` (`--exclusive=<lock>`) | `~/Library/Application Support/<app id>/locks/<owner>/lock/<name>` | `~/Library/Application Support/wrappa/groups/<group id>/locks/lock/<name>` |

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

