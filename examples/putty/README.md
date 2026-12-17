# PuTTY

[PuTTY](https://www.chiark.greenend.org.uk/~sgtatham/putty/), the Windows SSH
and telnet client, as a Mac app through the [wine module](../../docs/modules/wine.md).
PuTTY is one `.exe` with no installer, so the build makes a Windows prefix and
adds the program to it. The build downloads PuTTY from its author's site,
pinned by checksum.

## Build it

```sh
wrappa build app.wap --target putty --out PuTTY.app
```

The first build also downloads Wine, about 1 GB on disk once built.

## What it shows

- `USE wine`, and a stage built `FROM` one of its Wine versions
- `WINE::PREFIX --create` and a Windows path as an `ADD`'s destination
- PuTTY's saved sessions and host keys, which it keeps in the Windows
  registry, kept in a store through a registry layer (`wine::registry`), so
  they survive a rebuild
