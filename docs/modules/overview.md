# Modules

A [**module**](../glossary.md#module) is a `.wap` file imported by another with
`USE`. What it defines is the importer's from that line on, under the module's
name, so `.wap` files can share stages and steps (setting up an engine, a series'
common install) without copying them. The Wrapp language itself is
[wrapp/overview.md](../wrapp/overview.md).

Second Chance's modules are something else, a Swift engine with
instructions, options and path types of its own. Those are set aside for now
([second-chance-modules.md](../second-chance-modules.md)).

```dockerfile
# modules/wine.wap
STORE prefix-data --key=com.example.wine.prefix-data
STORE temp --retention=cache --key=com.example.wine.temp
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
# game.wap
USE ./modules/wine.wap

INPUT disc --kind=host-relative-path

STAGE game FROM wine::macfixes-11.23-build4
  ADD ${input.disc}/setup.exe setup.exe
  WINE::INSTALL --exe=setup.exe
  LAUNCH MacOS/drift
END
```

## Importing

```dockerfile
USE [--checksum=sha256:<hash>] <path> [--<param>=<value>]… [AS <name>]
USE [--checksum=sha256:<hash>] <path> [--<param>=<value>]… DIRECTLY
USE <core module> [--<param>=<value>]… [AS <name>]
```

- **`<path>` is the module's file, and starts with `./`, `../` or `/`**,
  as a path in Node's `import` does. It's a file, never a folder: a folder
  fails the build (`not-a-file`). Its name ends in `.wap` by convention;
  one that doesn't is read all the same, and `lint` warns about it. A relative one is in the importing
  `.wap` file's folder, a module's own folder for a module's `USE`:
  `USE ./modules/wine.wap`. It's written out, never worked out from a
  value, as which instructions a line can name never depends on one
  ([execution-model.md § "What may be computed when"](../execution-model.md#what-may-be-computed-when)).
- **Anything else is a core module's name**
  ([Core modules](#core-modules)): `USE wine`. So is `USE modules/wine.wap`,
  which fails, as there's no core module of that name; the error says a file
  is written `./modules/wine.wap`. This way, a core module added in a
  later wrappa can never change what an existing `USE` imports.
- **It is read like any file outside the app**: only when whoever runs the
  build allowed it, `--checksum` pins it, or it's inside an input's path
  ([isolation.md § "Paths outside the app"](../isolation.md#paths-outside-the-app)).
  A module beside the `.wap` file still needs its folder allowed
  (`--allow-path modules/`). A file that doesn't match its `--checksum`
  fails the plan. Each `USE` is held to this, a second `USE` of a file read
  already too, and one not allowed fails the same way whether or not the file
  is there, as nothing about it is looked at before it's allowed.
- **`USE` has inherited scope**: written at the top level, in a stage or in a
  `REGISTER` block (where it's the using stage's), but never inside an `IF`,
  a `FOR`, a `REPEAT`, a `WHILE` or a `TRY`, as a `REGISTER` can't be, so
  which modules a line can name never depends on a value
  ([blocks-and-scope.md § "Scope blocks"](../wrapp/blocks-and-scope.md#scope-blocks)). What the module defines can
  be used from the next line on, in the build's run order: in that stage and the
  stages built `FROM` it, or, imported at the top level, in the top level below
  it and the stages that run after it ([blocks-and-scope.md § "Inherited
  scope"](../wrapp/blocks-and-scope.md#inherited-scope)). Naming one of its
  things before its `USE` is an error, as reading any declaration from below it
  is, whether or not a target is given ([blocks-and-scope.md § "The top
  level"](../wrapp/blocks-and-scope.md#the-top-level)).
- **A module is a whole `.wap` file**, checked as one ([cli.md § "What it
  checks"](../cli.md#what-it-checks)), with one exception: it declares no
  `INPUT`s. An input is a value from whoever runs the build; a module is
  given values by whoever imports it, as params ([Its params](#its-params)).
- **Importing doesn't build anything.** A module's stages are built only when
  a target needs one, like any stage.
- **A module's [top level](../glossary.md#top-level) runs once, without a
  [tree](../glossary.md#tree)**, the first time the build reaches a `USE` of
  it, so a second `USE`, with the same values, doesn't set its states again
  ([Its params](#its-params)). Its declarations and
  `SET`s take effect, in its own order; its steps (`ADD`, `RUN`, `EDIT`), and
  `START`, `STOP`, `WAIT`, `MOUNT` and `UNMOUNT`, never run. Its `APP`s and
  `LAUNCH`es are its own default build's, and never the importer's
  ([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).
- **A module that imports itself**, directly or through others, is an error.

## Its name

Everything a module defines is the importer's under the module's name:

- **`AS <name>` names it.**
- **Without `AS`, the name is its file's**, with a `.wap` suffix (in any
  case) taken off: `modules/wine.wap` is `wine`. A file whose name doesn't
  end in `.wap` gives its whole name: `modules/wine` is `wine`. It's the name
  its path is written with, not that of a file a link there leads to.
- **A name follows the rule for stage names**
  ([wrapp/syntax.md](../wrapp/syntax.md)), and isn't `app`. A file name
  that doesn't make one (`app.wap`, `2d.wap`) needs `AS`, or the build
  fails.
- **Two imports of one file may not have the same name**: a `USE` whose name
  one of the file's imports already has fails the build.
- **The same module imported twice, under two names, is one module under
  two namespaces**: its top level runs once, and its stores are the same,
  as a store is found by its key ([Its stores](#its-stores)). `lint` warns
  about one file doing this. A module that a file and one of its imports
  both use (an app and the wine module both using `rosetta`) is ordinary,
  and isn't warned about.

## Its namespace

What a module defines is named `<module>::<name>`:

| Defined in the module | Used by the importer |
| --- | --- |
| a stage `macfixes-11.23-build4` | `STAGE game FROM wine::macfixes-11.23-build4`, `ADD stage://wine::macfixes-11.23-build4/<path> …`, `--target wine::macfixes-11.23-build4` |
| an instruction `install` | `WINE::INSTALL --exe=setup.exe` |
| a signal `busy` | `ON SIGNAL wine::busy`, `${wine::signal.busy.<field>}` in it |
| a store `temp` | `--mount=type=store,source=wine::temp,…` |
| a lock `client` | `STORE … --exclusive=wine::client` |
| a `CONST` or `STATE` `bin` | `${wine::const.bin}`, `${wine::state.bin}`, or `wine::const.bin` where a line expects a whole expression (the importer's `SET` can't change one) |

- **Inside the module, its own things have their short names**: the module
  above writes `${const.bin}`, not `${wine::const.bin}`.
- **A stage built `FROM` a module's stage keeps the module's name** for
  what it inherits: `STAGE game FROM wine::macfixes-11.23-build4` reads
  `${wine::state.drives}` and uses `WINE::INSTALL`
  ([blocks-and-scope.md § "Finding a name"](../wrapp/blocks-and-scope.md#finding-a-name)).
- **Names nest.** If A imports B and B imports C, A names C's things through
  both: `b::c::helper`.
- **A module's store is found by its [store key](../glossary.md#store-key)**
  ([Its stores](#its-stores)), not by the name it's imported under.
- **A module's paths are its own**: a relative source path in it (`ADD`'s, a `bind`
  mount's) is in the module's folder. Its
  steps are held to the same isolation as the importer's.
- **A module's top-level steps never run when it's imported**, as nothing can
  name them, though its top-level declarations and `SET`s take effect
  ([Importing](#importing)); the build's default target is the importing
  `.wap` file's top level
  ([blocks-and-scope.md § "The top level"](../wrapp/blocks-and-scope.md#the-top-level)).

## Its params

```dockerfile
# modules/platform.wap
PARAM account --default=default
STORE sign-in --retention=cache --shared-by=key --key=com.example.platform.sign-in.${param.account} --exclusive

# game.wap
INPUT account --default=default
USE ./modules/platform.wap --account=${input.account} AS platform
```

- **A module declares its params with `PARAM`** at the start of its top
  level, as a custom instruction does at the start of its body, and its
  importer gives them on its `USE`, `--<name>=<value>`
  ([PARAM](../wrapp/instructions.md#param)). They're always options, so
  `--option` needn't be written, and values only, not handles, for now.
  None is named `checksum`, `USE`'s own option, nor `format`, `help` or
  `allow-path`, which `wrappa module` takes (`allow-path` clarified
  2026-12-11).
- **They're read anywhere in the module's file** as `${param.<name>}`,
  inside its instructions' bodies too. Their scope is lexical: the
  closest `PARAM` of a name is the one read, so an instruction's own hides
  the module's, and an instruction's body never sees its caller's params
  unless they're passed on.
- **Each value is known when the build is planned**: written out, an
  input, a const, or a param whose value is (a `USE` in a `REGISTER` block,
  or a module passing its own on to one it imports), never a state. A
  value for a param the module doesn't declare, or a param with no default
  left out, fails `lint`.
- **A module has one instance in a build**, so it's imported with one set
  of values. Two `USE`s of it with different values fail the plan, whatever
  names they import it under, at the second, naming both lines and the
  values that differ, and `lint` when the values are written out. Two with the same
  values are the same module. It's the same module when its file's
  resolved path is the same, or, for a core module, its name: two copies
  of one file are two modules.
- **A module built rather than imported** (its own default build, or any
  `.wap` file with `PARAM`s at its top level) gives each its default, and
  one without a default fails the build.
- **A module's tools take its values** before the tool's name
  (`wrappa module ./modules/platform.wap --account=alice sign-out`),
  and listing its tools needs none
  ([cli.md § "wrappa module"](../cli.md#wrappa-module)).

## Its stores

```dockerfile
STORE prefix-data --key=com.example.wine.prefix-data
```

- **A module's stores are declared as any `.wap` file's are**, and found
  by their [store key](../glossary.md#store-key), so they're the same
  whatever the importer calls the module: `USE ./modules/wine.wap AS
  wine10` names the store `wine10::prefix-data`, and it's the same store,
  with the person's data in it. A module gives its stores keys of their own
  (reverse DNS, `com.example.wine.prefix-data`), so they're never the same
  as the importing app's, which defaults to a store's name.
- **It can share a store with other apps**, `--shared-by=key`: a platform
  module's sign-in serves every game that imports the module with the same
  account, so the person signs in once for each. A store shared by
  `app-bundle-id`, the default, is one for each app. Anything that declares
  the same key and sharing reaches the same store, so two modules that
  must share one each declare it ([wrapp/stores.md](../wrapp/stores.md)).
- **A new store is a new key**: a module that wants a fresh store (a
  cache made in a new format) gives it a new key.

## Core modules

A **core module** is one that ships with wrappa, imported by its name alone
(`USE wine`), with no file to find. Nothing needs allowing to read it, and
every program built on the wrappa package that includes one has the same
one.

- **It's written as any module is**: a `.wap` file, and its [code
  instructions](../extensions/executable-handlers.md) and other handlers as
  Swift in its own folder, compiled into wrappa. It registers them all at
  that one folder, with no `--checksum`
  (`REGISTER INSTRUCTION install ./Handlers/`), as one program serves
  several registrations, told apart by what each request names
  ([extensions/executable-handlers.md § "Registering one"](../extensions/executable-handlers.md#registering-one);
  clarified 2026-12-11).
- **It's part of wrappa**, built into it, so it's the version of the wrappa
  that builds. Its code instructions run inside wrappa, and a layer's key
  holds wrappa's revision of each one it ran
  ([building/layers.md](../building/layers.md)).
- **Its name is its own**: `USE wine` names it `wine`, unless `AS` gives
  another. `DIRECTLY` and `--checksum` aren't taken: `USE wine DIRECTLY`
  fails `wrong-argument-count`, and `USE --checksum=… wine`
  `unknown-option` (clarified 2026-12-11).
- **A program built on wrappa includes the core modules it links**
  ([swift-api.md § "Configuring"](../swift-api.md#configuring)), and a core
  module brings those it uses (`wine` brings `rosetta`). A `USE` of one the
  program doesn't include fails `unknown-module`, saying so, as a name no
  core module has does (clarified 2026-12-11).
- **A core module and a file can share a name**: `USE wine` is the core
  module, `USE ./wine.wap` the file. A file is never found by a bare name.

Specified and built (M6): [wine](wine.md), for Windows programs through
Wine, and [rosetta](rosetta.md), for x86_64 code on Apple silicon, which
wine uses.

## Importing directly

`USE <path> DIRECTLY` makes what the module defines the importer's own, with
no name in front: a stage `macfixes-11.23-build4` in it is `macfixes-11.23-build4` in the importer.

It's for a module made of several files: one `.wap` file that a person imports,
which imports the rest `DIRECTLY`. The module can lay its own files out however
suits it, and whoever uses it still writes one name:

```dockerfile
# modules/wine/wine.wap, the file people import
USE ./versions.wap DIRECTLY
USE ./install.wap DIRECTLY
```

```dockerfile
# game.wap
USE ./modules/wine/wine.wap  # its things are wine::macfixes-11.23-build4, wine::install
```

- **It has no name**, so it takes no `AS`, and a file whose name makes no
  module name (`app.wap`) can be imported this way.
- **A name it brings that the importer already has**, of its own or from
  another import, fails the build, naming both.
- **Only its names change**: its stores are still found by their keys,
  as any module's are ([Its stores](#its-stores)), so changing an import
  to or from `DIRECTLY` never moves a person's data.
- **It takes the module's params** as any `USE` does, and is the same
  module, with one set of values, as a named import of the same file.

## Deviations from Second Chance

| Deviation | Decided |
| --- | --- |
| A module is a `.wap` file imported by path (`USE <path> [AS <name>]`, `USE <path> DIRECTLY`), its things named `<module>::<name>`. In Second Chance, a module is a folder with a `module.yaml`, Swift engines and `.wap` file stages, added by id and version (`USE <module>@<constraint>`), and its things are named `<module>.<name>`. | Callum, 2026-11-13; `::` rather than `:`, Callum, 2026-11-14: `wine:prefix` read like Docker's `image:tag`, and `:` is left for path schemes (`wine://…`). |
| An importer gives a module values, as its top level's `PARAM`s, on its `USE` (`--<param>=<value>`), and a module has one instance in a build, so two `USE`s of it with different values fail. A module still declares no `INPUT`s. | Callum, 2026-11-13, no values for now; params given at `USE`, Callum, 2026-12-06, so a module's stores can be keyed on what the importer chooses (an account); one instance per module, Callum, 2026-12-06. |
| A module's file is held to the isolation rules (allowed, pinned by `--checksum`, or inside an input's path). | Callum, 2026-11-13. |
| Core modules ship with wrappa, imported by name (`USE wine`), written as `.wap` files with code instructions and built into wrappa. A module's file is written with `./`, `../` or `/` (`USE ./modules/wine.wap`). | Callum, 2026-11-14: a bare name is always a core module's, so a core module added later can't change what an existing `USE` imports. |
