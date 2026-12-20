# Share steps between apps with modules

Put the steps several apps share in one `.wap` file, a module, and import
it from each app's `.wap` file with `USE`. This page builds a module that
sets up ScummVM, and a Beneath a Steel Sky app that uses it.
[Modules](../concepts/modules.md) explains the idea.

## 1. Write the module

Make a folder for your modules beside your app, and a `.wap` file in it.
Put what every app shares in stages, and the steps each app repeats in
instructions:

<!-- lint-clean -->
```wrapp
# modules/scummvm.wap: ScummVM, and a way to add a game to it.
PARAM games --default=Resources/games

STAGE engine
  ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
      --unpack=ScummVM.app \
      https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
      Resources/ScummVM.app
END

REGISTER INSTRUCTION add-game
  PARAM url --option
  PARAM checksum --option
  ADD --checksum=${param.checksum} --unpack ${param.url} ${param.games}/
END
```

- `PARAM games` is a value each app may give. `PARAM`s go at the top of
  the file, before anything else. Each is an option on the `USE`.
- `STAGE engine` is what every game builds from.
- `add-game` is an instruction of the module's own
  ([Write your own instruction](write-your-own-instruction.md)).

A module never declares an `INPUT`: it gets its values from the app that
imports it, as params ([Its params](../../modules/overview.md#its-params)).

## 2. Import it with `USE`

In the app's `.wap` file, import the module by its path, give its params,
and build `FROM` its stage. The module's things are named with its file's
name in front, `scummvm::`:

```wrapp
# Beneath a Steel Sky, built from the scummvm module's engine stage.
USE ./modules/scummvm.wap --games=Resources/games

APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky

FROM scummvm::engine
SCUMMVM::ADD-GAME \
    --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \
    --url="https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip"
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm \
    --path=Resources/games/bass-cd-1.2 --auto-detect
```

The path starts with `./`, so it's a file beside `app.wap`. A name with no
`./`, `../` or `/` is a core module, such as `wine`. Use `AS` to give the
module another name: `USE ./modules/scummvm.wap AS svm` makes its stage
`svm::engine`.

## 3. Let the build read the module

A module is a file outside the app, so a build reads it only when you let
it. Without that, `lint` stops at the `USE`:

```text
app.wap:2:5: error[path-not-allowed]: the module /Users/you/games/modules/scummvm.wap is outside the app, and nothing allows reading it: allow it or its folder (--allow-path), or pin it with --checksum
```

Either allow the module's folder when you lint, plan and build:

```sh
wrappa plan app.wap --allow-path modules/
```

Or pin the module by its checksum, so the build needs no allowed path.
Get the checksum with `wrappa hash`:

```sh
wrappa hash modules/scummvm.wap
```

```text
sha256:9b79e5304997d78ecfe26df2e18418eb25d9d3952035ed40a2adf7b03e1fd9a0
```

```wrapp
USE --checksum=sha256:9b79e5304997d78ecfe26df2e18418eb25d9d3952035ed40a2adf7b03e1fd9a0 \
    ./modules/scummvm.wap --games=Resources/games
```

A pinned module that changes fails the plan until you update the checksum.
Allow the folder while you're still editing the module, and pin it once
it's settled ([Download a file safely](download-safely.md)).

## 4. Check the plan

`wrappa plan` shows the module's statements under its `USE`, its
instruction's under each use, with the values the `USE` gave in place (long
values shortened here):

```text
USE /Users/you/games/modules/scummvm.wap --games=Resources/games
  REGISTER INSTRUCTION add-game
    PARAM url --option
    PARAM checksum --option
    ADD --checksum=${param.checksum} --unpack ${param.url} ${param.games}/
  END
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky
STAGE scummvm::engine
  ADD --checksum=sha256:5614… \
      --unpack=ScummVM.app \
      https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
      Resources/ScummVM.app
END
FROM scummvm::engine
SCUMMVM::ADD-GAME \
    --checksum=sha256:5320… \
    --url="https://downloads.scummvm.org/…/bass-cd-1.2.zip"
  ADD --checksum=sha256:5320… --unpack https://downloads.scummvm.org/…/bass-cd-1.2.zip Resources/games/
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm \
    --path=Resources/games/bass-cd-1.2 --auto-detect
needs at least 72.9 MB on Macintosh HD, and what 1 step writes
```

The module's stage comes before the `FROM`, as your app builds on it. Another game's
`.wap` file imports the same module the same way, and builds `FROM
scummvm::engine` too.

## Good to know

- **Every `USE` of a module gives it the same values.** A build has one
  instance of each module, so two `USE`s with different params fail the
  plan.
- A relative path in the module, such as an `ADD`'s source, is in the
  module's folder, not the app's.
- A module's stores are found by their keys, so give each a key of its own,
  such as `org.scummvm.saves` ([Its stores](../../modules/overview.md#its-stores)).

## See also

- [Modules](../../modules/overview.md): importing, names, params, stores
  and `USE … DIRECTLY`.
- [USE](../../wrapp/instructions.md#use)
