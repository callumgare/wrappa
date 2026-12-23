# Give a build files from your Mac

Let a build read a file or folder of yours, such as a DOS game you own or a
settings file beside the `.wap` file.

A build reads nothing outside the app unless something allows it, not even
the files beside the `.wap` file. That keeps a build from reading your files
by accident ([Isolation](../../isolation.md#paths-outside-the-app)). You can
allow a path in three ways:

- **An input**, for a path that changes from build to build or from person
  to person, such as a game folder.
- **`--allow-path`**, for files that come with the `.wap` file, such as a
  script or a settings file.
- **A checksum**, for a file whose exact contents the `.wap` file names
  (`ADD --checksum=sha256:…`).

## Ask for a path with an input

Declare an [`INPUT`](../../wrapp/instructions/input.md) of the kind
`host-relative-path`, and read it as `${input.<name>}`:

```wrapp
INPUT game --kind=host-relative-path
ADD ${input.game} Resources/game/
```

Give it when you lint, plan or build, with `--input <name>=<path>`. A
relative path is from the folder you run wrappa in:

```sh
wrappa build app.wap --out "DOS Game.app" --input game="$HOME/Games/my-game"
```

The input allows the build to read that path and everything beneath it
([What it allows](../../wrapp/instructions/input.md#what-it-allows)). Every input is
given before the build starts, and wrappa never asks for one as it runs.

If you leave the input out, `wrappa plan` says where it's needed:

```text
app.wap:14:7: error[missing-input]: input.game is read here, but nothing gives it a value: give it with --input game=<value>, or give its INPUT a --default
```

A path that isn't there fails at the `INPUT`, and a misspelt name is
caught too:

```text
error[undeclared-input]: --input gmae is given, but the .wap file declares no INPUT gmae: it declares game
```

## Allow files beside the `.wap` file

Name each file or folder with `--allow-path`. Give it as many times as you
need. A folder allows everything in it:

```sh
wrappa build app.wap --out "DOS Game.app" --allow-path dosbox.conf
```

Without it, `ADD dosbox.conf …` fails before anything is built:

```text
app.wap:17:1: error[path-not-allowed]: /Users/you/dos-game/dosbox.conf is outside the app, and nothing allows reading it: allow it (--allow-path), pin it with --checksum, or give it as an input
```

Like an input's path, a relative `--allow-path` is from the folder you run
wrappa in, not the `.wap` file's folder
([Allowed paths](../../isolation.md#allowed-paths)). To try a `.wap` file
out quickly, `--allow-path='*'` allows any path, with a warning.

## What a `RUN` can read

A `RUN`'s command runs in a sandbox. It can read the paths your inputs and
`--allow-path` allow, and the Mac's own system files. It can't read the
rest of your files, or write outside the app, except to the stores it
mounts ([RUN's sandbox](../../isolation.md#runs-sandbox)). A command that tries
fails with "Operation not permitted". A build never reads a store the app
keeps your data in, either ([What a build may reach](../../wrapp/stores.md#what-a-build-may-reach)).

## A complete example

A DOS game you own, in DOSBox Staging. Your game folder is an input. A settings
file beside the `.wap` file is allowed with `--allow-path`:

```wrapp
# A DOS game you own, in DOSBox Staging.
APP --name="DOS Game" --default-id=com.example.dos-game

# The folder holding your copy of the game, given with --input.
INPUT game --kind=host-relative-path

# DOSBox Staging, a universal app, from its disk image.
ADD --checksum=sha256:a016f04c25b0c27cc3dfa4165cd7242feb36d647fc9b3e4990ca83257d1012ad \
    --unpack="DOSBox Staging.app" \
    https://github.com/dosbox-staging/dosbox-staging/releases/download/v0.83.1/dosbox-staging-macOS-v0.83.1.dmg \
    "Resources/DOSBox Staging.app"

# Your game's files, copied into the app.
ADD ${input.game} Resources/game/

# A settings file beside the .wap file, read with --allow-path.
ADD dosbox.conf Resources/dosbox.conf

LAUNCH
  RUN "Resources/DOSBox Staging.app/Contents/MacOS/dosbox" \
      --conf Resources/dosbox.conf Resources/game
END
```

Plan it with both, from the `.wap` file's folder:

```sh
wrappa plan app.wap --input game="$HOME/Games/my-game" --allow-path dosbox.conf
```

The plan shows each input's value under it, with the path made absolute:

```text
INPUT game --kind=host-relative-path
  # is "/Users/you/Games/my-game"
```

DOSBox Staging mounts the folder named on its command line as drive `C:`.
Your game is copied into the app, so rebuilding with a different folder
rebuilds from that `ADD` on.

## See also

- [Inputs](../../wrapp/instructions/input.md): every kind of input, defaults and lists
- [Isolation](../../isolation.md): what a build and an app can reach, and
  why
- [`wrappa build`](../../cli/build.md): `--input`, `--allow-path`
  and the other options
- [Change .ini and plist settings](edit-settings.md), to make `dosbox.conf`
  in the build instead
