# What a build keeps

What a build keeps on the Mac between builds, so the next one does less. There
are three caches, in caches folders macOS may clear when it needs space:

| Cache | Keeps | Where | Cleared by |
| --- | --- | --- | --- |
| [The layer cache](#layers) | [Trees](../glossary.md#tree) as they were after a [step](../glossary.md#step) | `~/Library/Caches/wrappa/layers/` | Pruning after each build, and [`wrappa clean layers`](../cli/clean.md) |
| [The download cache](#the-download-cache) | Every pinned file a build downloaded, by its hash, for every account | `/Library/Caches/wrappa/downloads/` | No command yet |
| [Cache stores](../wrapp/stores.md#where-each-lives) | [Stores](../glossary.md#store) declared `--retention=cache` | `~/Library/Caches/<app id>/stores/`, or `~/Library/Caches/wrappa/stores/` for one shared by key | [`wrappa store remove`](../cli/store.md) |

A cache only saves work. A build that finds one empty, or cleared, does the
work again and gets the same result.

## Layers

What a build makes that the next build would make the same is kept as a
*[layer](../glossary.md#layer)*: a [tree](../glossary.md#tree) as it was after a
[step](../glossary.md#step). The next build restores the layer instead of
running those steps again.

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
  `wrappa clean layers` empties the cache ([cli/clean.md](../cli/clean.md)).
- An `ADD` of a URL with no `--checksum` is downloaded on every build, to see
  whether it changed. With a checksum, its key is known without a download.
- A `RUN` with the network is kept by its text, not by what it downloads. So a
  `RUN --network=default` isn't run again when what it downloads changes.
- Layers unused for 30 days, then the least recently used beyond 40 GB, are
  removed after each build.

> **Familiar with Docker?** Docker keeps a layer for every instruction. wrappa
> decides where to keep layers itself, so commands needn't be chained with `&&`
> to keep a file out of a layer. [`LAYER-HINT`](../wrapp/instructions/layer-hint.md)
> says several steps are worth one layer. As Docker lists a cached step as
> `CACHED`, `wrappa build` shows `cached` beside each step a layer saved it
> running, those of a stage it didn't need to build at all included.

### What makes a step run again

Every step has a *key*, a hash of the key of the step before it and of every
input of its own. A layer is restored only when the step would make it again,
so a change to any input runs the step, and every step after it.

| A step's input | What's in its key |
| --- | --- |
| Its text as planned | Its keyword, options and arguments, with every value worked out. Where it's written isn't in it, nor its [stage](../glossary.md#stage)'s name, so a comment added above it keeps its layer |
| What's in its [`WITH`](../wrapp/syntax.md#with-whats-attached-to-a-statement) | Each `MOUNT`, and each `ON` whose body holds a `STOP`, `FAIL` or `READY`: what it listens to, its conditions, those commands, and the variables they read, as they are at the statement. When it listens to a signal, what triggers that signal is in it too: its watcher, and any `ON` that triggers it. An `ON` that leads to no such command isn't in it, as it changes nothing the step makes. A code instruction's step also has whether it's [run as a process](../extensions/executable-handlers.md#as-a-process), which an `ON` can decide |
| What's beside it | Each [process](../glossary.md#process) started and [mount](../glossary.md#mount) in place, as planned ([wrapp/processes-and-mounts.md § "Layers"](../wrapp/processes-and-mounts.md#layers)) |
| Each [source](../glossary.md#source) it reads from outside the tree | Its hash, its checksum or a fingerprint ([What a source adds to a key](#what-a-source-adds-to-a-key)) |
| A stage it copies from | The key of that stage's last step |
| Each [store](../glossary.md#store) it reaches | Which store it is, and a fingerprint of what it holds (below) |
| Each program it uses outside macOS | A hash of the program and of its interpreter ([A script's interpreter](#a-scripts-interpreter)), and the step's `PATH` |
| Each [executable handler](../glossary.md#executable-handler) that takes part | The hash of its executable or bundle, or wrappa's revision of a [core module](../glossary.md#core-module)'s |
| What unpacks an archive | Every registered [unpacker](../glossary.md#unpacker) that could, so the key is the same whether the one used is chosen while planning or when built |
| wrappa itself | The builder's revision, which changes with wrappa's code |

The step before a stage's first is the last of the stage it's built `FROM`. The
default build's top level counts as built from what its
[`FROM`](../wrapp/instructions/from.md) names. A stage built `FROM <path>`
starts from the folder's fingerprint, and one built from nothing from an empty
tree.

<details>
<summary>Full rules: stores, handlers and execute steps in a step's key</summary>

- **A store counts however the step reaches it**: by a mount, a `store://`
  path, or a handler's `stores` need. A build never reaches a kept one
  ([wrapp/stores.md § "What a build may reach"](../wrapp/stores.md#what-a-build-may-reach)).
  - **Its identity is always in the key**: its retention, its sharing, its
    [store key](../glossary.md#store-key), and its app id when it's shared by
    `app-bundle-id`. So a step that reaches a store shared by an app never
    shares its layer with another app's build. A build's session stores have
    no app id.
  - **A fingerprint of what it holds is too**, as an input's path is
    fingerprinted, so a step that reads a cache store runs again when the
    store changes. `--rebuild-on-contents-change=false` leaves the fingerprint
    out. It's an option of the mount (a module's mount type's included), of
    `ADD`, and of the handler's need
    ([extensions/protocol/needs.md § "What it needs"](../extensions/protocol/needs.md#what-it-needs)).
    A step that says so of a store that does change what it writes gets stale
    layers restored.
  - **A step that writes a cache store it mounts runs again on every build**,
    as its own write changes what the store holds. When what the step writes
    in the tree doesn't depend on what the store held,
    `--rebuild-on-contents-change=false` is the way out.
  - **A step that writes a [session store](../wrapp/stores.md#where-each-lives)
    is never restored**, whatever its options. That's one that mounts it
    writable, or runs beside a `MOUNT` that does. The store is new with each
    build, so what the step wrote there is only there if it runs. Every key
    after it is new with each build too, in its stage and in a stage built
    `FROM` it or copying from it, and none of them keeps a layer.
  - **A step that only reads a session store** another step wrote has a hash
    of what it holds in its key, as its files' times are new with each build.
- **An executable handler takes part** as a
  [code instruction](../glossary.md#code-instruction), a
  [command runner](../glossary.md#command-runner), an
  [editor](../glossary.md#editor), a mount type, a
  [path scheme](../glossary.md#path-scheme) or an unpacker.
  - A registered handler that's a block is in the key as its steps are.
  - A command runner's steps are part of the step, what they read beside the
    tree included. One that writes a session store means the step is never
    restored.
  - A path scheme counts whether it downloads what the step reads or only
    resolves its path. One that resolves a path among a code instruction's
    options or arguments is in the key of each of the use's execute steps.
  - An unpacker that's a program is keyed by its folder from the `.wap` file's,
    so where the project is doesn't change that part of the key.
- **An execute step's needs and declared calls are inputs of the step**.
  Each `fs-access` path, `downloads` path, mount and store it needs is in its
  key as a step's own would be, and so is what each call reads and uses. A call
  that writes a store counts as the step writing it.
  - A URL among its `downloads` with no checksum is in the key by its text
    only, as a `RUN`'s request is. A call's `ADD` of one is in it by what was
    downloaded, as any `ADD`'s is.
  - A download's `headers` are left out
    ([extensions/protocol/needs.md § "A download's headers"](../extensions/protocol/needs.md#a-downloads-headers)).

</details>

### Where a layer is kept

wrappa decides where a layer is kept, for what saves the most time and space,
and that may change from one version of wrappa to the next. Which steps share a
layer never changes what a build makes, only what a later build can restore. So
a [`.wap` file](../glossary.md#wap-file) can't depend on it. A layer is kept
after a step where one is worth it:

- after a `RUN` or an execute step;
- at the end of a `LAYER-HINT` [block](../glossary.md#block), whatever its steps
  are (`ADD`s alone included), and never inside one;
- at the end of a stage another is built or copied from;
- after the build's last step, of the finished tree.

None is kept while a started process is alive or a `MOUNT`'s mount in place.
The next is then kept at the first point after where nothing is.

<details>
<summary>Full rules: hints, code instructions and the build's end</summary>

- **`LAYER-HINT` is a hint, not a promise**: it says its steps are worth one
  layer, kept after the last, and none between them. wrappa follows it
  unless it has a reason not to, such as a process still alive or a mount
  still in place at its end. wrappa then logs the reason, as a `warning` event
  at the `LAYER-HINT`
  ([formats/events.md § "The builder's events"](../formats/events.md)).
- **A code instruction whose steps are all instruction steps is expanded**.
  Each of its steps is layered as that instruction is, so an `ADD` among them
  keeps none.
- **The build's end steps keep one layer**
  ([`ON BUILD END`](../wrapp/instructions/on.md#on-build-end)), of the
  finished tree. Its key holds the target's last step's key and the end steps
  themselves, so a build restored entirely from the cache doesn't run them
  again. It's kept with no end steps too, and when the target's last step keeps
  none (an `ADD`), so a build restored entirely restores the finished tree.

</details>

### Restoring a layer

- **A build restores the deepest layer each stage has kept**, and runs from
  the step after it.
- **A stage nothing still to run reads isn't built at all**, though its steps
  are reported as restored all the same
  ([formats/events.md § "The builder's events"](../formats/events.md)).
- **[Triggers](../glossary.md#trigger) that follow the
  [run order](../glossary.md#run-order) are reported again**, in order, for the
  steps a restored layer covers: a `TRIGGER` between steps, a
  [variable](../glossary.md#variable) changing, an `ON CONDITION`'s condition becoming
  true. They come from the [plan](../glossary.md#plan) being built. Those that
  follow a process (a log, a file) aren't, as a restored layer never ran it
  ([wrapp/variables-and-signals.md § "Its signals"](../wrapp/variables-and-signals.md#its-signals)).
- **A layer is put in place whole**, so none is ever taken half made.
- **Restoring costs nothing until a file changes**, as the layer is cloned.
  Across volumes it's copied, and the log says so.

### The cache policy and pruning

- **What is cached is a policy**: `all` by default, or `off`
  (`wrappa build --cache`, [cli/build.md](../cli/build.md)). `off` restores no
  layer, keeps none and prunes none. It neither reads nor writes what's
  recorded of what earlier builds ran, so no step says [why it ran](#why-a-step-ran) and
  no [statement is unchanged](#statements-unchanged-since-an-earlier-build).
- **Pruned by use**: layers unused for 30 days, then the least recently used
  beyond 40 GB, are removed, never one a build is using. What's recorded of
  earlier builds is pruned with them, once no build has reached it for
  as long as an unused layer is kept.
- **wrappa prunes after each build, in the background**, so a build never waits
  for it. `wrappa clean layers --prune` prunes at once
  ([cli/clean.md § "wrappa clean layers"](../cli/clean.md)). A
  [caller](../glossary.md#caller) of the [Swift API](../swift-api.md) can set
  other limits, or none and prune when it chooses
  ([swift-api.md § "Configuring"](../swift-api.md#configuring)).
- **Every step that runs keeps its key's inputs**, so a miss is explained
  ([Why a step ran](#why-a-step-ran)). The build also logs, in the
  `layers` category
  ([swift-api.md § "Configuring"](../swift-api.md#configuring)), each step
  that ran because it `changed`, with the inputs that differ, each named (a
  source by its path, an input by its name).

## What a source adds to a key

A step's key holds what it reads from outside the tree, by its kind of
source. Most are known when the build is planned. The rest are found while
looking for a layer to restore, below.

| Source | Is in the key as |
| --- | --- |
| A file or folder of the `.wap` file's folder, or a [module](../glossary.md#module)'s | Its hash: a file's SHA-256, a folder's [folder checksum](../wrapp/instructions/add.md) |
| A file or folder an allowed path allows | Its hash, as above |
| Every allowed path, for a `RUN` or `START`, whether or not its command names it | A hash of what it holds ([An allowed path's hash](#an-allowed-paths-hash)). Not with `--allow-path=*`, which allows the whole Mac: then no allowed path is in the key |
| A file or folder an [input](../glossary.md#input)'s path gives, or in it | Its fingerprint (below) |
| Every input's path, for a `RUN` or `START`, whether or not its command names it | Its fingerprint |
| What an `ADD` copies from the Mac, unless an octal `--chmod` sets its modes | Its files' modes too (their permission bits), as `ADD` keeps them, or a symbolic `--chmod` changes them |
| A file or folder pinned by a checksum | The checksum |
| A download pinned by a checksum | The checksum |
| A download without one (an `ADD` of a URL) | The hash of what was downloaded |
| A download without one that a registered scheme's handler makes | Nothing before the step runs: it's got only then, so the step's key isn't known, and no layer is restored or kept for it or the steps after it in its stage |
| `stage://<stage>/<path>` | The key of that stage's last step |
| `store://<store>/<path>` | The store's identity, and a fingerprint of what it holds unless `--rebuild-on-contents-change=false`, as a mounted store's are |
| A session store an earlier step of the build wrote | A hash of what it holds, not a fingerprint |
| An input's [value](../glossary.md#value) that isn't a path | The value |

<details>
<summary>Full rules: fingerprints, hashes, and keys found while building</summary>

- **A fingerprint is quick to read**, and stands for the contents: for a
  file, its size, mode and modification time; for a folder, each entry
  beneath it, at every depth. A file in it counts by its path, size, mode and
  modification time, a folder by its path and mode, and a link by its path and
  target. A
  file changed with all of those kept isn't noticed. An input's path is fingerprinted
  rather than hashed, as a disc or an installed game can be gigabytes, and
  the person gives it again on every build.
- **A hash is worked out once while its file is unchanged.** A change of
  contents or mode is seen even with a modification time put back. A folder is
  still walked on every build to see whether it changed, so an allowed path
  that's a big folder costs a walk of it each build.
- **A download without a checksum is fetched while looking for a layer**,
  before the build decides which one to restore, and its hash goes into the
  keys from that step on. So a URL whose file changed upstream makes its step
  and every step after it fresh, and one that didn't restores as usual. The
  plan shows such a key as worked out when built.
- **A store an earlier step of this build writes** makes the key of a step
  that reaches it worked out when the build reaches that step, as what it
  holds then is only known then.

</details>

## An allowed path's hash

A `RUN` or `START` may read anything an allowed path allows, so its key holds
a hash of what each one holds, whether or not its command names it. It's
wrappa's own hash, not the [folder checksum](../wrapp/instructions/add.md).

Some things beneath an allowed path are left out of its hash, so a build into
an allowed folder doesn't miss every time:

- the `.wap` files the plan was read from, as each step's text is in its key
  already;
- every app wrappa built, the one being built among them, and an app being
  staged;
- wrappa's caches;
- every input's path, which is in the key by its fingerprint instead, so
  `--allow-path ~/Games --input disc=~/Games/Disc` doesn't hash the disc.

An entry wrappa can't read never hides a change to the rest. A plan's keys are
the build's, as nothing in the hash depends on where the build puts its app.

## A script's interpreter

A step that runs a script in the tree (`RUN tools/build.sh`, put there by an
earlier step) uses the interpreter its shebang names, which is part of its
key. wrappa finds it without running anything, from what earlier builds
recorded, a kept layer, or the file an `ADD` put there. It's resolved on this
Mac as any program is
([isolation.md § "How one is resolved"](../isolation.md#how-one-is-resolved)).

Only when none of these knows does the step's key wait until the build reaches
it. With it wait every key after it, so no layer beyond it is restored until
then. What's found is recorded for the next build.

The plan shows the interpreter as found, or as `decided when built`, and `lint`
checks it only when it's known.

## Why a step ran

A build says why a step ran rather than being restored. It says so on the
first step of a chain that ran: a step after it
ran because that one did, and has no reason of its own. `wrappa build -v`
shows the reason as a label under the step
([cli/build.md § "Progress"](../cli/build.md#progress)), and the builder's events give
it as `statement-reached`'s `cache-miss-reason`
([formats/events.md § "The builder's events"](../formats/events.md)).

```text
     0.1s │      ADD icon.icns Resources/icon.icns
          │          (Changed: icon.icns)
```

| Reason | When | Label |
| --- | --- | --- |
| `changed` | An earlier build ran another key after the same key before it: the step, or something it reads, changed | A row for each input that differs: `(Changed: icon.icns)`, `(Changed: const.scummvm-version, "2026.4.0" → "2026.5.0")`, `(Changed: its text, "RUN make" → "RUN make install")` |
| `new` | No earlier build ran a step after the same key before it, though one reached that key; or the step it ran there is a different one: another instruction, or a step this one was inserted before | `(New: no earlier build had a step here)` |
| `pruned` | The step's key is the one an earlier build ran, and a layer is kept after it, but the cache no longer holds that layer | `(Unchanged, but its layer was pruned)` |
| `from`, with `stage` or `folder` | A [stage](../glossary.md#stage)'s first step that ran because a step of the stage it's built `FROM` ran with a key no earlier build had, or because the folder it's built `FROM` (`FROM <path>`) holds something else | `(Built FROM scummvm, which changed)`, `(Built FROM ~/base, which changed)` |
| `always` | The step can never be restored: it writes a [session store](../wrapp/stores.md#where-each-lives) (`session-store`), or what it downloads is only known when it's built (`known-when-built`) | `(Runs on every build: it writes a session store)`, `(Runs on every build: what it downloads is only known when built)` |

**Good to know**

- **A comment or a blank line added above a step changes nothing**: the
  reason is found by the key before the step, never by its place in the
  file.
- A step that ran with its own key unchanged, where no layer is kept after
  it (an `ADD`, or a step inside a `LAYER-HINT` block), has no reason: a
  later step whose change made the build restore an earlier layer has one.
- No reason is given for a restored step, a statement worked out while
  planning, with `--cache off`, or in the first build of a `.wap` file and
  target, which has nothing to compare with.
- Only the latest run after each key is remembered. So builds that alternate
  (`--input edition=cd`, then `floppy`) each compare with the other, and say
  `changed`.

## Statements unchanged since an earlier build

A build says, of each statement it reaches, whether an earlier build reached
it the same way. `wrappa build` mutes a statement that's unchanged
([cli/build.md § "Progress"](../cli/build.md#progress)), and the builder's events give it
as `statement-reached`'s `unchanged`
([formats/events.md § "The builder's events"](../formats/events.md)).

- **A step is unchanged when it's restored** from a layer.
- **Any other statement is unchanged when an earlier build reached it in the
  same planned form**, after the same statements worked out while planning,
  and every step before it in its chain was restored. Its chain is its stage
  and the stages it's built `FROM`.
- **A statement worked out while planning that changes** changes every
  statement the run order reaches after it until the next step. It reaches a
  step only through what it changes in the step's key, such as a value the step
  reads. A step whose key changes runs, and every statement after it in its
  chain is then changed.
- **An earlier build is one of the same `.wap` file and target.** Where a
  statement is written doesn't count, so a comment added above it changes
  nothing.

With `--cache off`, no statement is unchanged.

## The download cache

The download cache holds the downloads that are pinned by their SHA-256, so
each is fetched once per Mac:

- an [`ADD --checksum`](../wrapp/instructions/add.md) of a URL;
- a `RUN`'s `fetch` [mount](../glossary.md#mount) (`--sha256`);
- an [executable handler](../glossary.md#executable-handler)'s download, declared
  or asked for with a `checksum`
  ([extensions/protocol/needs.md § "`download`: getting a file"](../extensions/protocol/needs.md#download-getting-a-file)).

**An `ADD` of a URL without `--checksum` isn't cached**: nothing names it before
it's downloaded. It's downloaded on every build, as the build works out its
step's [layer](../glossary.md#layer) key
([What a source adds to a key](#what-a-source-adds-to-a-key)), and the step
adds that file.

- **Downloads are kept by their hash**, in
  `/Library/Caches/wrappa/downloads/<sha256>`, whatever the URL, whichever
  [`.wap` file](../glossary.md#wap-file) or [app](../glossary.md#app) asks for
  it, and whichever account builds it. The account's own
  `~/Library/Caches/wrappa/downloads/` is used instead where the shared folder
  can't be used safely.
- **Whichever URL filled it, any later build finds it**: a download's main
  URL or one of its [mirrors](../glossary.md#mirror) (`ADD --mirror`, a
  `fetch` mount's `--mirror`), tried in order when the one before fails.
- **A build looks in the cache before downloading.** A file already there is
  used without touching the network. A [caller](../glossary.md#caller) of
  the [Swift API](../swift-api.md) can give providers that are asked first, by the checksum,
  such as a game's shipped downloads. What one gives is checked against the
  checksum as a download is
  ([swift-api.md § "Configuring"](../swift-api.md#configuring)).
- **The hash alone decides.** A downloaded file whose hash isn't the one
  pinned is never kept, and fails the step, so an error page served with a
  200, or a file replaced upstream, is never used or cached. The response's
  status code isn't trusted. With mirrors, the step fails only once every
  URL has, its error listing each and why.
- **One account's change to a cached file never reaches another's build**, nor
  does a copy cut short. A file another account added is checked against its
  hash before it's used. One that doesn't match is downloaded again.
- **Builds share the cache safely**, at once and across accounts. A build never
  finds a file half downloaded. A second build that needs a file another is
  downloading waits for it, for an hour at most, and says which build it's
  waiting for ([formats/events.md § "Locks"](../formats/events.md#locks)).
- **Downloading is polite**: one download at a time from each host, in each
  process using wrappa, with a User-Agent naming wrappa. On a 429 or 503 it
  waits as `Retry-After` says, three times at most, and only then tries the
  next mirror, if there is one. An interrupted download is resumed where the
  server allows it.
- **What's cached is the file as downloaded.** Unpacking it
  (`ADD --unpack`) happens in the step, each time it runs: it isn't kept in
  the download cache, and no layer is kept for an `ADD` on its own.
- **A local file pinned by a checksum** (`ADD --checksum=… <path>`) is
  read where it is, and not copied into the cache.
- **The cache holds files only.** A folder a registered
  [path scheme](../glossary.md#path-scheme)'s handler downloads, pinned by its
  folder checksum, is checked and used but never kept. It's downloaded each
  time a step reads it ([extensions/extension-points.md § "Downloading"](../extensions/extension-points.md#downloading)).

> **Not yet supported:** pruning downloads, and a command to clear them. As the
> folder is shared, an account can remove only the files it added.
