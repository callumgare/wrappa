# The sandbox: what a build can reach, and why

A build runs other people's programs: installers, unpackers, scripts. wrappa
keeps each step to the app it's building, so a mistake stays inside the app.
This page explains what a build can reach, what an opened app can reach, and
why the lines are drawn there.

## Why a build is sandboxed

Code in a build is trusted not to be malicious. It can still make mistakes.
An installer might write into the wrong folder, or a script might search
every disk. The sandbox catches accidents like these before they touch your
files.

It also means **whatever a build reaches outside the app is written down**,
in the `.wap` file or on the build's command line. Someone reading either
can see it. The sandbox is best effort and isn't a security boundary: don't
use wrappa to run code you don't trust
([Isolate where it can](../../goals-and-principles.md#2-isolate-where-it-can-to-prevent-accidents)).

## What a build step can reach

```text
                 ┌──────────── a build step ────────────┐
 reads/writes ─▶ │ the app being built                  │
                 │ the stores it mounts (cache, session)│
                 │ its own temporary folder             │
                 └──────────────────────────────────────┘
 reads only ───▶  macOS's own files, the programs it runs,
                  allowed paths, inputs' paths, files pinned by checksum
 never ────────▶  the rest of your Mac, kept stores, the network (by default)
```

A step reads and writes the app it's building. It writes nowhere else,
except the stores it mounts and a temporary folder that's removed after it.

Outside the app, a step reads only what something allows:

- a path whoever runs the build allowed, with `--allow-path`;
- a file whose `ADD --checksum` says what it must hold;
- a path an input gives;
- macOS's own system files, and the programs a step uses.

Nothing is read for being next to the `.wap` file. A file beside it still
needs `--allow-path`
([Paths outside the app](../../isolation.md#paths-outside-the-app)).

A `RUN`'s command, and everything it starts, runs under macOS's sandbox. A
denial looks like the program failing with "Operation not permitted"
([RUN's sandbox](../../isolation.md#runs-sandbox)).

## Downloads and the network

A `RUN` has no network unless it says `--network=default`. With it, the command gets
all of the network, as macOS's sandbox can't allow one host
and refuse another.

A download is better made by wrappa itself, with `ADD --checksum` or a
`fetch` mount. wrappa checks the file against the checksum, so the build
fails if a server hands it anything else. A pinned download needs no
allowing, because the `.wap` file already says what it must be. An unpinned
URL needs `--allow-net-req`, or an input that gives it
([Network access](../../isolation.md#network-access)).

> **Coming from Docker?** Docker gives a `RUN` the network by default. wrappa
> gives it none unless the `.wap` file asks.

## What an opened app can reach

A launch isn't sandboxed. The program the app starts runs as the person who
opened it, and can reach whatever they can. A game run through Wine needs the
window server, audio, controllers and often the network. What a sandbox
would have to allow for all of that hasn't been worked out, and a
sandbox that refused something would fail in front of the person
([At launch](../../isolation.md#at-launch)).

Apps are still kept apart from each other's data. A store belongs to its
app unless a `.wap` file shares it by a key it chose
([Stores](stores.md)).

## A common mistake

A build can't read a file in your Downloads folder just because it's
there:

<!-- expect: path-not-allowed -->
```dockerfile
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky
ADD --unpack /Users/you/Downloads/bass-cd-1.2.zip Resources/
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 --auto-detect
```

```text
app.wap:2:1: error[path-not-allowed]: /Users/you/Downloads/bass-cd-1.2.zip is outside the app, and nothing allows reading it: allow it (--allow-path), pin it with --checksum, or give it as an input
```

The error lists the ways out. Allow the file when you build
(`--allow-path ~/Downloads/bass-cd-1.2.zip`), pin it with
`ADD --checksum=sha256:…`, or download it from its URL with a checksum
instead ([Download files safely](../how-to/download-safely.md)).

## Where to go next

- [Isolation](../../isolation.md): every rule for paths, programs, the
  network, stores and the launch.
- [RUN](../../wrapp/instructions.md#run): `--network`, `--mount` and the
  command's environment.
- [wrappa build](../../cli.md#wrappa-build): `--allow-path` and
  `--allow-net-req`.
