# Build layers

What a build makes that the next build would make the same is kept as a
*[layer](../glossary.md#layer)*, in `~/Library/Caches/wrappa/layers/<key>/`: a [tree](../glossary.md#tree) as it was after a
[step](../glossary.md#step), with its key, when it was made and last used, and its size.

- **Every step has a key**, a hash of its parent's (the step before it, or for
  a [stage](../glossary.md#stage)'s first, the last of the stage it's built from; for one built
  `FROM <path>`, the folder's fingerprint, as an input's path is
  fingerprinted; and for one built from nothing, an empty tree) and its own
  inputs, every one of them, so a layer is restored only when the step would
  make it again:
  - its text as planned (its keyword, options and arguments, every value
    worked out), but not where it was written (its file, line and `via`)
    nor its stage's name, so a comment added above it keeps its layer; and
    the builder's revision for that [instruction](../glossary.md#instruction);
  - each [process](../glossary.md#process) started and [mount](../glossary.md#mount) in place beside it, as planned
    ([wrappfile/processes-and-mounts.md § "Layers"](../wrappfile/processes-and-mounts.md#layers));
  - a fingerprint of each [source](../glossary.md#source) it reads from outside the tree
    ([What a source adds to a key](#what-a-source-adds-to-a-key));
  - the key of a stage it copies from;
  - the implementation of every [executable handler](../glossary.md#executable-handler) it uses (a
    [code instruction](../glossary.md#code-instruction), or the [command runner](../glossary.md#command-runner), [editor](../glossary.md#editor), [path scheme](../glossary.md#path-scheme) or
    [unpacker](../glossary.md#unpacker) that handles it): the hash of its executable or bundle, or
    wrappa's revision of a [core module](../glossary.md#core-module)'s; and a code instruction's
    declared calls;
  - each [store](../glossary.md#store) it mounts, reads by a `store://`
    path, or names in a handler's `stores` need (a build never reaches a
    kept one, [wrappfile/stores.md](../wrappfile/stores.md)):
    - **its identity**, always: its retention, its sharing, its
      [store key](../glossary.md#store-key), and its app id when it's
      shared by `app-bundle-id`, which is what decides its folder. So a
      step that reaches a store shared by an app is keyed to that app, and
      its layer is never shared with another app's build; a build's
      session stores have no app id, and don't key a step to one;
    - **a fingerprint of what it holds**, as an input's path is
      fingerprinted, so a step that reads a cache store runs again when it
      changes, unless the step says the store's changes don't change what
      it writes: `rebuild-on-contents-change=false` on the mount (a
      module's mount type's included), on `ADD`, or in the handler's need
      ([extensions/extension-protocol.md § "What it needs"](../extensions/extension-protocol.md#what-it-needs)).
      A step that says so of a store that does change what it writes gets
      stale layers restored. A step that writes a store it mounts, with the
      fingerprint on, runs again on every build: its own write changes what
      the store holds, so the next build's key for it differs from the
      layer's. `rebuild-on-contents-change=false` is the way out, when what
      the step writes doesn't depend on what the store held;
  - a hash of each program a step uses outside macOS and its interpreter
    ([A script's interpreter](#a-scripts-interpreter)), and the step's
    `PATH`;
  - which [unpacker](../glossary.md#unpacker) unpacks what it unpacks.

  So a change anywhere changes every key after it, and none before.
- **A build restores the deepest layer each stage has kept**, reports the
  [triggers](../glossary.md#trigger) that follow the [run order](../glossary.md#run-order) (a `TRIGGER` between steps, a [state](../glossary.md#state)
  changing, an `ON CONDITION`'s condition becoming true) of the steps it covers again, in order, from the [plan](../glossary.md#plan) being
  built, and runs from the step after it. Triggers that follow a process (a
  log, a file) aren't replayed, as a restored layer never ran it
  ([wrappfile/states-and-signals.md § "Its signals"](../wrappfile/states-and-signals.md#its-signals),
  [execution-model.md § "What a restored layer replays"](../execution-model.md#what-a-restored-layer-replays)). A stage nothing still to run reads isn't
  built at all.
- **The build's end steps keep one layer**
  ([`ON BUILD END`](../wrappfile/instructions.md#on-build-end)), of the
  finished tree, keyed on the target's last step's key and on the end
  steps themselves, so a build restored entirely from the cache doesn't
  run them again. It's kept with no end steps too, and when the target's
  last step keeps none (an `ADD`), so a build restored entirely restores
  the finished tree.
- **Where a layer is kept is wrappa's to decide**, for what saves the most
  time and space, and may change from one version of wrappa to the next.
  Which steps share a layer never changes what a build makes, only what a
  later build can restore, so a [Wrappfile](../glossary.md#wrappfile) can't depend on it. Docker keeps
  one for every instruction, so a Dockerfile chains commands with `&&` to keep
  a file one command makes and a later one removes out of every layer. Here,
  steps written apart can share one.
- **Today, a layer is kept after a step where one is worth it**: at the end of a
  `LAYER-HINT` [block](../glossary.md#block), whatever its steps are (`ADD`s alone included); at the end of a stage another is built or copied from;
  and after a `RUN` or an execute step; but not inside a `LAYER-HINT`
  block, and never while a started process is alive or a `MOUNT`'s mount in
  place, when the next is kept at the first point after where nothing is. A code instruction whose steps are all instructions is
  expanded, and each of its steps is layered as that instruction is, so an
  `ADD` among them keeps none.
- **`LAYER-HINT` is a hint, not a promise**: it says its steps are worth one
  layer, kept after the last, and none between them. wrappa follows it
  unless it has a reason not to, such as a process still alive or a mount
  still in place at its end (the layer is then kept at the first point
  after where nothing is), and logs the reason, as a `warning` event at the
  `LAYER-HINT`
  ([wrappfile/states-and-signals.md § "The builder's events"](../wrappfile/states-and-signals.md#the-builders-events)).
- **What is cached is a policy**: `all` by default, or `off`, which restores
  no layer and keeps none (`wrappa build --cache`, [cli.md](../cli.md#wrappa-build)).
- **Every layer keeps its key's inputs**, so a miss is explained: the build
  logs, in the `layers` category
  ([swift-api.md § "Configuring"](../swift-api.md#configuring)), which
  inputs differ, each named (a source by its path, an input by its name),
  from the layer last used for the same slot: the
  same step of the same build, by the built Wrappfile's real path, the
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

## What a source adds to a key

A step's key holds what it reads from outside the tree, by its kind of
source. Most are known when the build is planned; the rest are found while
looking for a layer to restore, below.

| Source | Is in the key as |
| --- | --- |
| A file or folder of the Wrappfile's folder, or a [module](../glossary.md#module)'s | Its hash: a file's SHA-256, a folder's [folder checksum](../wrappfile/instructions.md#add) |
| A file or folder an allowed path allows | Its hash, as above |
| A file or folder an [input](../glossary.md#input)'s path gives, or in it | Its fingerprint (below) |
| A file or folder pinned by a checksum | The checksum |
| A download pinned by a checksum | The checksum |
| A download without one (an `ADD` of a URL) | The hash of what was downloaded |
| `stage://<stage>/<path>` | The key of that stage's last step |
| `store://<store>/<path>` | The store's identity, and a fingerprint of what it holds unless `rebuild-on-contents-change=false`, as a mounted store's are |
| An input's [value](../glossary.md#value) that isn't a path | The value |

- **A fingerprint is quick to read and changes when the contents do**: for a
  file, its size and modification time; for a folder, each entry beneath it,
  at every depth, by its path, kind (file, folder, link), size and
  modification time, and each link's target. An input's path is fingerprinted
  rather than hashed, as a disc or an installed game can be gigabytes, and
  the person gives it again on every build.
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
  lock ([wrappfile/stores.md § "How a lock is held"](../wrappfile/stores.md#how-a-lock-is-held)).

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
