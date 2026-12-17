# Keep a game's saves and settings

Keep what a program writes, such as saved games and settings, outside the
app, so it survives a rebuild. An app wrappa builds is signed, so a launch
never writes into it. The program's files go in a [store](../../wrapp/stores.md)
instead: a named folder on the Mac that the app reaches when it's opened.

## 1. Declare a store

Add a `STORE` statement for each folder the program needs, with a `--key`:

```dockerfile
STORE saves --key=com.example.beneath-a-steel-sky.saves
STORE settings --key=com.example.beneath-a-steel-sky.settings
```

A store is kept until someone removes it (`--retention=keep`, the default).
Give every store a key, such as one starting with the app's id. Without one, the key is
the store's name, and renaming the store later leaves its data behind, so
`wrappa lint` warns about a store with no key.

## 2. Pass the store's folder to the program

Write the launch as a `LAUNCH` block, and give the program the store's
folder as `${store.<name>}`. It's an absolute path on the Mac the app is
opened on:

```dockerfile
LAUNCH
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm \
      --config="${store.settings}/scummvm.ini" --savepath="${store.saves}" \
      --path=Resources/bass-cd-1.2 --auto-detect
END
```

`${store.<name>}` is read only in a `LAUNCH` block. A one-program
`LAUNCH <program>` takes no stores.

If the program has no option for where it writes, and writes to the folder
it starts in, `cd` to the store's folder in the `RUN` before starting it
([LAUNCH](../../wrapp/instructions.md#launch)).

If the program is a Windows program run through the wine module, link the
store where the program writes, with the module's `wine::link` mount
([Links](../../modules/wine.md#links)).

## 3. Seed it with defaults, if the program needs them

If the program expects a settings file to be there, copy one in from the
app the first time it's opened. The build puts the default in the app, and
the launch copies it only when the store doesn't have one yet:

```dockerfile
STORE settings --key=com.example.dosbox-staging.settings

LAUNCH
  RUN [ -e "${store.settings}/dosbox.conf" ] || cp Resources/dosbox.conf "${store.settings}/dosbox.conf"
  RUN "Resources/DOSBox Staging.app/Contents/MacOS/dosbox" --conf "${store.settings}/dosbox.conf"
END
```

**A build never reaches a kept store.** It holds the person's own files, so
nothing of theirs gets into an app built on their Mac. Seed a kept store
from the launch, as above, and never from a build step. A build step that
mounts one fails `lint`:

```text
app.wap:3:1: error[kept-store-in-build]: saves is a kept store, which a build never reaches: what's kept is the person's, and a launch seeds it; a build's own data goes in a cache or session store
```

## A complete example

Beneath a Steel Sky in ScummVM, with its saves and ScummVM's settings each
in a store:

```dockerfile
# Beneath a Steel Sky in ScummVM, with its saves and settings kept outside the app.
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky

STORE saves --key=com.example.beneath-a-steel-sky.saves
STORE settings --key=com.example.beneath-a-steel-sky.settings

ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app
ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \
    --unpack \
    "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
    Resources/

LAUNCH
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm \
      --config="${store.settings}/scummvm.ini" --savepath="${store.saves}" \
      --path=Resources/bass-cd-1.2 --auto-detect
END
```

## Share a store between apps

Apps share a store only when each declares it with `--shared-by=key` and the
same key. For two ScummVM games that keep their saves in one folder, write
this in both `.wap` files:

```dockerfile
STORE saves --shared-by=key --key=com.example.scummvm-games.saves
```

Every app on the Mac shares these keys, so start yours with a domain of
your own, as above.

## Find a store on the Mac

A kept store is in Application Support, and the store's own files are in
its `contents/` folder:

| Shared by | Folder |
| --- | --- |
| One app (the default) | `~/Library/Application Support/<app id>/stores/<key>/contents/` |
| Key | `~/Library/Application Support/wrappa/stores/<key>/contents/` |

`wrappa store list` lists the kept and cache stores on the Mac, with their
sizes. `wrappa store remove <key> --app <app id>` removes one
([wrappa store](../../cli.md#wrappa-store)). Rebuilding the app, or clearing
the layer cache, leaves its stores alone.

## See also

- [Stores](../../wrapp/stores.md): retention, sharing, keys and locks
- [STORE](../../wrapp/instructions.md#store) and
  [The block form](../../wrapp/instructions.md#the-block-form) of `LAUNCH`
- [wrappa store](../../cli.md#wrappa-store)
