# Beneath a Steel Sky, in ScummVM

Revolution Software's 1994 science-fiction adventure, which Revolution made
freeware for [ScummVM](https://www.scummvm.org). The build downloads
ScummVM and the game from ScummVM's own site, pinned by checksum, so nothing
is hosted by wrappa.

## Build it

```sh
wrappa build app.wap --out "Beneath a Steel Sky.app" --allow-path icon.icns
```

`--allow-path icon.icns` lets the build read the icon beside the `.wap`
file. Alternatively we could specify the icon file's checksum when copying it
in with `ADD --checksum=sha256:1a2b3c... icon.icns Resources/icon.icns`.

The first build downloads about 230 MB: ScummVM's disk image and the game's
zip. Both are kept in wrappa's download cache, so a rebuild downloads
nothing.

## What it shows

- Two pinned downloads (`ADD --checksum=…`), one unpacked from a disk image
  (`--unpack=ScummVM.app`) and one from a zip (`--unpack`)
- An icon of its own (`APP --icon`), added from beside the `.wap` file
- A store for the saved games, kept outside the app so a rebuild keeps them
- A `LAUNCH` block that passes the store's folder to the program
  (`--savepath=${store.saves}`)

## Its icon

`icon.icns` was made from an Icon Composer document. Each size was
rendered with Icon Composer's `ictool` at 824/1024 of its width, then
centred on a transparent image of the full width and packed with
`iconutil`. That margin is macOS's icon grid: without it, macOS shows the
icon shrunk, on a grey rounded square
([APP](../../docs/wrapp/instructions.md#app)).
