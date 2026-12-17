# Modules

A *module* is a `.wap` file that another `.wap` file imports with `USE`.
Its stages, instructions, stores and values become the importer's, under
the module's name. Several apps can then share one way of setting up an
engine, in place of each copying it.

```text
 modules/scummvm.wap                     app.wap
 ┌──────────────────────────┐            ┌────────────────────────────────────┐
 │ PARAM games              │  USE ──▶   │ USE ./modules/scummvm.wap          │
 │ STAGE engine             │            │ STAGE game FROM scummvm::engine    │
 │ REGISTER INSTRUCTION     │            │   SCUMMVM::ADD-GAME …              │
 │   add-game               │            │                                    │
 └──────────────────────────┘            └────────────────────────────────────┘
```

## A module is a `.wap` file

You write a module as you write any `.wap` file. This one sets up ScummVM
and gives a way to add a game to it:

<!-- lint-clean -->
```dockerfile
# modules/scummvm.wap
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

Importing a module builds nothing. Its stages are built only when a build
needs one, as any stage is. Its top-level steps never run for the importer
([Importing](../../modules/overview.md#importing)).

## `::` names

What a module defines is named `<module>::<name>`. Without `AS`, the
module's name is its file's, with `.wap` taken off, so
`modules/scummvm.wap` is `scummvm`:

| In the module | In the importer |
| --- | --- |
| the stage `engine` | `STAGE game FROM scummvm::engine` |
| the instruction `add-game` | `SCUMMVM::ADD-GAME --url=… --checksum=…` |
| a store `saves` | `scummvm::saves` |
| a `CONST` `version` | `${scummvm::const.version}` |

Inside the module, its own things keep their short names. The prefix keeps
two modules that both have a stage `engine` apart
([Its namespace](../../modules/overview.md#its-namespace)).

## Params, and one instance per build

A module can declare `PARAM`s at the top of its file. The importer gives
them on its `USE`, as options: `USE ./modules/scummvm.wap --games=Resources/games`.
A param with a default may be left out
([Its params](../../modules/overview.md#its-params)).

**A module has one instance in a build.** Its top level runs once, the
first time the build reaches a `USE` of it. It has one set of values, so
two `USE`s that give it different values fail the plan. `lint` catches
them too when the values are written out, even under two names:

```dockerfile
USE ./modules/scummvm.wap --games=Resources/games
USE ./modules/scummvm.wap --games=Resources/other AS other
```

```text
app.wap:2:1: error[module-values-differ]: modules/scummvm.wap has one instance in a build, but its USEs give it different values: --games="Resources/games" on app.wap:1, "Resources/other" here
app.wap:2:1: warning[module-under-two-names]: modules/scummvm.wap is imported as scummvm on line 1 too: one module under two names is one instance, its top level run once
```

A module's stores are found by their keys, never by the name it's imported
under. Renaming the import leaves a person's saved data where it was
([Its stores](../../modules/overview.md#its-stores)).

## Core modules

Some modules ship inside wrappa. You import one by its name alone, with no
file to find and nothing to allow:

- `USE wine` brings [wine](../../modules/wine.md), for Windows programs.
  Its stages are Wine versions to build `FROM`, such as
  `wine::macfixes-11.23-build4`, and its instructions include
  `WINE::PREFIX`.
- `USE rosetta` brings [rosetta](../../modules/rosetta.md), for x86_64
  programs on Apple silicon. The wine module uses it for you.

A file is always written as a path, starting with `./`, `../` or `/`, and
a bare name is always a core module. So a core module added to a later
wrappa can never change what one of your `USE`s imports
([Core modules](../../modules/overview.md#core-modules)).

## Why modules

- Each game's `.wap` file stays short. Setting up an engine, or a
  series' common install, lives in one file.
- Names never clash. The `::` prefix keeps a module's names apart from
  yours and from other modules'.
- A module is read like any file outside the app. A build reads it only
  when you allow it or its folder, or pin it with `--checksum`. So a `.wap` file
  you build can't import a file from elsewhere on your Mac without your say
  ([Paths outside the app](../../isolation.md#paths-outside-the-app)).

## A common mistake

Inside the importer, a module's stage needs its prefix. `STAGE game FROM engine`
looks for a stage of your own:

```text
app.wap:6:17: error[undeclared-name]: no stage engine is declared here: a stage is a STAGE of this file, or of a module imported DIRECTLY
```

Write `FROM scummvm::engine`. A module made of several files can bring
names in without a prefix, with
[`USE … DIRECTLY`](../../modules/overview.md#importing-directly).

## Where to go next

- [Share steps between apps with modules](../how-to/share-steps-with-modules.md):
  write and use a module, step by step.
- [Modules](../../modules/overview.md): every rule for `USE`, names,
  params and stores.
