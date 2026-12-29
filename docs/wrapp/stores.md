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

**Good to know**

- **A build never reaches a kept store**
  ([What a build may reach](#what-a-build-may-reach)). A build's own data goes
  in a `cache` or `session` store.
- Give every store a `--key`. Without one, the key is the store's name, so
  renaming the store leaves its data behind in the old folder.
- `${store.<name>}` is read only in a `LAUNCH` block. A build step
  [mounts a store](#mounting-a-store) instead.
- Apps share a store only when a `.wap` file says `--shared-by=key`, with a
  key it chose.

> **Familiar with Docker?** A store is like a named volume: data kept apart
> from the image, which survives a rebuild. A `cache` store mounted in a
> `RUN` does the job of Docker's `RUN --mount=type=cache`.

A `.wap` file declares its own stores, at the top level, in a stage or in a
`REGISTER` block, or names one a custom instruction returns
([RETURN](instructions/return.md)). What's below the declaration can
mount it, by its name, as any [handle](../glossary.md#handle) is named
([STORE](instructions/store.md), [LOCK](instructions/lock.md),
[Scope](blocks-and-scope.md#scope)).

## Which retention

| For | Retention | Lasts | A build can reach it |
| --- | --- | --- | --- |
| What the person makes: saves, settings | `keep`, the default | Until someone removes it | No, only a launch |
| What a build or launch can make again: downloads, shader caches | `cache` | Until macOS needs the space | Yes |
| Scratch space for one build or launch | `session` | Until that build or launch ends | Yes |

A session store is one build's or one launch's own, and is removed when that
ends, however it ends.

## What a build may reach

**A build never reaches a kept store** (`--retention=keep`, the default). No
step mounts one, seeds one, or reads a snapshot of one, and one that would
fails the plan, and `lint`. A kept store holds what the person made (their
saves, their settings). So nothing of theirs gets into an app built on their
Mac, which they might share, and no build changes it. A launch seeds a kept
store itself, with a step ([At launch](#at-launch)).

A build reaches a `cache` or `session` store in three ways:

- a step mounts it ([Mounting a store](#mounting-a-store));
- a step reads its [`store://` path](paths.md#store);
- a handler declares it in its `stores` need.

**A step that reaches a store has the store's identity and a fingerprint of
what it holds in its key**, so it runs again when either changes.
`--rebuild-on-contents-change=false` leaves the fingerprint out, for a store
whose changes don't change what the step writes, such as a sign-in whose
tokens are refreshed. It's a setting of a mount whose source is a store, of
`ADD store://…`, and of a handler's `stores` need
([building/what-builds-keep.md § "Layers"](../building/what-builds-keep.md#layers)).

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`kept-store-in-build`](../check-ids.md#kept-store-in-build) | A build step reaching a kept store: a mount of one, its `store://` path, or a handler's need. |
| [`rebuild-without-store`](../check-ids.md#rebuild-without-store) | `--rebuild-on-contents-change=false` where the source isn't in a store. |

</details>

## Mounting a store

A build step reaches a store's files through a mount: a
[`MOUNT`](instructions/mount.md) in a `RUN`'s `WITH` for that step (with
`--detach`, for its process), or one on its own for several.

```wrapp
STORE downloads --retention=cache --key=com.example.scummvm.downloads
RUN
  ./fetch.sh
WITH
  MOUNT store --source=downloads --target=downloads/              # what it adds stays in the store
END
RUN
  ./unpack.sh
WITH
  MOUNT store --source=downloads --target=downloads/ --snapshot   # what it changes there is thrown away
END
```

- **The target is a link to the store's folder** while the mount is in place,
  so what a step changes there it changes in the store. Then the link goes. A
  target the tree has already is an error.
- **`--snapshot`** puts a clone of what the store holds at the target instead, so what the step changes
  there is thrown away.
- **`--source` also takes a [`store://` path](paths.md#store)**, such as
  `--source=store://sign-in/config`, a folder within the store. The lock, and
  the store's part in the step's key, are the same as for a mount of the
  whole store.
- **A handler that uses a store itself declares it** in its `stores` need,
  rather than having it mounted in its tree. Its sandbox reaches the store's
  folder, and writes it only if the need says so, with the same lock and the
  same part in the step's key as a mount
  ([extensions/protocol/needs.md § "What it needs"](../extensions/protocol/needs.md#what-it-needs)).

The mount's other settings are on [MOUNT](instructions/mount.md)'s page.

## At launch

A launch changes nothing in the app, as it's signed: wrappa's own mounts,
which place a store in the app, aren't taken there
([LAUNCH](instructions/launch.md)). A module's mount type usable at
launch, whose target is outside the app, may take any store as its
source (`--source=store://saves`, a Wine prefix's link to the person's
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
  only in a `LAUNCH` block, when the app reaches it, as a variable is; read in a
  build, it fails the plan, as a build step mounts a store instead. A
  module's is `${wine::store.<name>}`.
- **A store a launch reads is the launch's**, whether by `${store.…}`, a
  `store://` path, or a handler's `stores` need: before its first step, the
  launcher makes each one that doesn't exist yet, empty, and checks the
  declaration of each that does. The plan marks these
  ([formats/plan.md § "Its schema"](../formats/plan.md#its-schema),
  `stores[].launch`), and **only these are the launch's**: a store only the
  build uses is neither made, checked nor locked when the app is opened, so
  a cache store a build keeps never holds up rebuilding the app while it
  runs.
- **A store declared otherwise fails the launch**, naming both
  declarations, before anything starts: the error names the store's key,
  how it was declared when it was made and what the launch declares. The launcher
  checks every store the launch reads before it takes any lock.
- **Their locks are taken before the first step, all of them**, in their
  keys' order ([How a lock is held](#how-a-lock-is-held)), and held until
  the launch ends, being released before the launcher exits. A lock another
  holds is waited for without end, until the person quits. The launch's
  log names its holder, and names the new one if another takes it
  ([app-runtime.md § "Before the first step"](../app-runtime.md#before-the-first-step)).
- **A launch seeds a store itself**, with a step, from what the build put
  in the app: a build never reaches a kept store, and one it could reach
  would be on the Mac that built the app, which needn't be the one it's
  opened on.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wrong-context`](../check-ids.md#wrong-context) | A `${store.<name>}` read outside a `LAUNCH` block. |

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

**"The store's folder" is `contents/` in that folder**, wherever a store is
reached: a mount's link and its snapshot, `store://`, `${store.<name>}`, and
a handler's `stores` need. What's beside it is wrappa's own, which no step
reaches: the store's lock and the declaration it was made with
([internals/building.md § "A store's folder"](../internals/building.md#a-stores-folder)).

**A launch's [session](../glossary.md#session) folder**,
`$TMPDIR/<app id>/sessions/<session>/`, is new each time the app is opened. It
holds the launch's session stores, and its processes' output files
(`${process.<name>.stdout}` and the rest,
[variables-and-signals.md § "Watching a process"](variables-and-signals.md#watching-a-process)).
It's removed when the launch ends, however it ends: by itself, by a failure,
or by a quit. One a launch couldn't remove (the launcher was killed, or the
Mac lost power) is removed by the app's next launch.

`wrappa store list` shows the kept and cache stores on the Mac, with their
sizes and whether one's lock is held; `wrappa store remove <key>` removes
one, with `--app <id>`, `--all-apps` or `--shared` saying whose. A store whose
lock is held is left alone, and one without `--exclusive`, having no lock,
is removed even while something uses it ([cli/store.md](../cli/store.md)). Clearing
the layer cache leaves stores alone.

## How a lock is held

A store declared `--exclusive` has a [lock](../glossary.md#lock), so one build
or app uses it at a time. A store without `--exclusive` has none, and any
number may use it at once.

```wrapp
STORE sign-in --retention=cache --shared-by=key --key=com.example.platform.sign-in --exclusive
RUN
  ./sign-in.sh
WITH
  MOUNT store --source=sign-in --target=sign-in/   # waits while another build or app holds the lock
END
```

**Good to know**

- **A lock is named by a key**, as a store is, so stores with one key and
  sharing are locked together ([LOCK](instructions/lock.md)).
- **A build holds a lock while a step uses the store**, while a `MOUNT` of
  it is in place, or while a process started beside that mount is alive
  ([processes-and-mounts.md](processes-and-mounts.md)). Another step of the same build shares it. A launch holds its
  stores' locks from before its first step until it ends
  ([At launch](#at-launch)).
- **A held lock is waited for, and the wait names the holder.** A build waits
  up to 30 minutes, or what `wrappa build --lock-wait`
  ([cli/build.md § "wrappa build"](../cli/build.md)) or the
  [Swift API](../swift-api.md)'s `lockWait` says, then fails, naming who held
  it. A launch waits without end.
- **A program left running doesn't hold a lock** past the end of the build or
  launch that started it, as a `wineserver` that lingers would.
- **A program run in the launcher's place takes locks through `WrappaRuntime`**
  ([own-launcher.md § "WrappaRuntime"](../own-launcher.md#wrapparuntime)), as wrappa
  does, never by a store's files. One that uses a locked store any other way
  can corrupt what a build is using.
- **Locks work on a local disk only.** A home folder on a network volume isn't
  supported.

> **Not yet supported:** a home folder, `~/Library/Caches` or `$TMPDIR`
> reached through a symlink. A store's lock is then refused.

<details>
<summary>Full rules: the order locks are taken in</summary>

- **The locks a step takes at once are taken in their keys' order**, as are
  a launch's before its first step (by key, then sharing, `app-bundle-id`
  first). Each is waited for until it's taken before the next is tried, so two
  builds whose steps need the same locks never each hold one the other waits
  for. Two stores with the same lock take it once.
- **A `MOUNT` holds its store's lock while later steps take others**, which no
  order can cover. Two builds that each keep one store mounted while a later
  step uses the other's wait for each other until a lock wait ends. `.wap`
  files that keep one locked store mounted while a step uses another avoid it
  by reaching the two in the same order.

</details>

How the lock's file works is in
[internals/building.md § "A store's lock file"](../internals/building.md#a-stores-lock-file).
