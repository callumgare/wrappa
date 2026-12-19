# Tutorial: a classic game with saves

In this tutorial you'll build *Beneath a Steel Sky*, Revolution Software's
1994 adventure, as a Mac app. Revolution made the game freeware for
[ScummVM](https://www.scummvm.org), which runs it. Your app will hold both
ScummVM and the game, and keep the player's saved games safe when you
rebuild it.

You'll need [wrappa installed](install.md), and to have done
[your first app](first-app.md). Along the way you'll download files with a
pinned checksum, unpack a disk image and a zip, keep saves in a store, and
give the app an icon.

## Start a folder

Make a folder for the app and go into it:

```sh
mkdir beneath-a-steel-sky
cd beneath-a-steel-sky
```

ScummVM and the game come from ScummVM's website. The folder holds only
the `.wap` file and, later on, the app's icon.

## Download ScummVM

Make a file named `app.wap` holding this:

```dockerfile
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky

ADD --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app
```

This `ADD` downloads ScummVM's disk image. `--unpack=ScummVM.app` takes the
one folder `ScummVM.app` out of the image and puts it at
`Resources/ScummVM.app` in your app. A `\` at the end of a line lets the statement
go on below.

Check it:

```sh
wrappa lint app.wap
```

wrappa refuses:

```text
app.wap:3:1: error[request-not-allowed]: https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg may not be requested: allow it (--allow-net-req), pin it with --checksum, or give it as an input
```

A build reaches only the network you allow, just as it reads only the files
you allow ([Network access](../../isolation.md#network-access)). The best
fix is a checksum. It pins the download to one exact file, so a build
fails rather than use a file that changed on the server.

## Get the checksum

To get a file's checksum, download the file once yourself and give it to
`wrappa hash`:

```sh
curl -LO https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg
wrappa hash scummvm-2026.4.0-macosx.dmg
```

It prints the checksum, ready to paste:

```text
sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598
```

You can delete the downloaded file afterwards. Add the checksum to the
`ADD`, and say what to run when the app opens:

```dockerfile
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky

ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app

LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm
```

Run `wrappa lint app.wap` again. It prints nothing, so the file is fine.
A pinned download is also kept in wrappa's
[download cache](../../building/caching.md#the-download-cache), so a
rebuild doesn't download it again.

## Add the game

The game's data files come as a zip, which holds one folder,
`bass-cd-1.2`. Add a second `ADD` below the first, and point ScummVM at the
game:

```dockerfile
ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \
    --unpack \
    "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
    Resources/

LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 --auto-detect
```

A bare `--unpack` unpacks the whole zip into `Resources/`, so the game ends
up in `Resources/bass-cd-1.2`. wrappa tells a zip from a disk image by what's
inside it, so both use the same option
([ADD](../../wrapp/instructions.md#add)). The new `LAUNCH` replaces the old
one: the last one wins. ScummVM's `--path` names the game's folder, and
`--auto-detect` starts the game it finds there.

## Keep the saves

The app is signed when it's built, so a launch never writes into it.
ScummVM needs somewhere else to put saved games. That's a store: a folder
kept outside the app, which survives a rebuild
([Stores](../../wrapp/stores.md)).

Add a `STORE` after `APP`, and change the `LAUNCH` to a block:

```dockerfile
STORE saves --key=com.example.beneath-a-steel-sky.saves

LAUNCH
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 \
      --savepath=${store.saves} --auto-detect
END
```

- `STORE saves` declares the store. It lasts until someone removes it, as
  `keep`, the default retention, does.
- `--key` names the store's folder. With one, you can rename the store in
  the `.wap` file and keep its saves. Without one, `wrappa lint` warns.
- `${store.saves}` is the store's folder on the Mac that opens the app.
  ScummVM's `--savepath` tells it to save there.

**A `LAUNCH` of one program can't read a store, so the program is started
by a `RUN` in a `LAUNCH` block.** A block runs its steps in order when
someone opens the app ([The block form](../../wrapp/instructions.md#the-block-form)).

## Give it an icon

An app without an icon of its own shows wrappa's generic icon. The gallery
has an icon for this game. Download it into your folder:

```sh
curl -LO https://raw.githubusercontent.com/callumgare/wrappa/main/examples/beneath-a-steel-sky/icon.icns
```

Add `--icon` to the `APP`, and an `ADD` below it that copies the icon into
the app:

```dockerfile
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky \
    --icon=Resources/icon.icns

ADD icon.icns Resources/icon.icns
```

- `--icon` names an `.icns` file in the app. macOS looks for an app's icon
  only in its `Resources/` folder, so the `ADD` puts it there
  ([APP](../../wrapp/instructions.md#app)).
- `icon.icns` is outside the app, as Stay Awake's script was. The build
  reads it only if you allow it with `--allow-path icon.icns`.

## Check and plan it

Lint the whole file, then ask wrappa what a build would do:

```sh
wrappa lint app.wap --allow-path icon.icns
wrappa plan app.wap --allow-path icon.icns
```

`lint` prints nothing. `plan` lists each statement with where it's written,
and ends with the disk space the build needs:

```text
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky --icon=Resources/icon.icns    # app.wap:1
ADD /Users/you/beneath-a-steel-sky/icon.icns Resources/icon.icns    # app.wap:4
STORE saves --key=com.example.beneath-a-steel-sky.saves    # app.wap:6
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 --unpack=ScummVM.app https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg Resources/ScummVM.app    # app.wap:8
…
needs at least 72.9 MB on Macintosh HD, and what 1 step writes
```

## Build it

```sh
wrappa build app.wap --out "Beneath a Steel Sky.app" --allow-path icon.icns
```

The first build downloads ScummVM and the game, so it takes a while. Three
statements are numbered, the three `ADD`s, as they're the steps that change
the app. The output looks like this, shortened, with download progress
between its lines:

```text
build started
stage (top level) started
#- [-/3] APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky --icon=Resources/icon.icns
#1 [1/3] ADD icon.icns Resources/icon.icns
#- [-/3] STORE saves --key=com.example.beneath-a-steel-sky.saves
#2 [2/3] ADD --checksum=sha256:5614… --unpack=ScummVM.app https://downloads.scummvm.org/… Resources/ScummVM.app
#3 [3/3] ADD --checksum=sha256:5320… --unpack "https://downloads.scummvm.org/…/bass-cd-1.2.zip" Resources/
#- [-/3] LAUNCH
stage (top level) built
signing (ad hoc)
signed (ad hoc)
installed /Users/you/beneath-a-steel-sky/Beneath a Steel Sky.app
```

Open the app as you did Stay Awake, and the game's icon is in the Dock.
The store's folder is made the first time the app opens, in
`~/Library/Application Support/com.example.beneath-a-steel-sky/stores/com.example.beneath-a-steel-sky.saves/contents/`
([Where each lives](../../wrapp/stores.md#where-each-lives)). Build the app
again and that folder is left as it was.

## The whole file

Here's the finished `app.wap`, with comments:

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

It's the gallery's
[examples/beneath-a-steel-sky/](../../../examples/beneath-a-steel-sky/),
which builds with the same command:

```sh
wrappa build app.wap --out "Beneath a Steel Sky.app" --allow-path icon.icns
```

## What you built

You've built a game from two downloads, each pinned by a checksum you got
with `wrappa hash`. You've unpacked one folder from a disk image and a whole
zip, and kept the player's saves in a store that a rebuild leaves alone.
The app has an icon of its own, copied in from beside the `.wap` file.

## Where next

- [Tutorial: a Windows program](windows-program.md): run a Windows program
  in an app, with the wine module.
- [Stores](../../wrapp/stores.md): every kind of store, and where each lives.
- [ADD](../../wrapp/instructions.md#add): checksums, mirrors and every
  format `--unpack` reads.
- [LAUNCH](../../wrapp/instructions.md#launch): what a launch can run, and
  the block form.
