# Store sharing by key, and module params

Status: **agreed by Callum, 2026-12-06; written into the spec 2026-12-09.** Frozen: the spec docs, not this plan, say what wrappa does.

Each item is marked:

- **Decided**: Callum said so in the 2026-12-04 to 2026-12-06 conversation.
- **Proposed**: Claude's suggestion, not yet agreed.
- **Open**: to be settled before or while writing it up.

## Why

The case that prompted this is Second Chance's. It will build an app for a
game platform's launcher (Steam, …), have the person sign in, read their
library, and then build games from it. A game's build and its launch both
need the launcher signed in, and a person may have several accounts on one
platform. The spec stays general: what wrappa gains is stores shared by a
key the Wrappfile chooses, and modules that take values.

As specified today, a store's name is fixed when it's written. Only a
module can share one, with `--shared-by=module`, and its folder comes from
an owner (`app`, or the module's `MODULE` id). That allows one sign-in
per module per Mac, so only one account. Modules also can't be given values
(`INPUT`s are refused), so a module can't be told which account to use.

## 1. `--shared-by` and `--key`

```dockerfile
STORE <name> [--retention=keep|cache|session] [--shared-by=app-bundle-id|key] [--key=<key>] [--exclusive[=<lock>]]
LOCK  <name> [--shared-by=app-bundle-id|key] [--key=<key>]
```

- **Decided:** `--shared-by` takes `app-bundle-id` (the default) or
  `key`. `module` goes.
- **Decided:** `--key` can be given with either. With `app-bundle-id` it
  defaults to the store's name. With `key` it's required, and a missing one
  fails `lint`, so sharing between apps is always a deliberately chosen
  key (Callum, 2026-12-09). The same goes for a `LOCK`.
- **Decided:** `lint` warns about a store with no `--key` (§ 4). That
  pushes authors to choose a unique key, and to keep the store's data
  separate from its name, so renaming the store doesn't silently leave its
  data behind in a folder nothing uses any more.
- **Decided:** whether a store is declared in a module, in an app's
  Wrappfile or in an instruction's body no longer matters. The rule that
  apps share a store only through a module goes.
- **Decided:** the store's folder depends on all of `--retention`,
  `--shared-by` and `--key` (§ 2).
- **Decided:** a store a custom instruction returns (`RETURN STORE`)
  must set `--key`, and one without fails `lint` (Callum, 2026-12-09). The caller's `AS`
  name is only its local name. A module that wants each caller to get its
  own store takes the key, or part of it, as a param:

  ```dockerfile
  REGISTER INSTRUCTION download-cache
    PARAM key
    RETURN STORE --retention=cache --key=${param.key}
  END

  WINE::DOWNLOAD-CACHE --key=com.example.drift.downloads AS downloads
  ```

  This replaces "the caller gives its identity" in
  [stores.md § "A returned store"](../wrappfile/stores.md#a-returned-store).
- **Decided:** a store is still named in a Wrappfile by its declared
  name, through the module's namespace from elsewhere (`steam::client`).
  The key only decides which folder it is.
- **Decided:** a key must be known when the build is planned: a literal,
  an input, a const, or a param whose own value is known when planned,
  never a state. It decides the folder, the
  lock and the step's layer key.
- **Decided:** keys are case-insensitive in a Wrappfile, and are
  lower-cased for everything on disk: folder and lock file names, and
  `store.json`. So `Saves` and `saves` are one store, and its folder is
  always `saves` (Callum, 2026-12-09). APFS is case-insensitive by default, so this
  keeps what the Wrappfile says and what's on disk in step.
- **Decided:** a key is letters, digits, `.`, `-` and `_`, and doesn't
  start with `.`. Anything else fails the plan, or `lint` when it's a
  literal.
- **Decided:** `--retention=session` with `--shared-by=key` is refused,
  because a session store is only ever reached by its own build or launch.
  This replaces today's refusal of `session` with `module`.
- Unchanged: a build never reaches a kept store, whichever way it's shared.

```dockerfile
# modules/steam.wrappfile
PARAM account --default=default
STORE client --retention=cache --shared-by=key --key=com.example.steam.client.${param.account} --exclusive

# A game's Wrappfile
INPUT steam-account --default=default
USE ./modules/steam.wrappfile --account=${input.steam-account} AS steam
STORE saves                     # shared by app-bundle-id, key "saves"
```

## 2. Where a store lives

**Decided:** a kept or cache store shared only by one app lives in that
app's own folders, and only stores shared by key go under `wrappa`. Session
stores follow the build or launch that uses them (below).
**Decided:** the layout below, with the `stores/` level in an app's folders.

| Retention | `--shared-by=app-bundle-id` | `--shared-by=key` |
| --- | --- | --- |
| `keep` | `~/Library/Application Support/<app id>/stores/<key>/` | `~/Library/Application Support/wrappa/stores/<key>/` |
| `cache` | `~/Library/Caches/<app id>/stores/<key>/` | `~/Library/Caches/wrappa/stores/<key>/` |
| `session`, a build's | `$TMPDIR/wrappa/sessions/<session>/stores/<key>/` | refused |
| `session`, a launch's | `$TMPDIR/<app id>/sessions/<session>/stores/<key>/` | refused |

- **Decided:** an app id of `wrappa` is refused (Callum, 2026-12-09), so an app's
  folders can never be the ones used for stores shared by key. (It isn't a
  valid reverse-DNS bundle id anyway.)
- **The `stores/` subfolder** keeps wrappa's folders apart from what the
  app's own program writes beside them. A native program run in the
  launcher's place has the app's bundle id, so macOS would point it at
  these same folders.
- **Decided:** a store's folder holds its contents in `contents/`, with
  its lock and its declaration beside them:

  ```text
  <key>/
    contents/     what a mount, ${store.<name>}, store://<name>/… and a handler's stores need reach
    lock          the store's lock (§ 3), if it has one
    store.json    its recorded declaration
  ```

  Nothing a key could be named shares a level with a store's own files.
  (Today's `<key>.store.json` beside the store would collide with a store
  whose key is `a.store.json`.) A step is given `contents/` only, so it
  can't reach the lock or the declaration.
- **"The store's folder" now means `contents/`** wherever the spec uses
  it: `${store.<name>}`, `store://<name>/…`, a mount's link and its
  `snapshot` clone, a handler's `granted` folder and its sandbox
  allowance. stores.md says this once.
- **The recorded declaration** is `store.json`. A store later declared
  otherwise (another retention, sharing or lock) is refused, as today.
  It records the lock it uses as a resolved key and sharing, never a
  Wrappfile's local name for a `LOCK`. So `--exclusive` and
  `--exclusive=<lock>`, where that `LOCK`'s key and sharing are the
  store's own, are the same declaration.
- **Decided:** `wrappa store remove` takes the store's lock, then removes
  the store's whole folder, `lock` link included, in the order in § 3. Only the real lock file
  in `locks/` stays (§ 3). A process that finds the link missing makes it
  again, pointing at the same file, so this can't produce two holders.
- **Decided:** a build's session stores are under `wrappa`, and a
  launch's are under the app (Callum, 2026-12-06). A build belongs to
  wrappa, and a launch is the app running.
- Changes from today: an app's cache stores move from
  `~/Library/Caches/wrappa/stores/apps/<app id>/<owner>/<name>/` to the app's
  own caches folder, and the `<owner>/` level is gone from every path.

## 3. Where a lock lives

**Decided:** a lock is named by a key, as a store is, and doesn't belong to
any one store. Every store and `LOCK` that uses the same key, shared the
same way, uses the same lock.

| `--shared-by` | The lock's file |
| --- | --- |
| `app-bundle-id` | `~/Library/Application Support/<app id>/locks/<key>` |
| `key` | `~/Library/Application Support/wrappa/locks/<key>` |

- **Decided:** `--exclusive` on its own uses the lock with the store's own
  key, shared as the store is. It's shorthand for naming that key.
  `--exclusive=<lock>` names a `LOCK`, which takes `--shared-by` and `--key`
  as a store does (§ 1), with the key defaulting to its name.
- **Decided:** the same key means the same lock, whichever retention the
  stores using it have. A kept store and a cache store with the key
  `com.example.steam.client.alice` are locked together. Using the same key
  is how an author asks for that, so the earlier idea of putting the
  retention in a lock's path goes.
- **Decided:** a store's lock is always reached at `<store>/lock`, so
  anything checking or taking a store's lock opens one path. For every
  exclusive store, kept stores included, `<store>/lock` is a symlink to the
  lock's file above. `flock` follows the link, so a lock taken through any
  store's link, or through the lock's own file, is the same lock. A store
  without `--exclusive` has no `lock`.
- **Decided:** a session store with `--exclusive` on its own still has
  no lock on disk, as today: only its own build or launch can reach it.
  With `--exclusive=<lock>` it links to that lock, as any store does.
- **Why the lock files are all in Application Support:** cleaning tools
  sometimes empty `~/Library/Caches` while apps are running. If a lock file
  there were deleted, a waiter on the old file and a newcomer making a new
  one could both hold "the lock". With the lock in Application Support,
  only a cache store's link is lost, and the remade link points at the
  same file.
- **Decided: links are relative** (`../../../../Application Support/wrappa/locks/<key>`
  from a store's folder), so they survive the home folder being renamed or
  migrated. A session store's link is absolute, as `$TMPDIR` isn't at a
  fixed depth and doesn't move with the home folder.
- **Decided: a holder checks that the link reached the real lock** (Callum, 2026-12-09).
  After opening `<store>/lock`, it compares `fstat`'s device and inode with
  a `stat` of the lock's path, worked out from the key and sharing that
  `store.json` records. A mismatch fails, naming both paths. This catches a
  link that resolves somewhere else, such as when `~/Library/Caches` is
  itself a symlink to another volume, which would otherwise make a second
  lock file and two holders.
- **Decided: a link never changes.** It follows from the declaration, and
  a store declared otherwise is refused. Two processes making the same
  store make the same link, and the one that gets `EEXIST` from `symlink()`
  opens the existing link.
- **Decided: the target's folder is made before opening through the
  link.** Opening with `O_CREAT` through a link whose target is missing
  then creates the target.
- **A lock file is never removed.** A file removed while another process
  opens it lets two holders each lock a different file. Removing a store
  removes its folder and its link, but never the lock file (§ 2).

- **Decided: the order for making, opening and removing a store** (Callum, 2026-12-09),
  so that every race has a defined outcome:
  - **Making or opening:** make the lock's folder, then the store's
    folder and its link, retrying on `ENOENT`. Take the lock, then make or
    check `contents/` and `store.json`. `store.json` is written with
    `O_EXCL`, and a maker that loses re-reads it and compares.
  - **Removing:** take the lock, rename the store's folder aside
    atomically (to a hidden sibling, `.removing-<key>-<random>`), release
    the lock, then delete the renamed folder.
  - **After taking the lock,** a holder checks the store again, and makes
    it if it's missing, as a remove may have run while it waited.

- **The one exception to "same key, same lock"** is a session store with
  `--exclusive` on its own. It has no lock file, so it isn't locked
  together with a kept or cache store of the same key.

How a lock is held (`flock`, the holder JSON, close-on-exec) is unchanged.

## 4. Two declarations of one folder

There are no owners any more, so two declarations can land on the same
folder. Today `app::saves` and `com.example.wine::saves` are different
stores. Under this scheme both are `<app id>/stores/saves`, and two
unrelated modules declaring `--shared-by=key --key=sign-in` share one
store.

- **Decided:** within one build, two declarations that land on the same
  folder must declare it the same way (retention, sharing, lock). They
  are then one store, and declaring it differently fails the plan. Across
  builds, the recorded declaration already enforces this.
- **Decided:** `lint` warns when the two come from different files,
  unless both set `--key` explicitly, which shows the sharing is meant.
- **Decided:** `lint` warns about a `STORE` with no `--key`, naming the
  key it falls back to. The default key is the store's name, so renaming
  the store would move it to a new, empty folder, and two unrelated
  declarations with the same name would share one.
- **Decided:** that warning skips session stores, as they're thrown
  away when their build or launch ends, so a rename loses nothing. (A
  store or `LOCK` shared by `key` without a `--key` is an error, § 1.)
- **Decided:** no warning when a `LOCK` and an exclusive store land on
  the same lock (Callum, 2026-12-09). Using the same key is how they share one.
- **Decided:** `lint` warns when a key shared by `key` has no `.`, nudging
  authors towards reverse-DNS keys (`com.example.steam.client.alice`).
- **Decided:** the wine module gives its stores explicit reverse-DNS
  keys under `cafe.cals.wrappa`, wrappa's bundle id and the reverse of its
  domain: `cafe.cals.wrappa.wine.prefix-data`, `cafe.cals.wrappa.wine.temp`
  and `cafe.cals.wrappa.wine.gstreamer`. They can't clash with a game's own
  `temp` or `settings`.

## 5. Module params, given at `USE`

```dockerfile
USE [--checksum=sha256:<hash>] <path> [--<param>=<value>]… [AS <name>]
USE [--checksum=sha256:<hash>] <path> [--<param>=<value>]… DIRECTLY
```

- **Decided:** a module declares `PARAM`s at its top level, as
  `REGISTER INSTRUCTION` and `SIGNAL` blocks do, and the importer gives
  their values on its `USE` line.
- **Decided:** a module has one instance per build, so it's imported with
  one set of values. Two `USE`s of the same module with different values
  fail the plan, whatever names they're imported under (Callum,
  2026-12-06). This replaces the earlier rule, which only failed when the
  names matched. A build that needs two accounts isn't supported.
- **Decided:** that error names both lines and the values that differ,
  and `lint` reports it when both sets of values are literals.
- **Decided:** the same values under the same name share one instance, as
  repeated `USE`s do today. The same values under two different names also
  share one instance, with both names pointing to it, so its states are
  set once. `lint` warns when one file imports the same module under two
  names. A module that a file and one of its imports both use (an app and
  the wine module both importing `rosetta`) is ordinary, and isn't warned
  about.
- **Decided:** values must be known when the build is planned: a literal,
  an input, a const, or a param whose own value is (a `USE` in a
  `REGISTER` block, or a module passing its params to a module it imports),
  never a state. A value for a param the module doesn't
  declare, or a missing param with no default, fails `lint`.
- **Decided:** a module's `PARAM`s are all options, given as
  `--<name>=<value>` on `USE`. A positional `PARAM` at a module's top level
  fails `lint`, and the module's `PARAM`s come before any other line of
  it (Callum, 2026-12-09).
- **Decided:** a module's params are values only, for now: text, numbers,
  lists and records. A handle kind (`--kind=store`, a stage) fails `lint`
  (Callum, 2026-12-09).
- **Decided:** a file with top-level `PARAM`s built directly, not
  imported, uses their defaults. A required param with no default fails
  the build. There's no flag to give one (Callum, 2026-12-09).
- **Decided:** "the same module", for the one-instance rule, is the
  module's resolved real path, or a core module's name (Callum, 2026-12-09). Two copies of
  one file are two modules.
- **Decided:** a module's params are read anywhere in its file as
  `${param.<name>}`, including inside its instructions' bodies, and the
  closest `PARAM` in the source wins (lexical scope, as today). A body
  never sees its caller's params unless they're passed.
- **Decided:** a module can't declare a `PARAM` named `checksum`, which is
  `USE`'s own option, nor `format` or `help`, which are `wrappa module`'s.
- **Decided:** listing a module's tools (`wrappa module <module>`) and a
  tool's `--help` need no values. They read the registrations without
  running anything that needs params (Callum, 2026-12-09). Running a tool needs them.
- **Decided:** a module's tools take its values before the tool's name,
  `wrappa module ./steam.wrappfile --account=alice sign-out`. The Swift
  API's `modules.tools(of:)` and `modules.runTool(_:of:…)` take them too.
- Unchanged: a module still declares no `INPUT`s. Inputs are values from
  whoever runs the build, and params are values from whoever imports the
  module.

## 6. What goes

- **`--shared-by=module`**, replaced by `--shared-by=key`.
- **`--shared-by=app`**, renamed `--shared-by=app-bundle-id`.
- **Owners and full names** (`app::saves`, `com.example.steam::sign-in`):
  the glossary's "Owner" entry, and the `<owner>/` level in every path.
- **Decided: `MODULE <id>` is removed** (Callum, 2026-12-06). Its only
  job was owning a module's stores and locks
  ([instructions.md § "MODULE"](../wrappfile/instructions.md#module)
  says "it changes nothing else"). The "Module id" glossary entry and the
  rule that a module declaring a store needs one go with it. A store's
  uniqueness now comes from its `--key`, which `lint` pushes authors to
  set (§ 4).
- **The deviation "an importer gives a module no values: not for now"**
  ([modules/overview.md](../modules/overview.md)), replaced by
  the module params deviation.

## 7. Store names in the CLI, the Swift API and the plan

**Decided:** a store is named by its key plus flags (Callum, 2026-12-06):

```text
wrappa store list
wrappa store remove <key> (--app <id> | --all-apps) [--retention keep|cache]
wrappa store remove <key> --shared [--retention keep|cache]
```

`--retention` is needed only when a kept store and a cache store have the
same key. `list` shows each store's retention, sharing, key, app (if any),
size and whether its lock is held.

- **Decided: an index of apps with stores** (Callum, 2026-12-09). Whenever the builder,
  the launcher or `WrappaRuntime` makes a store shared by app, it adds an
  empty file named after the app's id to
  `~/Library/Application Support/wrappa/apps/`. One file per app means
  there's no shared file to write, so no write can race another. `list`
  reads the index, then those apps' `stores/` folders, and never walks
  other apps' folders, which macOS may protect. An entry for an app that's
  gone is harmless: its folder is missing.
- **Decided: `remove`'s details** (Callum, 2026-12-09):
  - `--app <id>` or `--shared` is required. `--all-apps` removes a key
    shared by app from every app in the index.
  - A store whose lock is held is refused, naming the holder, as today
    ("left alone"). It doesn't wait.
  - A store without `--exclusive` has no lock, so it's removed even while
    something uses it. The spec says so.
  - Swift: `stores.remove(key:sharing:retention:)`, where sharing is
    `.app(id)`, `.allApps` or `.shared`.

A plan's `stores` list gives each store once, with every name it's
declared under (namespaced, as a launch's `{"read": "store.…"}` names it),
and its lock as a key and sharing:
`{ "names": ["saves"], "key": "saves", "retention": "keep", "shared-by": "app-bundle-id", "lock": { "key": "saves", "shared-by": "app-bundle-id" } }`.
The builder's lock events name a lock the same way, in place of
`"app::saves"`.

- **Decided: how a program run as an app's executable finds its stores**
  (Callum, 2026-12-09). Both:
  - **The program can supply them:** `WrappaRuntime`'s
    `StoreLocation(app:, key:, retention:, sharedBy:)` replaces today's
    `StoreLocation(app:, store: "app::saves", …)`.
  - **The app records them:** every app has its `stores` list in
    `Contents/Resources/wrappa/launch.json`, with resolved keys, even one
    built with `APP --executable`, whose `launch` is then `null`.
    `StoreLocation(app:, named: "steam::client")` looks a store up there
    by its Wrappfile name, so the program needn't repeat a key the
    Wrappfile worked out from an input or a module param.

## 8. Decisions this reverses

[docs/second-chance.md](../second-chance.md)'s deviations table
records why only modules share stores (Callum, 2026-11-21/22):

- **"Renaming an import lost a person's data."** This still holds: a
  store's folder comes from its key, and the key defaults to its declared
  name, never the name of the import.
- **"Every app's `all` stores shared one namespace."** `--shared-by=key`
  brings back one namespace for shared stores. That's deliberate now, and
  it's softened by the lint warnings in § 4 (reverse-DNS keys, and
  declarations of one folder from different files).
- **A named group (`group:<id>`) was set aside** because "a group's id and a
  module's looked alike". With module ids gone, that objection no longer
  applies.

The new row replaces the 2026-11-22 one (row 87) and says what it
supersedes. Row 79, which still says `module` since 2026-11-22, is updated
too, to say sharing is now `app-bundle-id` or `key`.

## 9. Docs to change

| Doc | Change |
| --- | --- |
| `docs/wrappfile/stores.md` | Most of the page: sharing, keys, owners gone, the path and lock tables, two declarations of one folder, the example |
| `docs/wrappfile/instructions.md` | `STORE`, `LOCK`, `USE` (params, the naming rule), `MODULE` (removed), `PARAM` (at a module's top level) |
| `docs/modules/overview.md` | "Its stores", the top level running once per set of values, `INPUT`s still refused, its deviations table |
| `docs/modules/wine.md` | "Its stores": explicit keys, no owner, the `wrappa store remove` example |
| `docs/wrappfile/blocks-and-scope.md` | Module params' lexical scope, and stores declared in an instruction's body no longer being special |
| `docs/wrappfile/value-expressions.md` | `param.<name>` also at a module's top level |
| `docs/app-runtime.md` | The layout of `~/Library/Application Support/<app id>/` |
| `docs/cli.md` | `wrappa store`, `wrappa module`'s params, what `lint` checks (the new warnings and errors) |
| `docs/swift-api.md` | `stores.list`/`remove`, `modules.tools(of:)` with values |
| `docs/building/planning.md` | The plan's `stores` entries |
| `docs/goals-and-principles.md`, `docs/isolation.md` | "Shared only through a module" becomes "shared only when a Wrappfile declares `--shared-by=key`" |
| `docs/glossary.md` | Store, Lock and Module updated; "Store key" added ("key" alone already means a layer's key; the option stays `--key`); Owner and Module id removed; the summary table rows, and the entry at :536 |
| `docs/second-chance.md` | The deviations in § 8 |
| `docs/building/layers.md` | A mounted store's identity always in the key, and its contents' fingerprint unless `rebuild-on-contents-change=false` (§ 10) |
| `docs/extensions/extension-protocol.md` | `"in-key": false` renamed `"rebuild-on-contents-change": false`, and allowed on session stores too (§ 10) |
| `docs/wrappfile/instructions.md` (`RUN --mount`, `MOUNT`, `ADD`) | The `rebuild-on-contents-change` setting, and `ADD`'s `--rebuild-on-contents-change` option (§ 10) |
| `docs/implementation-notes.md` | The idea of a dialog for a launch waiting on a locked store (§ 11) |
| `docs/wrappfile/paths.md` | `store://<name>` now reaches `contents/` (:117-121) |
| `docs/extensions/extension-protocol.md` | The `granted` example path (:1001) gains `contents/` and loses the owner |
| `docs/wrappfile/states-and-signals.md` | The `lock-waiting` event names a lock as a key and sharing (:136) |
| `docs/cli.md` | `lint`'s check that a module declaring a store has `MODULE` goes (:118-122) |
| `docs/modules/wine.md` | "Its id is stated with `MODULE`" (:68), "owned by its id" (:619-621) |
| `docs/wrappfile/instructions.md` | The summary table's `MODULE` row (:16) |
| `docs/modules/overview.md` | Why `INPUT`s are refused (:78-81), a name not being `app` and two names sharing stores by id (:102-110), stores owned by the module's id (:133-134), "a new name, or a new id" (:167-168), `DIRECTLY` stores owned by the id (:216-218) |
| `docs/building/caching.md` | Where cache stores live (:10) |
| `docs/execution-model.md` | "A second `USE` doesn't set its states again" needs "with the same values" (:231-233) |
| `docs/wrappfile/blocks-and-scope.md` | "Its name and owner say which it is" (:401, :487-489) |
| `docs/goals-and-principles.md` | "An owner" (:63) |
| `docs/swift-api.md` | `StoreLocation(… store: "app::saves" …)` (:298) and `stores.remove` (:333) |
| `docs/app-runtime.md` | `<name>.store.json` (:124); § "Another executable": the app records its stores, and a store is found by key or by name (§ 7) |
| `docs/building/planning.md` | `launch.json` written for every app, with `"launch": null` for one with its own executable (:150-171) (§ 7) |
| `docs/swift-api.md` § "WrappaRuntime" | `StoreLocation(app:key:retention:sharedBy:)` and `StoreLocation(app:named:)` (§ 7) |
| `docs/modules/wine.md` | The runner's build-time stores (§ 10): `gstreamer-build`, a session store, and `temp` at launch only (:620-647) |
| `docs/building/layers.md` | A step that reaches a store shared by app is keyed to that app, so its layer is never shared between apps (§ 10) |
| `docs/extensions/extension-points.md` | `rebuild-on-contents-change` reserved among a mount type's settings (§ 10) |
| `docs/wrappfile/stores.md` § "A returned store" | `RETURN STORE` must set `--key`; the caller's `AS` is a local name (§ 1) |
| `docs/cli.md` | `wrappa store remove`'s flags (`--app`, `--all-apps`, `--shared`) and `list`'s index (§ 7); `wrappa build` refuses the app id `wrappa` |

This is a spec-only change, as no code exists yet, so there are no tests.
Once it's written up, a copy of this plan goes to `docs/historical-plans/`.

## 10. A mounted store in a step's key

Today a step that mounts a store has a fingerprint of the store's contents
in its key ([building/layers.md](../building/layers.md)). Only a
handler's `stores` need can leave a cache store out (`"in-key": false`).
A launcher rewrites its tokens and config every time it runs, so every
step that mounts its sign-in would miss its layer, and every game would
download again on each rebuild.

- **Decided:** such a step can be keyed on which store it mounts, rather
  than on what the store holds.
- **Decided:** the setting is `rebuild-on-contents-change`, `true` by
  default. The store's identity is always in the step's key, and the
  setting only decides whether its contents are too. Callum, 2026-12-06:
  `in-key` reads as if the store left the key entirely. It also helps that
  "key" now means a store's `--key` as well.

  ```dockerfile
  RUN --mount=type=store,source=steam::client,target=steam/,rebuild-on-contents-change=false \
      ./install.sh 220
  MOUNT type=store,source=steam::client,target=steam/,rebuild-on-contents-change=false AS client
  ```

  The store's identity is its retention, its sharing, its key, and its app
  id when it's shared by `app-bundle-id`, which is exactly what decides
  its folder. Keeping the app id is decided (Callum, 2026-12-09). A build's session
  stores have no app id (they're under `wrappa`, § 2), so theirs is only
  their retention and key. This applies whether or not the contents are
  in the key too: a step that reaches a store shared by app is always keyed
  to that app, so its layer is never shared with another app. layers.md
  says so. So with `rebuild-on-contents-change=false`, building for
  another account (another key) still misses the layer, and a token
  refresh doesn't.
- **Decided:** a handler's `stores` need renames `"in-key": false` to
  `"rebuild-on-contents-change": false`, with the same meaning as the mount
  setting, so the two forms read and behave the same.
- **Decided:** it's allowed on any store a build can mount, which in
  practice means a cache or a session store, as a build never reaches a
  kept one. A handler's need follows the same rule, which drops its
  current "cache store only" limit.
- **Decided:** a module's mount type that takes a store as its source
  accepts `rebuild-on-contents-change` too. wrappa reads the setting
  itself, before the mount type sees its settings, so the name is reserved
  among every mount type's settings (Callum, 2026-12-09).
- **Decided:** `ADD store://…` takes `--rebuild-on-contents-change=false`
  too, with the same meaning. It copies the store's contents into the
  tree, so the author takes on the risk of a layer holding a stale copy.
- **Decided:** the default stays as it is (contents in the key). Leaving a
  store's contents out when they do change what a step writes restores
  stale layers, so it must be asked for.

- **Wine changes so its shared layers stay shared** (the app id decision
  above). Wine's install is meant to be one layer for every app
  ([wine.md:94-96](../modules/wine.md)), but its runner declares
  stores shared by app in its build-time need:
  - **Decided (Callum, 2026-12-09):** at build, `GST_REGISTRY` points into a session store
    (`gstreamer-build`) instead of the cache store `gstreamer`, which is
    used at launch only. The cost: a build in which something loads
    GStreamer rebuilds the registry once (about a minute under Rosetta).
    Building for every app restores wine's shared layers instead of
    running `wineboot` again. A cache store shared by a key per Wine
    version was considered and set aside: GStreamer reuses a registry
    entry only when the plugin's absolute path matches
    (`gst_registry_scan_path_level`), and each build's tree puts Wine at a
    different path, so every build would rebuild it anyway, and builds
    running at once would keep overwriting each other's registry.
  - **Decided (Callum, 2026-12-09):** `temp` is dropped from the runner's build-time need.
    wine.md already says that at build, `C:\windows\temp` links to a
    temporary folder of the session's own (:487-490). Its store notes
    (:637-638) disagree, and are fixed.

## 11. Settled outside the spec

- **A launch that finds a store's lock taken waits until it's freed**, as
  today. A second game on an account that's in use waits until the first
  game closes, and one game per account at a time is fine (Callum,
  2026-12-06). Games under Wine each have their own prefix, so sharing one
  running client between them isn't attempted.
- **Idea, for later:** once there's runtime UI, a launch waiting on a
  locked store shows a dialog saying what holds it and how to free it.
  This goes in `docs/implementation-notes.md` as a dated idea, not in the
  spec.
- **Sign-ins are Second Chance's concern, not wrappa's.** The spec gains
  no rules about sign-ins. Which retention a launcher's sign-in store has,
  and making sure its launcher app is closed before a build uses that
  sign-in, are Second Chance's to decide and document. The Steam examples
  in this plan only illustrate keyed stores and module params.
- **Examples in the spec** may still use a launcher's sign-in as the case
  for a store shared by key, kept general rather than Second Chance's
  (a platform module, an account given as a module param). They replace
  today's `com.example.steam::sign-in` examples (Callum, 2026-12-06).
