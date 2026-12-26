# Make builds faster

Write a `.wap` file so that a rebuild restores most of its steps from the
[layer cache](../concepts/layers.md), and downloads nothing it already has.

## Put what changes least first

A change to a step runs that step again, and every step after it, but never
one before it. So order the steps from what changes least to what changes
most: big downloads and installers first, your own small files last.

```wrapp
ADD --checksum=sha256:… --unpack=ScummVM.app https://… Resources/ScummVM.app   # rarely changes
ADD scummvm.ini Resources/scummvm.ini                                           # changes often
```

## Keep steps that belong together in one layer

wrappa decides where to keep layers. If several steps are worth one layer,
wrap them in a `LAYER-HINT` block. wrappa keeps one layer after its last
step, and none inside it. Use it, too, for a step that removes what an
earlier one made, so the removed files are never kept in a layer
([LAYER-HINT](../../wrapp/instructions/layer-hint.md)).

## Pin every download

Give each downloaded file a `--checksum`. **A pinned file is downloaded once
per Mac and kept in the download cache**, so every later build, of any app,
finds it there. A URL with no checksum is downloaded again on every build,
to see whether it changed ([The download cache](../../building/what-builds-keep.md#the-download-cache)).
[Download a file safely](download-safely.md) shows how to get a checksum.

## Download for a `RUN` with a `fetch` mount

If a command needs a downloaded file, hand it the file with a `fetch`
mount, in place of letting the command download it. The file comes from
the download cache, and the `RUN` needs no network:

```wrapp
RUN
  unzip -q opengfx.zip -x '__MACOSX/*' -d Resources/baseset
WITH
  MOUNT fetch --url=https://cdn.openttd.org/opengfx-releases/7.1/opengfx-7.1-all.zip --sha256=928fcf34efd0719a3560cbab6821d71ce686b6315e8825360fba87a7a94d7846 --target=opengfx.zip
END
```

## Keep what a `RUN` downloads in a cache store

If a program downloads files itself, keep them in a cache store, so the
next time the step runs it finds them. Mount the store in the `RUN`'s
`WITH`, and add `--rebuild-on-contents-change=false`. Without it, the step's own writes
change the store, and the step runs again on every build. Here `curl`
stands in for such a program:

```wrapp
STORE downloads --retention=cache --key=com.example.openttd.downloads

RUN --network=default
  curl -fsSLz downloads/opengfx.zip -o downloads/opengfx.zip \
    https://cdn.openttd.org/opengfx-releases/7.1/opengfx-7.1-all.zip
  unzip -q downloads/opengfx.zip -x '__MACOSX/*' -d Resources/baseset
WITH
  MOUNT store --source=downloads --target=downloads --rebuild-on-contents-change=false
END
```

A `RUN` with the network is cached on its text, not on what it downloaded.
A file that changes upstream won't run the step again until its text
changes. macOS may clear a cache store when it needs the space
([Stores](../../wrapp/stores.md)).

## Allow only what the build reads

Every allowed path is part of each `RUN`'s key, whether or not the command
reads it. So a change anywhere in an allowed folder runs every `RUN` again,
and a big folder is walked on every build. Allow the files you need, not a
whole folder of other things
([What a source adds to a key](../../building/what-builds-keep.md#what-a-source-adds-to-a-key)).

## What runs a step again

A step runs again when anything in its key changes:

- its text, with every value worked out (a comment above it changes nothing);
- a file it reads from your Mac;
- the step before it, or a stage it copies from;
- a process started, or a mount in place, beside it;
- a store it reads, unless it says `--rebuild-on-contents-change=false`;
- a program it uses, or wrappa's own version of its instruction.

## A complete example

Beneath a Steel Sky, with both downloads in one layer and your settings last:

```wrapp
# Beneath a Steel Sky in ScummVM, ordered so that what changes least comes first.
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky

STORE settings --key=com.example.beneath-a-steel-sky.settings

# One layer after both downloads, which rarely change.
LAYER-HINT
  ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
      --unpack=ScummVM.app \
      https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
      Resources/ScummVM.app
  ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \
      --unpack \
      "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
      Resources/
END

# Your own settings change most often, so they come last.
ADD scummvm.ini Resources/scummvm.ini

LAUNCH
  RUN [ -e "${store.settings}/scummvm.ini" ] || cp Resources/scummvm.ini "${store.settings}/scummvm.ini"
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --config="${store.settings}/scummvm.ini" \
      --path=Resources/bass-cd-1.2 --auto-detect
END
```

## See also

- [Layers: why rebuilds are fast](../concepts/layers.md)
- [Build layers](../../building/what-builds-keep.md#layers): every input to a step's key
- [Caching](../../building/what-builds-keep.md): the download cache and cache stores
