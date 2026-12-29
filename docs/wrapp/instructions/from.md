# FROM

Builds the top level on a stage, or on a folder on the Mac, in place of an
empty tree. The top level is one stage, so it's written once, above the
top level's first step. A stage of its own gives its base with
[`STAGE … FROM`](stage.md).

```wrapp
FROM <stage or path>
```

```wrapp
STAGE scummvm
  ADD --checksum=sha256:5614… --unpack=ScummVM.app \
      https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
      Resources/ScummVM.app
END

FROM scummvm                               # the default build is scummvm, and what follows
ADD --checksum=sha256:5320… --unpack \
    "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
    Resources/
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 --auto-detect
```

```wrapp
USE wine

FROM wine::macfixes-11.23-build4           # the app starts with Wine in it
WINE::PREFIX --create
ADD --checksum=sha256:16cb… \
    https://the.earth.li/~sgtatham/putty/0.83/w64/putty.exe "C:\Program Files\PuTTY\putty.exe"
LAUNCH
  RUN wine 'C:\Program Files\PuTTY\putty.exe'
END
```

**Good to know**

- **It shapes only the default build.** With a `--target`, it's skipped,
  as the top level's steps are, and no stage starts from it.
- Statements above it, such as `USE`, `CONST` and `APP`, can't read what
  the stage declares. Steps can't be above it.
- A top level of `FROM` and no step builds that stage as the default
  build: `FROM bass` alone builds what `--target bass` would.
- A `FROM` with a `/` in it is a folder on the Mac; any other is a stage's
  name, as for `STAGE … FROM`.

> **Familiar with Docker?** It's a Dockerfile's last `FROM`: the stage the
> image is built from. The stages before it are `STAGE` blocks, and wrappa
> builds a file's top level by default, never a stage it guesses.

<details>
<summary>Full rules: where it's written, what it passes on, with a target, and records</summary>

- **It's the top level's own, outside every block**: in a stage, a block
  or any other body context it's an error, as a stage names its base in its
  `STAGE` line, and what the tree starts from never depends on a value.
  Written twice, it's an error, as the top level is one stage.
- **It's written above the first step.** A step here is what `wrappa fmt`
  counts as one ([cli/fmt.md § "The style"](../../cli/fmt.md#the-style)): `ADD`,
  `RUN`, `EDIT`, `START`, `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`, a use of a
  custom, module or code instruction, which may change the tree, and an
  `IF`, `FOR` or `LAYER-HINT` holding any of them. `ON BUILD END`, whose
  body holds steps, counts too. `USE`, declarations, `SET`, `APP`,
  `LAUNCH`, `REGISTER`, `TRIGGER`, an `IF` holding no step and any other
  `ON` may come before it.
- **`<stage or path>` is what `STAGE … FROM` takes**, by the same rules
  ([STAGE](stage.md)): a stage of the file or a module's
  (`FROM wine::macfixes-11.23-build4`), or a folder on the Mac, which must
  be allowed and there: a path with no folder fails the plan. A value may
  give a path, never a stage's name.
- **The stage runs where `FROM` is reached**, in the default build, and
  sees the top level as it stands there, as a stage a top-level step needs
  does at that step. A stage reading a top-level declaration below `FROM`
  is an error, whether or not a target is given
  ([blocks-and-scope.md § "The top level"](../blocks-and-scope.md#the-top-level)).
- **It passes on what `STAGE … FROM` does**: the stage's tree, what it
  declares and registers, its records (`APP`, `LAUNCH`) and its
  `ON BUILD END` blocks ([Inherited scope](../blocks-and-scope.md#inherited-scope)).
  A variable is one [handle](../../glossary.md#handle) along the run order, so a
  top-level step below `FROM` reads a variable as the stage's last `SET` left
  it. A path passes on its folder's files only.
- **It passes them on to the top level alone.** Another stage starts from
  the top level's own declarations, never from what `FROM` passes on, so
  it sees the same names with a target or without one.
- **Records combine in the run order**: the stage's `APP`s and `LAUNCH`
  are reached at `FROM`. A top-level `APP` value or `LAUNCH` below it wins
  over the stage's. One above it loses to the stage's, which `lint` warns
  of, as the top of a file is where an `APP` usually goes
  ([APP](app.md), [LAUNCH](launch.md)).
- **With a `--target`, it's skipped**, as a step is: the stage isn't
  built for it, and nothing the top level passes on to the stages comes
  from it. So a top-level statement that takes effect with a target may
  not use a name that only `FROM` gives, whether or not a target is
  given, as the same `.wap` file can be built either way: it reads no such
  value, and names no such signal, store or lock. Such a statement
  is a declaration, `SET`, an `IF`'s condition, a `FOR`'s list, `APP`,
  `LAUNCH` wherever it's written, `ON`, `TRIGGER`, a `USE`'s params, or a
  body whose steps run with a target: `ON BUILD END`'s (the target's end
  steps) and a `REGISTER` block's (run wherever its handler is used). A
  step may use one.
- **A use of an instruction only the stage registers** is read with the
  stage's [signature](../../glossary.md#signature), known when planned, and
  with a target skipped whole, as a step is.
- **A module's top level may have one**: it shapes the module's own
  default build, and is skipped where the module is used, as its steps
  are, which `lint` warns of ([modules/overview.md](../../modules/overview.md)).
- **A file whose top level has a `FROM` has something to build**, steps or
  none: its default build is that stage and what the top level adds.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wrong-context`](../../check-ids.md#wrong-context) | A `FROM` in a stage, a block or any body context but the top level. |
| [`from-twice`](../../check-ids.md#from-twice) | The top level has a second `FROM`. |
| [`from-below-step`](../../check-ids.md#from-below-step) | A `FROM` below the top level's first step. |
| [`read-only-through-from`](../../check-ids.md#read-only-through-from) | A top-level statement that takes effect with a target uses a name only `FROM` gives. |
| [`overridden-by-from`](../../check-ids.md#overridden-by-from) | A warning: a top-level `APP` value or `LAUNCH` above `FROM` that the stage's replaces. |
| [`module-top-level-step`](../../check-ids.md#module-top-level-step) | A warning: a `FROM` in a module's top level, skipped where the module is used. |
| [`path-not-allowed`](../../check-ids.md#path-not-allowed) | `FROM` a folder the build may not read. |
| [`file-missing`](../../check-ids.md#file-missing) | `FROM` a path with no folder there. |

</details>
