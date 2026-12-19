# Unpack archives, disk images and installers

Put what's inside an archive or a disk image in the app, rather than the
file itself.

**Nothing is unpacked unless you ask.** An `ADD` without `--unpack` puts
the file in the app as it is. These steps assume you've pinned the download
already ([Download a file safely](download-safely.md)).

## If the file is a zip, 7z or tar archive

Add `--unpack`, and give a folder as the destination. All of the archive is
unpacked into it:

```dockerfile
ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \
    --unpack \
    "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
    Resources/                     # the zip holds one folder: Resources/bass-cd-1.2/
```

wrappa unpacks the formats macOS can unpack itself, so nothing needs
installing: zip, 7z, tar (plain or compressed), `.dmg` and `.iso` among
them. It recognises the format from the file's contents, not its name. The
full list is in the rules for
[ADD](../../wrapp/instructions.md#add).

## If you want one file or folder from it

Give its path in the archive to `--unpack`, and the path it should have in
the app as the destination:

```dockerfile
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app          # only the app, not the rest of the disk image
```

## If the file is a disk image

Unpack it as above. wrappa attaches the `.dmg` read-only, out of sight,
copies from it and detaches it again. If the image has several volumes,
you get the first.

If the image asks you to accept a licence agreement when it opens, add
`--accept-license`. Nobody is there to click Agree during a build, so
without it the step fails, and its error names the option:

```dockerfile
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --accept-license --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app
```

Writing `--accept-license` accepts the agreement on your behalf, so read it
first. It works only with `--unpack`: without `--unpack`, the image is never
attached (`accept-license-without-unpack`). An image that asks for no
agreement is unpacked either way.

## If there's an archive inside the archive

Write an `--unpack` for each level. Every `--unpack` except the last names
the file inside that the next one unpacks. This takes a `.tar` out of a
zip, then unpacks all of the `.tar`:

```dockerfile
ADD --checksum=sha256:928fcf34efd0719a3560cbab6821d71ce686b6315e8825360fba87a7a94d7846 \
    --unpack=opengfx-7.1.tar --unpack \
    https://cdn.openttd.org/opengfx-releases/7.1/opengfx-7.1-all.zip \
    Resources/baseset/
```

## If wrappa can't unpack the format

Some formats, such as zstd (`.zst`, `.tar.zst`), need a program macOS
doesn't have. Register an unpacker for the format, in your `.wap` file or a
module, and `ADD --unpack` uses it. An unpacker you register is used before
wrappa's own ([REGISTER UNPACKER](../../extensions/extension-points.md#register-unpacker)).

## If the file is a Windows installer

If the installer is a self-extracting zip, `--unpack` may unpack it, as
above. Most installers have to be run, under Wine. That's the wine module's
job: it makes a Windows prefix, and a `RUN wine …` runs the installer in it
([Running programs](../../modules/wine.md#running-programs)). For the
steps, see [Install a Windows program from its installer or discs](windows-installer.md).

## A complete example

The gallery's Beneath a Steel Sky takes ScummVM's app out of its disk
image, and unpacks the game's zip:

<!-- example: examples/beneath-a-steel-sky/app.wap -->
```dockerfile
# Beneath a Steel Sky, Revolution Software's 1994 adventure, in ScummVM.
# Revolution made the game freeware for ScummVM, which hosts it.
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky \
    --icon=Resources/icon.icns

# The app's icon, beside this file.
ADD icon.icns Resources/icon.icns

# The person's saved games, kept outside the app so a rebuild keeps them.
STORE saves --key=com.example.beneath-a-steel-sky.saves

# ScummVM, a universal app, from its disk image.
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app

# The game's data files. The zip holds one folder, bass-cd-1.2.
ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \
    --unpack \
    "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
    Resources/

LAUNCH
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 \
      --savepath=${store.saves} --auto-detect
END
```

## See also

- [ADD](../../wrapp/instructions.md#add): every format wrappa unpacks itself,
  and the full rules for `--unpack` and `--accept-license`
- [REGISTER UNPACKER](../../extensions/extension-points.md#register-unpacker)
- [The wine module](../../modules/wine.md)
- [Examples](../examples.md)
