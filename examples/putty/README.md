# PuTTY

[PuTTY](https://www.chiark.greenend.org.uk/~sgtatham/putty/), the Windows SSH
and telnet client, as a Mac app through the [wine module](../../docs/modules/wine.md).
PuTTY's `.exe` needs no installer, so the build makes a Windows prefix and
adds the program to it. The build downloads PuTTY from its author's site,
pinned by checksum.

## Build it

```sh
wrappa build app.wap --target putty --out PuTTY.app --allow-path icon.icns
```

`--allow-path icon.icns` lets the build read the icon beside the `.wap`
file. The first build also downloads Wine, about 1 GB on disk once built.

## What it shows

- `USE wine`, and a stage built `FROM` one of its Wine versions
- `WINE::PREFIX --create` and a Windows path as an `ADD`'s destination
- An icon of its own (`APP --icon`), added from beside the `.wap` file
- PuTTY's saved sessions and host keys, which it keeps in the Windows
  registry, kept in a store through a registry layer (`wine::registry`), so
  they survive a rebuild

## Its icon

`icon.icns` was made from an Icon Composer document. Each size was
rendered with Icon Composer's `ictool` at 824/1024 of its width, then
centred on a transparent image of the full width and packed with
`iconutil`. That margin is macOS's icon grid: without it, macOS shows the
icon shrunk, on a grey rounded square
([APP](../../docs/wrapp/instructions.md#app)).
