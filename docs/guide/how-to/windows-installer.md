# Install a Windows program from its installer or discs

Make a Mac app from a Windows program that comes with an installer, by
running the installer once, at build time, through the
[wine module](../../modules/wine.md).

A program that's a single `.exe` needs no installer: add it to the prefix,
as the [PuTTY example](../examples.md#putty-a-windows-program-through-wine) does.

## Make a stage with Wine and a prefix

Start with `USE wine`, then build a stage `FROM` one of the module's Wine
versions. That stage already has Wine in it, as `WINE::INSTALL` lays it in
for you ([Wine in the app](../../modules/wine.md#wine-in-the-app)). Pick
one from [Versions and their features](../../modules/wine.md#versions-and-their-features).
Then make a prefix, the folder Wine treats as a Windows PC:

```dockerfile
USE wine

STAGE notepad-plus-plus FROM wine::macfixes-11.23-build4
  WINE::PREFIX --create    # C:\ is SharedSupport/wine-prefix/drive_c
END
```

## Run the installer silently

A build never stops to ask anything, so run the installer with the option
that makes it install without questions. Notepad++'s installer takes `/S`.
For another program, look in its own documentation for a "silent" or
"unattended" option.

```dockerfile
ADD --checksum=sha256:ce3267f5c4e7e42f847e00f4b20234da6150647203033cdde34a69593efc3152 \
    https://github.com/notepad-plus-plus/notepad-plus-plus/releases/download/v8.9.9.1/npp.8.9.9.1.Installer.x64.exe \
    "C:\setup\npp-installer.exe"
RUN wine 'C:\setup\npp-installer.exe' /S
```

A `RUN` that starts with `wine` runs a Windows program. The step waits for
the installer and the programs it started, up to a time limit
([Running programs](../../modules/wine.md#running-programs)). Quote a
Windows path that holds a space in `'…'`.

## Install from a disc

If the installer is on a disc, copy the disc to your Mac first, and give
the build that copy as an [input](../../wrapp/input.md). Declare one
`INPUT` for each disc. A build never asks for a disc while it runs.

If you copied the disc to a folder, lend it to the installer as drive
`D:` for that one step. Nothing from the disc is kept in the app:

```dockerfile
INPUT disc --kind=host-relative-path

RUN --mount=type=wine::drive,letter=d,cdrom,source=${input.disc} \
    wine 'D:\setup.exe'
```

If you have a disc image (`.iso`) instead, unpack it into the prefix and
make it a drive. Do this too when the program reads its disc each time it
runs, as the drive is then kept in the app:

```dockerfile
INPUT disc --kind=host-relative-path

ADD --unpack ${input.disc} "C:\discs\disc-1"
WINE::DRIVE d "C:\discs\disc-1" --cdrom --label=DISC1   # --label for a program that checks it
RUN wine 'D:\setup.exe'
```

Give the disc when you build: `--input disc=disc-1.iso`. For several
discs, a label and a serial, see [Discs](../../modules/wine.md#discs) and
[A drive for some steps](../../modules/wine.md#a-drive-for-some-steps).

## Clean up what the installer leaves

Put clean-up in an [`ON BUILD END`](../../wrapp/instructions.md#on-build-end)
block, such as removing the installer from `drive_c` in the whole file
below. Its steps run after every other step, just before the prefix is
packed.

## Launch the installed program

In a `LAUNCH` block, `RUN wine` with the path the installer put the program
at, `C:\Program Files\Notepad++\notepad++.exe` for Notepad++. The whole
file below shows it.

## Pack the prefix

You don't need to do anything. At the end of the build, the module packs
the prefix into a disk image, and the app opens it at each launch
([The prefix in a disk image](../../modules/wine.md#the-prefix-in-a-disk-image)).
**What the program writes at launch can be lost when the prefix is packed
again (a build on another Mac, `--cache off`), unless it's kept in a
[store](../../wrapp/stores.md) or a registry layer**
([Shadows](../../modules/wine.md#shadows)). The whole file below keeps
Notepad++'s settings folder, `%AppData%\Notepad++`, in a store with a
`wine::link` mount ([Links](../../modules/wine.md#links)). The
[PuTTY example](../examples.md#putty-a-windows-program-through-wine) keeps its settings that way. To pack
earlier, or to remove a prefix you needed only to install, see
`--pack` and `--delete` in [The prefix](../../modules/wine.md#the-prefix).

## The whole file

```dockerfile
# Notepad++, installed by its own installer, as a Mac app.
USE wine

# Notepad++'s settings, kept outside the app.
STORE settings --key=com.example.notepad-plus-plus.settings

STAGE notepad-plus-plus FROM wine::macfixes-11.23-build4
  WINE::PREFIX --create

  ADD --checksum=sha256:ce3267f5c4e7e42f847e00f4b20234da6150647203033cdde34a69593efc3152 \
      https://github.com/notepad-plus-plus/notepad-plus-plus/releases/download/v8.9.9.1/npp.8.9.9.1.Installer.x64.exe \
      "C:\setup\npp-installer.exe"
  RUN wine 'C:\setup\npp-installer.exe' /S

  ON BUILD END
    RUN rm -rf SharedSupport/wine-prefix/drive_c/setup
  END

  APP --name=Notepad++ --default-id=com.example.notepad-plus-plus

  LAUNCH
    RUN --mount=type=wine::link,source=store://settings,target="C:\users\wrappa\AppData\Roaming\Notepad++" \
        wine 'C:\Program Files\Notepad++\notepad++.exe'
  END
END
```

Check it, then build it with its stage as the target:

```sh
wrappa plan app.wap --target notepad-plus-plus
wrappa build app.wap --target notepad-plus-plus --out Notepad++.app
```

The plan lists the clean-up and the packing under `BUILD END`, in the order
they run. The first build also downloads Wine. How well a Windows program
runs under Wine varies from program to program, so open the app and try
yours.

## See also

- [The wine module](../../modules/wine.md): every rule used here
- [`EDIT --registry`](edit-settings.md#change-windows-registry-settings),
  for a program's settings in the Windows registry
- [Give a build files from your Mac](files-from-your-mac.md), for inputs
  such as a disc
