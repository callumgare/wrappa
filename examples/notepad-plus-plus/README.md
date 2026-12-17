# Notepad++

[Notepad++](https://notepad-plus-plus.org), the Windows text editor, as a
Mac app through the [wine module](../../docs/modules/wine.md). The build
runs Notepad++'s own installer in a Windows prefix, silently. It downloads
the installer from Notepad++'s GitHub release, pinned by checksum.

How well Notepad++ runs under wrappa's Wine builds isn't checked: open the
app and try it.

## Build it

```sh
wrappa build app.wap --target notepad-plus-plus --out Notepad++.app
```

The first build also downloads Wine, about 1 GB on disk once built.

## What it shows

- `USE wine`, and a stage built `FROM` one of its Wine versions
- An installer run at build time with `RUN wine … /S`, its silent option
- Clean-up in an `ON BUILD END` block, which runs before the prefix is
  packed
- Notepad++'s settings folder, `%AppData%\Notepad++`, linked to a store
  with a `wine::link` mount, so its settings survive a rebuild
