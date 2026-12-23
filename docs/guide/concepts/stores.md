# Stores: data outside the app

A program writes things as it runs: saved games, settings, caches. An app
wrappa builds can't hold any of them. This page explains why, and what a
*store* is: the folder outside the app where that data goes instead.

## Why the app can't keep its own data

wrappa signs every app it builds, so macOS will open it. A signed app has to
stay exactly as it was signed, so **a launch never writes into the app**
([At launch](../../wrapp/stores.md#at-launch)). A rebuild also replaces the
whole app, and anything written inside it would go with the old copy.

So the data lives beside the app, in a folder of its own on the Mac:

```text
 Beneath a Steel Sky.app  (signed, never written)
   └─ ScummVM, the game's files
                    │  the launch passes ${store.saves} to ScummVM
                    ▼
 ~/Library/Application Support/com.example.beneath-a-steel-sky/stores/
   └─ com.example.beneath-a-steel-sky.saves/contents/   the saved games
```

Rebuild the app, or move it, and the store stays where it is. The next
launch finds the same saves.

## What a store is

A store is a named folder that a `.wap` file declares with `STORE`. The
launch reads its path as `${store.<name>}` and hands it to the program.
When the app is opened, wrappa makes the folder if it isn't there yet. The
builder never looks inside it.

> **Familiar with Docker?** A store is like a named volume: data kept apart
> from the image, which survives a rebuild.

## How long a store lasts

A store's *retention* says how long its data matters. There are three:

| Retention | Lasts | Fits |
| --- | --- | --- |
| `keep`, the default | Until someone removes it | What the person makes: saves, settings |
| `cache` | Until macOS needs the space | What can be made again: downloads, shader caches |
| `session` | Until the build or launch ends | Scratch space for one run |

A kept store holds the person's own work, so a build never reaches one.
It can't read it, seed it or change it. Nothing of the person's gets into an app built on their Mac, which they
might share, and no build changes what they made. A build's own data goes
in a `cache` or `session` store, which a build step mounts
([Which retention do I want?](../../wrapp/stores.md#which-retention)).

## Keys, and who shares a store

A store's *key* names its folder on the Mac, such as
`com.example.beneath-a-steel-sky.saves`. Its name in the `.wap` file is only
a label. Give every store a `--key`: rename a store that has one, and its
data stays put. Without one, the key is the name, and renaming the store
moves it to a new, empty folder.

By default a store belongs to one app id. Every build and every copy of that
app shares it, and every other app has stores of its own. Apps share a store only when each
`.wap` file says `--shared-by=key` with the same key. Two ScummVM games could
keep their saves in one folder that way. Nothing is shared by accident,
because sharing always names a key someone chose
([sharing and store keys](../../wrapp/instructions/store.md)).

## Locks at a glance

Two things using one store at once can corrupt it. Two copies of a game
writing the same save file is one example. A store declared with
`--exclusive` has a lock, and only one holder at a time:

- A launch takes its stores' locks before its first step. A second copy of
  the app waits until the first one's launch ends.
- A build step that mounts the store takes the lock too. If something else
  holds it, the build waits, for up to 30 minutes by default.

A store without `--exclusive` has no lock
([How a lock is held](../../wrapp/stores.md#how-a-lock-is-held)).

## A common mistake

`${store.<name>}` is the path on the Mac where the app is opened. That Mac
may not be the one that built it, so a build step can't read it:

<!-- expect: wrong-context -->
```wrapp
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky
STORE saves --key=com.example.beneath-a-steel-sky.saves
RUN ls ${store.saves}                 # a build step: the store's path isn't known yet
LAUNCH
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --savepath="${store.saves}" \
      --path=Resources/bass-cd-1.2 --auto-detect
END
```

```text
app.wap:3:10: error[wrong-context]: store.saves is read only in a LAUNCH block: a build step mounts a store instead (--mount=type=store,…)
```

Read `${store.saves}` in a `LAUNCH` block, as
[Keep a game's saves and settings](../how-to/keep-saves.md) shows. A build
step that needs a store mounts a `cache` or `session` store instead.

## Where to go next

- [Keep a game's saves and settings](../how-to/keep-saves.md): declaring a
  store, passing it to the program, seeding it, finding it on the Mac.
- [Stores](../../wrapp/stores.md): retention, sharing, keys and locks in
  full.
- [STORE](../../wrapp/instructions/store.md) and
  [LOCK](../../wrapp/instructions/lock.md): every option.
- [wrappa store](../../cli.md#wrappa-store): listing and removing stores.
