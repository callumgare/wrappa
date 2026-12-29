# USE

Imports a module: another `.wap` file, whose stages, instructions, signals, stores,
locks and values are this file's from the next statement on, named after the
module (`wine::macfixes-11.23-build4`), or as this file's own with `DIRECTLY`. The module's
file is read only if it's allowed, pinned by `--checksum`, or inside an
input's path ([modules/overview.md](../../modules/overview.md)). Its path
starts with `./`, `../` or `/` (`USE ./modules/wine.wap`); a bare
name, such as `USE wine`, is a core module's ([modules/overview.md § "Importing"](../../modules/overview.md#importing)).

```wrapp
USE [--checksum=sha256:<hash>] <path> [--<param>=<value>]… [AS <name>]
USE [--checksum=sha256:<hash>] <path> [--<param>=<value>]… DIRECTLY
USE <core module> [--<param>=<value>]… [AS <name>]
```

```wrapp
USE wine                                      # a core module: WINE::INSTALL, wine::… stages
USE ./modules/scummvm.wap                     # a file in the modules folder: SCUMMVM::ADD-GAME
USE ./modules/platform.wap --account=${input.account} AS platform   # given a param, named platform::…
USE ./engine.wap DIRECTLY                     # its names are this file's own, with no prefix
```

**Good to know**

- **A module has one instance in a build.** Two `USE`s of it giving different
  values are an error.
- A module's top level runs once, the first time the build reaches a `USE` of
  it. Its steps never run.
- A `USE` is never inside an `IF`, a loop or a `TRY`.

<details>
<summary>Full rules: where it's written, params, one instance, and its top level</summary>

- **It has inherited scope.** It's written at the top level, in a stage or in
  a `REGISTER` block, where it's the using stage's. What the module defines can
  be used from the next statement on, in the build's run order: in that stage and
  the stages built `FROM` it. Imported at the top level, it can be used in the
  top level below it and the stages that run after it
  ([blocks-and-scope.md § "Inherited scope"](../blocks-and-scope.md#inherited-scope)).
- **Naming one of its things before its `USE` is an error**, as reading any
  declaration from below it is, whether or not a target is given
  ([blocks-and-scope.md § "The top level"](../blocks-and-scope.md#the-top-level)).
- **It's never written inside an `IF`, a `FOR`, a `REPEAT`, a `WHILE` or a
  `TRY`**, as a `REGISTER` isn't, so the instructions a statement can name never
  depend on a value
  ([blocks-and-scope.md § "Scope blocks"](../blocks-and-scope.md#scope-blocks)).
- **`--<param>=<value>` gives the module's params**, the `PARAM`s at its top
  level, all options ([PARAM](param.md)), as an instruction's options are
  given. Each value is known when the build is planned (written out, an
  input, a const, or a param whose value is), never a variable. One the
  module doesn't declare, or a param without a default left out, fails
  `lint` ([modules/overview.md § "Its params"](../../modules/overview.md#its-params)).
- **A module has one instance in a build**, so it's imported with one set
  of values. Two `USE`s of it with different values fail the plan, whatever
  names they import it under. The error is at the second, naming both statements
  and the values that differ, and `lint` gives it when the values are written
  out. Two with the same values are the same module, under each name. "It" is
  the module's file, by its resolved path, or a core module by its name, so two
  copies of one file are two modules.
- **The module's top level runs once, without a
  [tree](../../glossary.md#tree)**, the first time the build reaches a `USE`
  of it, so a second `USE` doesn't set its variables again. Its declarations and
  `SET`s take effect, in its own order. What needs a tree (`ADD`, `RUN`, `EDIT`, `START`, `STOP`,
  `WAIT`, `MOUNT` and `UNMOUNT`, and its `FROM`) never runs, and `lint` warns
  of each. So a code instruction's use with an execute
  step sets nothing there, as at the top level of a build given a target
  ([execution-model.md § "The top level and the tree"](../../execution-model.md#the-top-level-and-the-tree)).
- **Its `APP`s, `LAUNCH`es and `ON BUILD END`s are its own default build's**,
  and never the importer's.
- **`lint` warns about a file importing one module under two names**. A
  module that a file and one of its imports both use (an app and the wine
  module both using `rosetta`) is ordinary, and isn't warned about.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wrong-context`](../../check-ids.md#wrong-context) | A `USE` inside an `IF`, a loop or a `TRY`. |
| [`unknown-module`](../../check-ids.md#unknown-module) | A bare name that isn't a core module this wrappa has. |
| [`file-missing`](../../check-ids.md#file-missing) | The module's file isn't there. |
| [`not-a-file`](../../check-ids.md#not-a-file) | The path is a folder. |
| [`path-not-allowed`](../../check-ids.md#path-not-allowed) | A file the build may not read, with no `--checksum` and outside every input's path. |
| [`checksum-mismatch`](../../check-ids.md#checksum-mismatch) | The file doesn't match its `--checksum`. |
| [`module-name-needed`](../../check-ids.md#module-name-needed) | No `AS`, and the file's name makes no module name (`app.wap`). |
| [`module-cycle`](../../check-ids.md#module-cycle) | A module that imports itself, directly or through others. |
| [`module-values-differ`](../../check-ids.md#module-values-differ) | Two `USE`s of one module giving it different values. |
| [`unknown-option`](../../check-ids.md#unknown-option) | A param the module doesn't declare. |
| [`missing-option`](../../check-ids.md#missing-option) | A param with no default left out. |
| [`input-in-module`](../../check-ids.md#input-in-module) | The module declares an `INPUT`. |
| [`not-a-wap-file`](../../check-ids.md#not-a-wap-file) | A warning: the file's name doesn't end in `.wap`. |
| [`module-under-two-names`](../../check-ids.md#module-under-two-names) | A warning: one module imported under two names. |
| [`module-top-level-step`](../../check-ids.md#module-top-level-step) | A warning: the module has a step at its top level, which never runs. |

</details>
