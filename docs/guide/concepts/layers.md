# Layers: why rebuilds are fast

The first build of an app can take a while: it downloads programs, unpacks
them and runs installers. The second build of the same `.wap` file is
usually quick. This page explains why, and what that means for the order
of your statements.

## Each step's result is kept

After a step worth keeping, such as a `RUN`, wrappa saves the app's files as
they are at that point. That saved copy is a *layer*. Each layer has a key,
worked out from everything that went into the step: its text, the files it
read, the programs it used, and the key of the step before it.

The next build works out the same keys before running anything. When a
layer with a step's key is already kept, wrappa puts that layer in place
instead of running the steps it covers. It runs only the steps after the
deepest layer it found.

```text
 step 1  ADD ScummVM    ┐
 step 2  ADD the game   ┘ layer kept  ◀── restored: keys unchanged
 step 3  ADD scummvm.ini              ◀── you edited this file: runs again
```

## A change runs that step again, and the ones after it

A step's key includes the key of the step before it. So **a change to a step
runs that step again, and every step after it, but never one before it**.
Editing a file an `ADD` copies, changing a `RUN`'s command, or updating a
download's checksum all count as changes.

That's why it pays to put what changes least at the top:

```wrapp
# Beneath a Steel Sky, ordered so that what changes least comes first.
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky
STORE settings --key=com.example.beneath-a-steel-sky.settings

LAYER-HINT                                  # one layer, kept after both downloads
  ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
      --unpack=ScummVM.app \
      https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
      Resources/ScummVM.app                 # changes when you update ScummVM
  ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \
      --unpack \
      "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
      Resources/                            # never changes
END
ADD scummvm.ini Resources/scummvm.ini       # changes most: editing it runs only this step again

LAUNCH
  RUN [ -e "${store.settings}/scummvm.ini" ] || cp Resources/scummvm.ini "${store.settings}/scummvm.ini"
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --config="${store.settings}/scummvm.ini" \
      --path=Resources/bass-cd-1.2 --auto-detect
END
```

wrappa decides where to keep layers itself. It keeps one after a `RUN`, at
the end of a stage another builds on or copies from, at the end of a
`LAYER-HINT` block, and of the finished app at the build's end. An `ADD`
partway through a build keeps none of its own, so the block above asks for one
layer after the two downloads
([LAYER-HINT](../../wrapp/instructions/layer-hint.md)).

> **Familiar with Docker?** Docker caches its builds the same way, except that
> it keeps a layer for every instruction. wrappa chooses the layers, so you
> needn't chain commands with `&&` to keep a file out of one.

## The download cache

Downloads have a cache of their own. A file downloaded with a checksum is
kept by that checksum, so each file is fetched once per Mac. A later build,
of this app or any other, finds it there without touching the network
([The download cache](../../building/what-builds-keep.md#the-download-cache)).

A checksum helps the layers too. With one, wrappa knows a download's key
without downloading it. Without one, it has to download the file on every
build to see whether it changed.

## Clearing the caches

Every cache only saves work. A build that finds one empty does the work
again and makes the same app.

- `wrappa build --cache off` builds without restoring or keeping any layer.
- `wrappa clean layers` removes every layer, and `--prune` removes only old
  ones.
- Layers unused for 30 days, then the least recently used beyond 40 GB, are
  removed after each build.

`wrappa clean layers` leaves the download cache and every app's stores alone
([wrappa clean layers](../../cli/clean.md)).

## A common mistake

An `ADD` of a URL with no checksum never goes in the download cache, and a
build refuses it unless you allow it:

<!-- expect: request-not-allowed -->
```wrapp
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky
ADD --unpack "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" Resources/
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 --auto-detect
```

```text
app.wap:2:1: error[request-not-allowed]: https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip may not be requested: allow it (--allow-net-req), pin it with --checksum, or give it as an input
```

Allowing it with `--allow-net-req` works, but the file is then downloaded
on every build. Pin it with `--checksum=sha256:…` instead, and it's fetched
once ([Download files safely](../how-to/download-safely.md)).

## Where to go next

- [Make builds faster](../how-to/faster-builds.md): the steps to take.
- [Build layers](../../building/what-builds-keep.md#layers): what's in a step's key, where
  layers are kept, and pruning.
- [Caching](../../building/what-builds-keep.md): the download cache, the layer cache
  and cache stores.
- [wrappa build](../../cli/build.md) and
  [wrappa clean layers](../../cli/clean.md).
