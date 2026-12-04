# Modules

A [**module**](../glossary.md#module) is a Wrappfile imported by another with
`USE`. What it defines is the importer's from that line on, under the module's
name, so Wrappfiles can share stages and steps (setting up an engine, a series'
common install) without copying them. The Wrappfile language itself is
[wrappfile/overview.md](../wrappfile/overview.md).

> **Status: draft spec, nothing implemented yet.** Second Chance's modules are
> something else, a Swift engine with instructions, options and path types of
> its own. Those are set aside for now
> ([second-chance-modules.md](../second-chance-modules.md)).

```dockerfile
# modules/wine.wrappfile
MODULE com.example.wine
STORE prefix-data
STORE temp --retention=cache
CONST bin = "SharedSupport/wine/bin"

STAGE v10
  ADD --checksum=sha256:9a1f… --unpack https://example.com/wine-10.0.tar.xz SharedSupport/
END

REGISTER INSTRUCTION install
  PARAM exe --option
  RUN ${const.bin}/wine "${param.exe}"
END
```

```dockerfile
# Wrappfile
USE ./modules/wine.wrappfile

INPUT disc --kind=host-relative-path

STAGE game FROM wine::v10
  ADD ${input.disc}/setup.exe setup.exe
  WINE::INSTALL --exe=setup.exe
  LAUNCH MacOS/drift
END
```

## Importing

```dockerfile
USE [--checksum=sha256:<hash>] <path> [AS <name>]
USE [--checksum=sha256:<hash>] <path> DIRECTLY
USE <core module> [AS <name>]
```

- **`<path>` is the module's file, and starts with `./`, `../` or `/`**,
  as a path in Node's `import` does. A relative one is in the importing
  Wrappfile's folder, a module's own folder for a module's `USE`:
  `USE ./modules/wine.wrappfile`.
- **Anything else is a core module's name**
  ([Core modules](#core-modules)): `USE wine`. So is `USE modules/wine.wrappfile`,
  which fails, as there's no core module of that name; the error says a file
  is written `./modules/wine.wrappfile`. This way, a core module added in a
  later wrappa can never change what an existing `USE` imports.
- **It is read like any file outside the app**: only when whoever runs the
  build allowed it, `--checksum` pins it, or it's inside an input's path
  ([isolation.md § "Paths outside the app"](../isolation.md#paths-outside-the-app)).
  A module beside the Wrappfile still needs its folder allowed
  (`--allow-path modules/`).
- **`USE` has inherited scope**: written at the top level, in a stage or in a
  `REGISTER` block (where it's the using stage's), but never inside an `IF`,
  a `FOR`, a `REPEAT`, a `WHILE` or a `TRY`, as a `REGISTER` can't be, so
  which modules a line can name never depends on a value
  ([blocks-and-scope.md § "Scope blocks"](../wrappfile/blocks-and-scope.md#scope-blocks)). What the module defines can
  be used from the next line on, in the build's run order: in that stage and the
  stages built `FROM` it, or, imported at the top level, in the top level below
  it and the stages that run after it ([blocks-and-scope.md § "Inherited
  scope"](../wrappfile/blocks-and-scope.md#inherited-scope)). Naming one of its
  things before its `USE` is an error, as reading any declaration from below it
  is, whether or not a target is given ([blocks-and-scope.md § "The top
  level"](../wrappfile/blocks-and-scope.md#the-top-level)).
- **A module is a whole Wrappfile**, checked as one ([cli.md § "What it
  checks"](../cli.md#what-it-checks)), with one exception: it declares no
  `INPUT`s, as an importer can't give it values yet. Its custom instructions
  still take `PARAM`s.
- **Importing doesn't build anything.** A module's stages are built only when
  a target needs one, like any stage.
- **A module's [top level](../glossary.md#top-level) runs once, without a
  [tree](../glossary.md#tree)**, the first time the build reaches a `USE` of
  it, so a second `USE` doesn't set its states again. Its declarations and
  `SET`s take effect, in its own order; its steps (`ADD`, `RUN`, `EDIT`), and
  `START`, `STOP`, `WAIT`, `MOUNT` and `UNMOUNT`, never run. Its `APP`s and
  `LAUNCH`es are its own default build's, and never the importer's
  ([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).
- **A module that imports itself**, directly or through others, is an error.

## Its name

Everything a module defines is the importer's under the module's name:

- **`AS <name>` names it.**
- **Without `AS`, the name is its file's**, with a `.wrappfile` suffix (in any
  case) taken off: `modules/wine.wrappfile` is `wine`.
- **A file named just `Wrappfile` must be given a name** with `AS`, or the
  build fails.
- **A name follows the rule for stage names**
  ([wrappfile/syntax.md](../wrappfile/syntax.md)), and can't be `app`,
  which comes before a `::` in the full name of a Wrappfile's own store
  (`app::saves`). A file name that doesn't make one needs `AS`.
- **Two imports of one file may not have the same name**: a `USE` whose name
  one of the file's imports already has fails the build.
- **The same module imported twice, under two names, is two namespaces**,
  whose stores are the same, as they belong to the module's id
  ([Its stores](#its-stores)).

## Its namespace

What a module defines is named `<module>::<name>`:

| Defined in the module | Used by the importer |
| --- | --- |
| a stage `v10` | `STAGE game FROM wine::v10`, `ADD stage://wine::v10/<path> …`, `--target wine::v10` |
| an instruction `install` | `WINE::INSTALL --exe=setup.exe` |
| a signal `busy` | `ON SIGNAL wine::busy`, `${wine::signal.busy.<field>}` in it |
| a store `temp` | `--mount=type=store,source=wine::temp,…` |
| a lock `client` | `STORE … --exclusive=wine::client` |
| a `CONST` or `STATE` `bin` | `${wine::const.bin}`, `${wine::state.bin}`, or `wine::const.bin` where a line expects a whole expression (the importer's `SET` can't change one) |

- **Inside the module, its own things have their short names**: the module
  above writes `${const.bin}`, not `${wine::const.bin}`.
- **A stage built `FROM` a module's stage keeps the module's name** for
  what it inherits: `STAGE game FROM wine::v10` reads
  `${wine::state.drives}` and uses `WINE::INSTALL`
  ([blocks-and-scope.md § "Finding a name"](../wrappfile/blocks-and-scope.md#finding-a-name)).
- **Names nest.** If A imports B and B imports C, A names C's things through
  both: `b::c::helper`.
- **A module's store is owned by the module's id**, which it states with
  `MODULE` ([Its stores](#its-stores)), not by the name it's imported under.
- **A module's paths are its own**: a relative source path in it (`ADD`'s, a `bind`
  mount's) is in the module's folder. Its
  steps are held to the same isolation as the importer's.
- **A module's top-level steps never run when it's imported**, as nothing can
  name them, though its top-level declarations and `SET`s take effect
  ([Importing](#importing)); the build's default target is the importing
  Wrappfile's top level
  ([blocks-and-scope.md § "The top level"](../wrappfile/blocks-and-scope.md#the-top-level)).

## Its stores

```dockerfile
MODULE com.example.wine
STORE prefix-data
```

- **A module that declares a store or lock states its id** with
  [`MODULE`](../wrappfile/instructions.md#module), chosen by its author
  ([MODULE](../wrappfile/instructions.md#module)). A `USE` of one that declares either without an id fails. A store
  declared in one of its instructions' bodies doesn't count: it's the
  using stage's, owned as that stage's stores are
  ([wrappfile/stores.md](../wrappfile/stores.md)).
- **Its stores are owned by its id**
  (`com.example.wine::prefix-data`), so they're the same whatever the
  importer calls the module: `USE ./modules/wine.wrappfile AS wine10` names
  the store `wine10::prefix-data`, and it's the same store, with the
  person's data in it.
- **It can share a store with every app that uses it**, `--shared-by=module`:
  a Steam module's sign-in serves every game that imports the module, so
  the person signs in once. A store shared by `app`, the default, is one
  for each app. Two modules that must share a store import a third that
  declares it ([wrappfile/stores.md](../wrappfile/stores.md)).
- **A new store is a new name**: a module that wants a fresh store (a
  cache made in a new format) declares one with a new name, or a new id.

## Core modules

A **core module** is one that ships with wrappa, imported by its name alone
(`USE wine`), with no file to find. Nothing needs allowing to read it, and
every program built on the wrappa package has the same ones.

- **It's written as any module is**: a Wrappfile, and its [code
  instructions](../extensions/executable-handlers.md) as Swift packages in its
  own folder (`REGISTER INSTRUCTION install ./Install/`).
- **It's part of wrappa**, built into it, so it's the version of the wrappa
  that builds. Its code instructions run inside wrappa, and a layer's key
  holds wrappa's revision of each one it ran
  ([building/layers.md](../building/layers.md)).
- **Its name is its own**: `USE wine` names it `wine`, unless `AS` gives
  another. `DIRECTLY` and `--checksum` aren't taken.
- **A core module and a file can share a name**: `USE wine` is the core
  module, `USE ./wine` the file. A file is never found by a bare name.

Specified so far, neither built yet: [wine](wine.md), for Windows
programs through Wine, and [rosetta](rosetta.md), for x86_64 code on
Apple silicon, which wine uses.

## Importing directly

`USE <path> DIRECTLY` makes what the module defines the importer's own, with
no name in front: a stage `v10` in it is `v10` in the importer.

It's for a module made of several files: one Wrappfile that a person imports,
which imports the rest `DIRECTLY`. The module can lay its own files out however
suits it, and whoever uses it still writes one name:

```dockerfile
# modules/wine/wine.wrappfile, the file people import
USE ./versions.wrappfile DIRECTLY
USE ./install.wrappfile DIRECTLY
```

```dockerfile
# Wrappfile
USE ./modules/wine/wine.wrappfile  # its things are wine::v10, wine::install
```

- **It has no name**, so it takes no `AS`, and a file named `Wrappfile` can be
  imported this way.
- **A name it brings that the importer already has**, of its own or from
  another import, fails the build, naming both.
- **Only its names change**: its stores are still owned by its `MODULE` id,
  as any module's are ([Its stores](#its-stores)), so changing an import
  to or from `DIRECTLY` never moves a person's data.

## Deviations from Second Chance

| Deviation | Decided |
| --- | --- |
| A module is a Wrappfile imported by path (`USE <path> [AS <name>]`, `USE <path> DIRECTLY`), its things named `<module>::<name>`. In Second Chance, a module is a folder with a `module.yaml`, Swift engines and Wrappfile stages, added by id and version (`USE <module>@<constraint>`), and its things are named `<module>.<name>`. | Callum, 2026-11-13; `::` rather than `:`, Callum, 2026-11-14: `wine:prefix` read like Docker's `image:tag`, and `:` is left for path schemes (`wine://…`). |
| An importer gives a module no values: a module declares no `INPUT`s. | Callum, 2026-11-13: not for now. |
| A module's file is held to the isolation rules (allowed, pinned by `--checksum`, or inside an input's path). | Callum, 2026-11-13. |
| Core modules ship with wrappa, imported by name (`USE wine`), written as Wrappfiles with code instructions and built into wrappa. A module's file is written with `./`, `../` or `/` (`USE ./modules/wine.wrappfile`). | Callum, 2026-11-14: a bare name is always a core module's, so a core module added later can't change what an existing `USE` imports. |
