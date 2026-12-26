# Tutorial: a Windows program

In this tutorial you'll turn PuTTY, the Windows SSH and telnet client, into a
Mac app. wrappa can't run a Windows program by itself. The
[wine module](../../modules/wine.md) puts Wine in the app, and Wine runs the
program.

You'll write the `.wap` file a piece at a time, checking each piece with
`wrappa lint` and `wrappa plan`. You'll need [wrappa installed](install.md),
and you should have done [Tutorial: your first app](first-app.md) and
[Tutorial: a classic game with saves](game-with-saves.md). From the second you'll
reuse three ideas: a download pinned with `--checksum`, a store that keeps
the person's data outside the app, and an icon of the app's own.

## Use the wine module

Make a folder named `putty`, and start a file named `app.wap` in it by
importing the wine module:

```wrapp
USE wine
```

A module is another `.wap` file whose stages and instructions you can use.
`wine` is a [core module](../../modules/overview.md#core-modules): it comes
with wrappa, so you name it without a path. Its instructions start with
`WINE::`, and its stages with `wine::`.

## Pick a Wine version

Each Wine version the module offers is a stage, named after the version.
Build your app on one with `FROM`:

```wrapp
USE wine

FROM wine::macfixes-11.23-build4
```

`FROM` says your app starts with everything that stage built: here, Wine
itself, in the app's `SharedSupport/wine` folder. Every app built from the
same version starts with the same steps, so they share one cached layer.
`FROM` goes above the file's first step, and the top level has only one.

`macfixes-11.23-build4` is a build of WineHQ's 11.23 with the Mac fixes. It's
the newest build the module doesn't mark a preview. The other
versions, and which are previews, are in the table in
[Versions and their features](../../modules/wine.md#versions-and-their-features).

## Make the prefix

A Windows program expects a Windows system around it: a `C:` drive, a
`Program Files` folder, a registry. Wine keeps all of that in a folder called
a *prefix*. Make one as the first step after `FROM`:

```wrapp
FROM wine::macfixes-11.23-build4

WINE::PREFIX --create
```

The prefix is `SharedSupport/wine-prefix` in the app. When the build ends,
the module packs it into a disk image for you
([The prefix](../../modules/wine/prefix.md#the-prefix)).

## Add PuTTY

PuTTY comes as a single `.exe` that needs no installer, so the build only
has to copy it into the prefix. Add it from PuTTY's own site, pinned by its checksum:

```wrapp
WINE::PREFIX --create
ADD --checksum=sha256:16cbe40fb24ce2d422afddb5a90a5801ced32ef52c22c2fc77b25a90837f28ad \
    https://the.earth.li/~sgtatham/putty/0.83/w64/putty.exe "C:\Program Files\PuTTY\putty.exe"
```

The destination is a Windows path. The wine module turns `C:\…` into the
matching folder in the prefix
([Windows paths](../../modules/wine/drives-and-links.md#windows-paths)). Inside quotes, a `\`
is an ordinary character, so you write the path as Windows does. The quotes
are there because of the space in `Program Files`.

## Launch it

Name the app, and say what it runs:

```wrapp
APP --name=PuTTY --default-id=com.example.putty

LAUNCH
  RUN wine 'C:\Program Files\PuTTY\putty.exe'
END
```

These go after the `ADD`. A `LAUNCH` block holds steps
that run each time someone opens the app. A command starting with `wine` is
the wine module's to run: it starts Wine with everything it needs, then
PuTTY ([Running programs](../../modules/wine/running-programs.md#running-programs)).

## Check it

Check your file:

```sh
wrappa lint app.wap
```

It prints nothing when it finds nothing wrong. Then ask for the plan:

```sh
wrappa plan app.wap
```

The plan starts with your file's `USE`, the module's own declarations
under it, then the Wine version's stage, then the rest of your file. These
are the parts that matter here (shortened):

```text
USE wine
  USE rosetta
    …
  CONST user = "wrappa"
  CONST prefix = "SharedSupport/wine-prefix"
  …
STAGE wine::macfixes-11.23-build4
  INSTALL --version=macfixes-11.23-build4
    ADD --checksum=sha256:66a8c9811fcc6089f305c47397136d98eafaa3ebf1feec8afca31af027bc1210 --unpack https://github.com/callumgare/wine-mac-builds/releases/download/wine-macfixes-11.23-build4-macos-x86_64/wine-macfixes-11.23-build4-macos-x86_64.tar.xz SharedSupport/.wine-unpacked/
    ROSETTA::REQUIRE
      require: require Rosetta
    …
END
FROM wine::macfixes-11.23-build4
WINE::PREFIX --create
  …
ADD --checksum=sha256:16cbe40fb24ce2d422afddb5a90a5801ced32ef52c22c2fc77b25a90837f28ad \
    https://the.earth.li/~sgtatham/putty/0.83/w64/putty.exe "SharedSupport/wine-prefix/drive_c/Program Files/PuTTY/putty.exe"
APP --name=PuTTY --default-id=com.example.putty
LAUNCH
  RUN wine 'C:\Program Files\PuTTY\putty.exe'
END
BUILD END
  IF state.prefix == "created"
    PREFIX-PACK --at-build-end
      prefix-pack: pack the prefix
  END
needs at least 1.01 GB on Macintosh HD, and what 3 steps write
```

You can see the Wine version's stage downloading Wine and checking for
Rosetta, since Wine is an Intel program. Your `ADD`'s Windows path has
become a folder in the prefix. At the build's end, the prefix is packed.

To see a mistake, take out `WINE::PREFIX --create` and plan again:

```text
app.wap:11:3: error[prefix-not-created]: RUN wine 'C:\Program Files\PuTTY\putty.exe' runs in Wine's prefix, and the app has none: add WINE::PREFIX --create to its build
```

Put it back before you go on.

## Keep its settings

PuTTY saves its sessions and the host keys it has seen in the Windows
registry, under `HKEY_CURRENT_USER\Software\SimonTatham\PuTTY`. As it
stands, they would live in the person's copy of the prefix. A rebuild that
packs the prefix again would lose them
([Shadows](../../modules/wine/prefix.md#shadows)).

Keep them in a store instead. Declare one near the top of the file, under
the `USE`:

```wrapp
STORE settings --key=com.example.putty.settings
```

Then give the launch's `RUN` a registry layer:

```wrapp
LAUNCH
  RUN
    wine 'C:\Program Files\PuTTY\putty.exe'
  WITH
    MOUNT wine::registry --source=store://settings/registry.reg --owns="HKCU\Software\SimonTatham"
  END
END
```

A [registry layer](../../modules/wine/registry.md#registry-layers) is a `.reg` file
that owns some registry keys. Before Wine starts, the module writes the
file's keys into Wine's registry. After Wine stops, it writes any changes
to those keys back to the file. **Only the keys named by `--owns` are kept;
everything else PuTTY changes in the registry stays in the prefix.**

Plan again. The launch's `RUN` now shows the layer around PuTTY:

```text
LAUNCH
  RUN
    wine 'C:\Program Files\PuTTY\putty.exe'
  WITH
    MOUNT wine::registry --source=store://settings/registry.reg --owns=HKCU\Software\SimonTatham
  END
    # mounted by wine:49
      › › run: compose the registry layer store://settings/registry.reg
      › › run: split the registry layer store://settings/registry.reg
    # run by wine:40
      › › run: wine C:\Program Files\PuTTY\putty.exe
END
```

## Give it an icon

As in the last tutorial, the gallery has an icon you can use. Download it
into your `putty` folder:

```sh
curl -LO https://raw.githubusercontent.com/callumgare/wrappa/main/examples/putty/icon.icns
```

Copy it into the app with an `ADD` after PuTTY's, and add `--icon` to the
`APP`:

```wrapp
ADD icon.icns Resources/icon.icns

APP --name=PuTTY --default-id=com.example.putty --icon=Resources/icon.icns
```

The icon goes in the app's `Resources/` folder, not in the prefix: it's the
Mac's icon for the app, and Windows never sees it. `icon.icns` is outside
the app, so from now on `lint`, `plan` and `build` each need
`--allow-path icon.icns`:

```sh
wrappa lint app.wap --allow-path icon.icns
```

## The whole file

Here is the finished `app.wap`, with comments. It's the same file as
[examples/putty/](../../../examples/putty/) in wrappa's repository:

<!-- example: examples/putty/app.wap -->
```wrapp
# PuTTY, the Windows SSH and telnet client, as a Mac app through the wine module.
# PuTTY's .exe needs no installer, so the build only makes a prefix and adds it;
# its saved sessions and host keys live in the registry, kept in a store between
# launches and rebuilds.
USE wine

STORE settings --key=com.example.putty.settings

# The app starts from a Wine version's stage, with Wine in it.
FROM wine::macfixes-11.23-build4

WINE::PREFIX --create
ADD --checksum=sha256:16cbe40fb24ce2d422afddb5a90a5801ced32ef52c22c2fc77b25a90837f28ad \
    https://the.earth.li/~sgtatham/putty/0.83/w64/putty.exe "C:\Program Files\PuTTY\putty.exe"

# The app's icon, beside this file.
ADD icon.icns Resources/icon.icns

APP --name=PuTTY --default-id=com.example.putty --icon=Resources/icon.icns

LAUNCH
  RUN
    wine 'C:\Program Files\PuTTY\putty.exe'
  WITH
    MOUNT wine::registry --source=store://settings/registry.reg --owns="HKCU\Software\SimonTatham"
  END
END
```

To build it:

```sh
wrappa build app.wap --out PuTTY.app --allow-path icon.icns
```

The first build also downloads Wine, which takes about 1 GB on disk once
built. Later builds of any app on the same Wine version reuse it.

## What you built

You've built a Windows program into a Mac app. The app builds on a Wine
version's stage, makes a prefix, and adds PuTTY at its Windows path. At
launch, Wine runs PuTTY, and a registry layer keeps its settings in a store.
The app has PuTTY's icon, from beside the `.wap` file.

## Where next

- [The wine module](../../modules/wine.md): everything else it does, such as
  running installers, drives for CD-ROM games, and Direct3D.
- [Stores](../../wrapp/stores.md): where a store lives, and who shares it.
- [Examples](../examples.md): more whole apps to build.
