# What's in an app bundle, and the two kinds of path

A Mac app looks like one file in Finder, but it's a folder. wrappa builds
that folder, and almost every path in a `.wap` file points somewhere in
it. This page explains the folder's layout, then the two places a path can
mean: in the app, or on your Mac.

## The app is a folder

Here is the Beneath a Steel Sky app from the
[examples gallery](../examples.md), after a build:

```text
Beneath a Steel Sky.app/
  Contents/                 ← a path in the app starts here
    Info.plist              the app's name, id and icon, written from APP
    MacOS/
      wrappa-launcher       what macOS starts when someone opens the app
    Resources/
      ScummVM.app/          from ADD … Resources/ScummVM.app
      bass-cd-1.2/          from ADD --unpack … Resources/
      wrappa/launch.json    what LAUNCH said to run
    _CodeSignature/         the signature wrappa adds last
```

`Info.plist` is how macOS learns what the app is called and which program
to start. You don't write it yourself: wrappa fills it in from `APP` after
the last step. `MacOS/` holds programs and `Resources/` holds everything
else, which is the convention every Mac app follows.

The program macOS starts is wrappa's *launcher*. It reads `launch.json` and
runs what your `LAUNCH` named ([Launching](../../app-runtime.md#launching)).
The person's own files, such as saved games, never go in the bundle. They
live in a store, a folder outside it, so a rebuild can replace the whole app
without losing them ([The person's files](../../app-runtime.md#the-persons-files)).

## A path in the app, or a path on your Mac

Stay Awake, the smallest app in the gallery, shows both kinds of path:

```dockerfile
APP --name="Stay Awake" --default-id=com.example.stay-awake

ADD stay-awake.sh MacOS/stay-awake.sh   # from beside app.wap, into Contents/MacOS/
LAUNCH MacOS/stay-awake.sh              # Contents/MacOS/stay-awake.sh, in the app
```

Both are relative paths, and they mean different places:

- A relative path is in the app, starting at its `Contents/`.
  `MacOS/stay-awake.sh` is `Contents/MacOS/stay-awake.sh`. This is the usual
  case: a destination, a file to edit, the program to launch.
- Where something is read from your Mac, a relative path starts at the
  `.wap` file's folder instead. `ADD`'s source is the common one, as a
  Dockerfile's sources come from its build context.
- An absolute path is your Mac's (`/usr/bin/caffeinate`).

The plan writes every path of your Mac's in full, so you can see what a
build will read. `wrappa plan app.wap --allow-path .` shows Stay Awake's
`ADD` like this:

```text
ADD /Users/you/stay-awake/stay-awake.sh MacOS/stay-awake.sh    # app.wap:3
```

Why two kinds? A build writes only inside the app, so most paths name a
place in it. Reading from your Mac is the exception, and **a build reads a
file of your Mac's only when you allow it**: with `--allow-path`, a checksum
or an input ([Paths outside the app](../../isolation.md#paths-outside-the-app)).
Starting at the `.wap` file's folder means the project still works when you
move its folder.

## Paths with a scheme

Some paths start with a scheme, as a URL does. The scheme says what the
rest of the path means:

| Scheme | Means | Example |
| --- | --- | --- |
| `https://`, `http://` | A download | `ADD --checksum=sha256:… https://… Resources/` |
| `stage://` | A file in another stage's tree | `ADD stage://scummvm/Resources/ScummVM.app Resources/ScummVM.app` |
| `store://` | A file in a store, a folder outside the app | `ADD store://defaults/scummvm.ini Resources/scummvm.ini` |
| `wine://` | A Windows path in a Wine prefix, from the wine module | `"wine://C:\Program Files\PuTTY\putty.exe"` |

wrappa works out each scheme's path while planning, so the plan shows what
it means. A module can add a scheme: `USE wine` gives you `wine://`, and its
short form `C:\…`, which the PuTTY example uses as an `ADD` destination.

## A common mistake

A scheme works only once something registers it. This `ADD` is PuTTY's,
written with the full `wine://` form in a file with no `USE wine`:

<!-- expect: undeclared-name -->
```dockerfile
ADD --checksum=sha256:16cbe40fb24ce2d422afddb5a90a5801ced32ef52c22c2fc77b25a90837f28ad \
    https://the.earth.li/~sgtatham/putty/0.83/w64/putty.exe "wine://C:\Program Files\PuTTY\putty.exe"
```

fails like this:

```text
app.wap:2:61: error[undeclared-name]: wine://C:\Program Files\PuTTY\putty.exe: nothing registers the path scheme wine:// here; a path with a scheme is that scheme's, registered above it with REGISTER PATH-SCHEME
```

The fix is a `USE wine` above it, as the PuTTY example starts with
([The wine module](../../modules/wine.md)). wrappa never reads an unknown
scheme as an ordinary relative path, so a typo can't quietly name the wrong
file.

## Where to go next

- [Stages and `FROM`](stages-and-from.md): what `stage://` copies from.
- [Paths](../../wrapp/paths.md): every rule for paths, and each scheme in
  full.
- [The app at runtime](../../app-runtime.md): what the launcher does when
  the app opens.
- [`APP`](../../wrapp/instructions.md#app): what goes in `Info.plist`.
