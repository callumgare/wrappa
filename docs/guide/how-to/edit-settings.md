# Change .ini and plist settings

Set the options a program reads from its settings file, such as ScummVM's
`scummvm.ini` or DOSBox Staging's config, without editing the file by hand.

Use [`EDIT`](../../wrapp/instructions.md#edit). It changes only the keys you
name, and keeps the rest of the file as it was.

## Change an .ini file at build time

Give `EDIT` the file and one `--ini=<section>.<key>=<value>` for each
setting:

```dockerfile
EDIT Resources/dosbox.conf --ini=sdl.fullscreen=true --ini=dosbox.memsize=16
```

This sets `fullscreen=true` in the `[sdl]` section and `memsize=16` in
`[dosbox]`. A key or section that's missing is added. Sections and keys
match without case, as Windows reads an `.ini` file.

- **If the file might not exist yet**, add `--create`, which makes an empty
  one first.
- **If a misspelt key should fail the build**, add `--keys-must-exist`. Use
  it on a file the program shipped with, where every key is already there.
- **If several files need the same setting**, give a folder (every `.ini`
  directly in it) or a glob such as `Resources/configs/*.conf`.

The file doesn't need to end in `.ini`. Any file in the common `.ini` form
works ([the `.ini` dialect](../../wrapp/instructions.md#edit)).

## Change a property list

Use `--plist=<key>[:<type>]=<value>`. The type is `bool`, `int`, `real` or
`string`, and a new key without one is a string:

<!-- lint-clean -->
```dockerfile
APP --name="Stay Awake" --default-id=com.example.stay-awake
EDIT Info.plist --create --plist=LSApplicationCategoryType=public.app-category.utilities --plist=NSHighResolutionCapable:bool=true
LAUNCH /usr/bin/caffeinate -d
```

Only top-level keys can be set. A property list is rewritten, so an XML
file loses its comments and layout. `APP` writes into the app's `Info.plist`
after this. It keeps your other keys, and replaces the ones it sets itself
([`APP`](../../wrapp/instructions.md#app)).

## Change a setting each time the app opens

At launch, `EDIT` can change only a file in one of the app's
[stores](../../wrapp/stores.md). The app itself is never written to once
it's built. So copy the default into a store on the first launch, then edit
the copy:

```dockerfile
STORE saves --key=com.example.beneath-a-steel-sky.saves
STORE settings --key=com.example.beneath-a-steel-sky.settings

LAUNCH
  RUN [ -e "${store.settings}/scummvm.ini" ] || cp Resources/scummvm.ini "${store.settings}/scummvm.ini"
  EDIT ${store.settings}/scummvm.ini --ini=scummvm.savepath=${store.saves}
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --config=${store.settings}/scummvm.ini \
      --path=Resources/bass-cd-1.2 --auto-detect
END
```

If a `LAUNCH` block edits a file in the app instead (`EDIT Resources/scummvm.ini …`), `wrappa lint` refuses it:

```text
app.wap:4:3: error[launch-writes-app]: EDIT Resources/scummvm.ini: it's in the app, which is never written to once built: at launch, EDIT edits a file in one of the launch's stores (${store.<name>}/…), seeded from the app's by a step
```

## Change Windows registry settings

If the program runs through the wine module and keeps its settings in the
registry, use `EDIT --registry`. It needs no file, as it edits the prefix's
registry:

```dockerfile
USE wine

STAGE putty FROM wine::macfixes-11.23-build4
  WINE::PREFIX --create
  EDIT --registry="HKCU\Software\SimonTatham\PuTTY\Sessions\Default%20Settings\FontHeight=dword:0000000c"
END
```

`--registry-remove` removes a value or key, and `--registry-import` imports
a `.reg` file. If a [registry layer](../../modules/wine.md#registry-layers)
owns the key at launch, the layer's value wins. The rules are in
[Editing the registry](../../modules/wine.md#editing-the-registry).

## A complete example

Beneath a Steel Sky in ScummVM, made full screen with subtitles at build
time. Its settings and saves live in stores, so ScummVM can write to them:

```dockerfile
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

# At build: the default settings, made in the app.
EDIT Resources/scummvm.ini --create --ini=scummvm.fullscreen=true --ini=scummvm.subtitles=true

LAUNCH
  # The first launch copies the default into the store, where ScummVM may write.
  RUN [ -e "${store.settings}/scummvm.ini" ] || cp Resources/scummvm.ini "${store.settings}/scummvm.ini"
  # At launch: only a file in a store can be edited.
  EDIT ${store.settings}/scummvm.ini --ini=scummvm.savepath=${store.saves}
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --config=${store.settings}/scummvm.ini \
      --path=Resources/bass-cd-1.2 --auto-detect
END
```

`wrappa plan app.wap` shows both `EDIT`s: the build's, and the launch's
with its store paths left to work out when the app opens.

## See also

- [`EDIT`](../../wrapp/instructions.md#edit): every option, and how an
  untidy `.ini` file is edited
- [`REGISTER EDITOR`](../../extensions/extension-points.md#register-editor),
  to add an editor of your own
- [Stores](../../wrapp/stores.md), for settings a program writes
- [Install a Windows program from its installer or discs](windows-installer.md)
