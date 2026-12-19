# Build layers

What a build makes that the next build would make the same is kept as a
*[layer](../glossary.md#layer)*, in `~/Library/Caches/wrappa/layers/<key>/`: a [tree](../glossary.md#tree) as it was after a
[step](../glossary.md#step), with its key, when it was made and last used, and its size.
The next build restores the layer instead of running those steps again.

```wrapp
# Beneath a Steel Sky, ordered so that what changes least comes first.
LAYER-HINT                                         # one layer after both downloads
  ADD --checksum=sha256:5614… --unpack=ScummVM.app \
      https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
      Resources/ScummVM.app                        # changes when ScummVM is updated
  ADD --checksum=sha256:5320… --unpack \
      "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
      Resources/                                   # never changes
END
ADD scummvm.ini Resources/scummvm.ini              # changes most often: editing it runs only this step again
```

**Good to know**

- **A change to a step runs that step again, and every step after it, but
  never one before it.** Put what changes least first.
- `wrappa build --cache off` builds without restoring or keeping layers.
  `wrappa clean layers` empties the cache ([cli.md](../cli.md#wrappa-clean-layers)).
- An `ADD` of a URL with no `--checksum` is downloaded on every build, to see
  whether it changed. With a checksum, its key is known without a download.
- Layers unused for 30 days, then the least recently used beyond 40 GB, are
  removed after each build.

> **Familiar with Docker?** Docker keeps a layer for every instruction. wrappa
> decides where to keep layers itself, so commands needn't be chained with `&&`
> to keep a file out of a layer. [`LAYER-HINT`](../wrapp/instructions.md#layer-hint)
> says several steps are worth one layer. As Docker lists a cached step as
> `CACHED`, a build reports each step a layer saved it running as `restored`,
> those of a stage it didn't need to build at all included.

<details>
<summary>Full rules: what's in a step's key</summary>

- **Every step has a key**, a hash of its parent's and its own inputs,
  every one of them, so a layer is restored only when the step would make
  it again. Its parent is the step before it, or for a
  [stage](../glossary.md#stage)'s first, the last of the stage it's built
  from, the default build's top level counting as built from what its
  [`FROM`](../wrapp/instructions.md#from) names. For one built `FROM <path>`, the parent's is the folder's
  fingerprint, as an input's path is fingerprinted; for one built from
  nothing, it's an empty tree. Its own inputs are:
  - its text as planned (its keyword, options and arguments, every value
    worked out), but not where it was written (its file, line and `via`)
    nor its stage's name, so a comment added above it keeps its layer; and
    the builder's revision for that [instruction](../glossary.md#instruction);
  - each [process](../glossary.md#process) started and [mount](../glossary.md#mount) in place beside it, as planned
    ([wrapp/processes-and-mounts.md § "Layers"](../wrapp/processes-and-mounts.md#layers));
  - a fingerprint of each [source](../glossary.md#source) it reads from outside the tree
    ([What a source adds to a key](#what-a-source-adds-to-a-key)), an
    execute step's included: each `fs-access` path, each `downloads` path
    but a URL it didn't pin (in its needs, as a `RUN`'s request is in its
    command), and its mounts' sources. A download's `headers` are left out
    of its needs there, as they say how it's fetched, not what
    ([extensions/extension-protocol.md § "A download's headers"](../extensions/extension-protocol.md#a-downloads-headers));
  - for an execute step, each of its declared calls' own inputs, as the
    call written out as a step would have them. They are its sources (an
    `ADD`'s file, a call's unpinned download fetched while looking for the
    layer, which the call then adds, its mounts' sources, what a command
    may read), the stores it reaches and the programs it uses. A call that writes a store
    counts as the step writing it, so one that writes a session store means
    the step is never restored;
  - the key of a stage it copies from;
  - the implementation of every [executable handler](../glossary.md#executable-handler) it uses (a
    [code instruction](../glossary.md#code-instruction), or the [command runner](../glossary.md#command-runner), [editor](../glossary.md#editor), [path scheme](../glossary.md#path-scheme) or
    [unpacker](../glossary.md#unpacker) that handles it): the hash of its executable or bundle, or
    wrappa's revision of a [core module](../glossary.md#core-module)'s; and a code instruction's
    declared calls. A registered handler that's a block is in the key as its
    steps are, planned. A command runner's steps (a block's, or those its
    program answered with, and their calls) are part of the step: each is
    in its key as a call is, what it reads beside the tree included, and
    one that writes a session store means the step is never restored.
    A path scheme counts whether it downloads what the step reads or only
    resolves its path, and when it resolves a path among a code
    instruction's options or arguments, in the key of each of the use's
    execute steps. An `ADD` that unpacks holds every registered unpacker
    that could unpack each level, newest first, rather than which one does.
    Which one does follows from them and the archive, which the key holds
    already. So the key is the same whether it's chosen while planning or
    when built, and a layer kept by a build that chose it when built is
    restored by one that chose it while planning. A program among them is
    in the key with the context it's asked in, its folder written from the
    `.wap` file's folder (`.`, `modules/zstd`), in full only when it's
    outside it, so the same project in another folder keeps its layers;
  - each [store](../glossary.md#store) it mounts, reads by a `store://`
    path, or names in a handler's `stores` need (a build never reaches a
    kept one, [wrapp/stores.md](../wrapp/stores.md)):
    - **its identity**, always: its retention, its sharing, its
      [store key](../glossary.md#store-key), and its app id when it's
      shared by `app-bundle-id`, which is what decides its folder. So a
      step that reaches a store shared by an app is keyed to that app, and
      its layer is never shared with another app's build; a build's
      session stores have no app id, and don't key a step to one;
    - **a fingerprint of what it holds**, as an input's path is
      fingerprinted, so a step that reads a cache store runs again when it
      changes, unless the step says the store's changes don't change what
      it writes. It says so with `rebuild-on-contents-change=false` on the
      mount (a
      module's mount type's included), on `ADD`, or in the handler's need
      ([extensions/extension-protocol.md § "What it needs"](../extensions/extension-protocol.md#what-it-needs)).
      A step that says so of a store that does change what it writes gets
      stale layers restored. A step that writes a kept or cache store it
      mounts, with the fingerprint on, runs again on every build: its own
      write changes what the store holds, so the next build's key for it
      differs from the layer's. `rebuild-on-contents-change=false` is the way
      out, when what the step writes doesn't depend on what the store held;
    - **a step that writes a [session store](../wrapp/stores.md#where-each-lives)**
      (mounts it writable, or runs beside a `MOUNT` that does) **is never
      restored, whatever its options**: the store is new with each build, so
      what the step wrote there is only there if it runs. Its key holds the
      build's own session, so every key after it in its stage, and in a stage
      built `FROM` it or copying from it, is new with each build too, and
      none of them keeps a layer. A step that only reads a session store
      another step wrote has, in place of a fingerprint, a hash of what it
      holds, as its files' times are new with each build;
  - a hash of each program a step uses outside macOS and its interpreter
    ([A script's interpreter](#a-scripts-interpreter)), and the step's
    `PATH`;
  - which [unpacker](../glossary.md#unpacker) unpacks what it unpacks,
    or, when that's decided when built, the implementation of every
    candidate, newest first, as which one is chosen, and what it does,
    depends on each of them.

  So a change anywhere changes every key after it, and none before.

</details>

<details>
<summary>Full rules: restoring, keeping, the cache policy, misses and pruning</summary>

- **A build restores the deepest layer each stage has kept**, and runs from
  the step after it. It reports the [triggers](../glossary.md#trigger)
  that follow the [run order](../glossary.md#run-order) (a `TRIGGER`
  between steps, a [state](../glossary.md#state) changing, an
  `ON CONDITION`'s condition becoming true) of the steps it covers again,
  in order, from the [plan](../glossary.md#plan) being built. Triggers that
  follow a process (a log, a file) aren't replayed, as a restored layer
  never ran it
  ([wrapp/states-and-signals.md § "Its signals"](../wrapp/states-and-signals.md#its-signals),
  [execution-model.md § "What a restored layer replays"](../execution-model.md#what-a-restored-layer-replays)).
  A stage nothing still to run reads isn't built at all, but its steps
  are reported as restored all the same
  ([swift-api.md § "The builder's events"](../swift-api.md#the-builders-events)).
- **The build's end steps keep one layer**
  ([`ON BUILD END`](../wrapp/instructions.md#on-build-end)), of the
  finished tree, keyed on the target's last step's key and on the end
  steps themselves, so a build restored entirely from the cache doesn't
  run them again. It's kept with no end steps too, and when the target's
  last step keeps none (an `ADD`), so a build restored entirely restores
  the finished tree.
- **Where a layer is kept is wrappa's to decide**, for what saves the most
  time and space, and may change from one version of wrappa to the next.
  Which steps share a layer never changes what a build makes, only what a
  later build can restore, so a [`.wap` file](../glossary.md#wap-file) can't depend on it. Docker keeps
  one for every instruction, so a Dockerfile chains commands with `&&` to keep
  a file one command makes and a later one removes out of every layer. Here,
  steps written apart can share one.
- **Today, a layer is kept after a step where one is worth it**: at the end
  of a `LAYER-HINT` [block](../glossary.md#block), whatever its steps are
  (`ADD`s alone included); at the end of a stage another is built or copied
  from; and after a `RUN` or an execute step. None is kept inside a
  `LAYER-HINT` block, and never while a started process is alive or a
  `MOUNT`'s mount in place; the next is then kept at the first point after
  where nothing is. A code instruction whose steps are all instruction
  steps is expanded, and each of its steps is layered as that instruction is, so an
  `ADD` among them keeps none.
- **`LAYER-HINT` is a hint, not a promise**: it says its steps are worth one
  layer, kept after the last, and none between them. wrappa follows it
  unless it has a reason not to, such as a process still alive or a mount
  still in place at its end. The layer is then kept at the first point
  after where nothing is, and wrappa logs the reason, as a `warning` event
  at the `LAYER-HINT`
  ([swift-api.md § "The builder's events"](../swift-api.md#the-builders-events)).
- **What is cached is a policy**: `all` by default, or `off`, which restores
  no layer and keeps none (`wrappa build --cache`, [cli.md](../cli.md#wrappa-build)),
  and writes nothing beside them either (the hash cache, the
  [interpreter record](#a-scripts-interpreter), what explains a miss), nor
  prunes. A plan reads the hash cache and the interpreter record, to work out
  its keys, but writes neither: only a build keeping layers does.
- **Every layer keeps its key's inputs**, so a miss is explained. The build
  logs, in the `layers` category
  ([swift-api.md § "Configuring"](../swift-api.md#configuring)), which
  inputs differ, each named (a source by its path, an input by its name),
  from the layer last used for the same slot. The slot is the same step of
  the same build, by the built `.wap` file's real path, the
  target, the stage, and the step's `at` with its `via`
  ([planning.md § "Its schema"](planning.md#its-schema)).
- **A layer is put in place whole**, under a lock on its key, so none is ever
  taken half made.
- **Restoring clones** (`clonefile`), which costs nothing until a file
  changes; across volumes the layer is copied, and the log says so.
- **Pruned by use**: layers unused for 30 days, then the least recently used
  beyond 40 GB, are removed, never one a build is using. wrappa prunes after
  each build, in the background, so a build never waits for it; a
  [caller](../glossary.md#caller) of the [Swift API](../swift-api.md) can set other limits, or
  none and prune when it chooses
  ([swift-api.md § "Configuring"](../swift-api.md#configuring)), and
  `wrappa clean layers --prune` prunes now
  ([cli.md § "wrappa clean layers"](../cli.md#wrappa-clean-layers)).

</details>

## What a source adds to a key

A step's key holds what it reads from outside the tree, by its kind of
source. Most are known when the build is planned; the rest are found while
looking for a layer to restore, below.

| Source | Is in the key as |
| --- | --- |
| A file or folder of the `.wap` file's folder, or a [module](../glossary.md#module)'s | Its hash: a file's SHA-256, a folder's [folder checksum](../wrapp/instructions.md#add) |
| A file or folder an allowed path allows | Its hash, as above |
| Every allowed path, for a `RUN` or `START`, whether or not its command names it | A hash of what it holds ([An allowed path's hash](#an-allowed-paths-hash)). Not with `--allow-path=*`, which allows the whole Mac: then no allowed path is in the key |
| A file or folder an [input](../glossary.md#input)'s path gives, or in it | Its fingerprint (below) |
| Every input's path, for a `RUN` or `START`, whether or not its command names it | Its fingerprint |
| What an `ADD` copies from the Mac without `--chmod` | Its files' modes too (their permission bits), as `ADD` keeps them |
| A file or folder pinned by a checksum | The checksum |
| A download pinned by a checksum | The checksum |
| A download without one (an `ADD` of a URL) | The hash of what was downloaded |
| A download without one that a registered scheme's handler makes | Nothing before the step runs: it's got only then, so the step's key isn't known, and no layer is restored or kept for it or the steps after it in its stage |
| `stage://<stage>/<path>` | The key of that stage's last step |
| `store://<store>/<path>` | The store's identity, and a fingerprint of what it holds unless `rebuild-on-contents-change=false`, as a mounted store's are |
| A session store an earlier step of the build wrote | A hash of what it holds, not a fingerprint |
| An input's [value](../glossary.md#value) that isn't a path | The value |

<details>
<summary>Full rules: fingerprints, hashes, and keys found while building</summary>

- **A fingerprint is quick to read and changes when the contents do**: for a
  file, its size, mode and modification time; for a folder, each entry
  beneath it, at every depth, by its path, kind (file, folder, link), size,
  mode and modification time, and each link's target. An input's path is fingerprinted
  rather than hashed, as a disc or an installed game can be gigabytes, and
  the person gives it again on every build.
- **A hash is worked out once while its file is unchanged**. The hash cache,
  beside the layer cache, keeps each file's hash by its device, inode, size,
  mode, and modification and change times. It keeps each folder's by the
  same of every entry beneath it, so a change of contents or mode is seen even with a
  modification time put back. A folder is still walked on every build to see
  whether it changed, so an allowed path that's a big folder costs a walk of
  it each build.
- **What's only known once something is fetched is found while looking for a
  layer.** A download without a checksum is downloaded, and an archive only a
  build has (a download not yet in the cache) is read to choose its unpacker,
  before the build decides which layer to restore, and each folds into the
  keys from that step on. So a URL whose file changed upstream makes its step
  and every step after it fresh, and one that didn't restores as usual. The
  plan shows such a key as worked out when built.
- **A store an earlier step of this build writes** makes the key of a step
  that reaches it worked out when the build reaches that step, as what it
  holds then is only known then. Fingerprinting a store doesn't take its
  lock ([wrapp/stores.md § "How a lock is held"](../wrapp/stores.md#how-a-lock-is-held)).

</details>

## An allowed path's hash

A `RUN` or `START` may read anything an allowed path allows, so its key holds
a hash of what each one holds, whether or not its command names it. It's
wrappa's own hash, not the [folder checksum](../wrapp/instructions.md#add).
What wrappa builds, its caches and every input's path are left out of it.

<details>
<summary>Full rules: what's in the hash, and what's left out</summary>

- **Each entry beneath it is in it on its own**, by its path and kind: a
  file by its hash and whether its owner may run it, a link by its target,
  a folder by its name. So one entry that can't be read never hides a change
  to the rest:
  - a file wrappa can't read is in it by its size, mode and modification
    time, and a folder it can't list by the same;
  - a special file (a FIFO, a socket, a device) by its kind alone, as
    reading one could wait forever or never end.
- **Some things are left out, wherever they are beneath it**, as what's in
  them is wrappa's own or in the key already, and keeping them in would make
  every build miss:
  - the `.wap` files the plan was read from (each step's text is in its key
    already);
  - every app wrappa built: a folder ending `.app` that holds
    `Contents/Resources/wrappa/launch.json`, the app being built among
    them, whichever `--out` it's built to;
  - an app being staged beside its destination
    (`.<app name>.wrappa-staging-<build id>`,
    [swift-api.md § "Staging"](../swift-api.md#staging)), and the
    destination;
  - wrappa's caches (the layer cache, the hash cache, staging) and the
    download cache ([caching.md](caching.md));
  - every input's path, which is in the key by its fingerprint instead, so
    `--allow-path ~/Games --input disc=~/Games/Disc` doesn't hash the disc.
- **A plan's keys are the build's**: nothing left out depends on where the
  build puts its app.

</details>

## A script's interpreter

A step that runs a script in the tree (`RUN tools/build.sh`, put there by an
earlier step) uses the interpreter its shebang names, which is part of its
key. The tree a step starts from is fixed by the key before it, so the
shebang is a fact of that key, and planning finds it without running
anything:

1. **The interpreter record**, beside the layer cache, maps `<key before>`
   and the script's path to the interpreter its shebang names. If it's
   there, the interpreter is resolved on this Mac as any program is
   ([isolation.md § "How one is resolved"](../isolation.md#how-one-is-resolved)),
   and the keys carry on.
2. **Otherwise, the layer at that key**, if one was kept, is read for the
   shebang.
3. **Otherwise, the step's source**, if an `ADD` of a file of the Mac's, an
   input's or another stage's put the script there and nothing since could
   have changed it, is read.
4. **Only when none of these knows** does the step's key wait until the
   build reaches it, and with it every key after it, so no layer beyond it
   is restored until then.

What's found is recorded, so the next build with the same key before finds
it in the record. The plan shows the interpreter as found, or as `decided
when built`, and `lint` checks it only when it's known.
