# Stages

A simple app's `.wap` file is a short list of statements, run one after
the other. A bigger app's list gets hard to read, and two apps built from
the same `.wap` file can repeat each other's statements. So Wrapp lets you
group statements into a *stage*. Several versions of an app can then share
one stage in place of each repeating it.

The whole file is one stage already, the *top level*, with no name. To make
more, write a `STAGE` block. A stage's statements are inside its block,
which keeps it easy to see where one ends:

<!-- lint-clean -->
```wrapp
STAGE scummvm
  ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
      --unpack=ScummVM.app \
      https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
      Resources/ScummVM.app
END
```

> **Familiar with Docker?** Stages work much as
> [Docker's multi-stage builds](https://docs.docker.com/build/building/multi-stage/) do.
> `STAGE <name> … END` is Docker's `FROM … AS <name>`, with the stage's
> statements inside the block. `ADD stage://<stage>/<path>` is
> `COPY --from=<stage>`. Without a target, `docker build` builds the last
> stage, and wrappa builds the top level.

## Building on another stage with `FROM`

Each stage is built in a [tree](../../glossary.md#tree), the folder the
app's contents are built in. A `STAGE` with no `FROM` starts from an empty
tree. `STAGE bass FROM scummvm` starts from a copy of the tree `scummvm`
built.

The top level starts from an empty tree too. To build it on another stage,
usually one from a module, write `FROM` on a statement of its own, above
the file's first step:

```wrapp
USE wine

FROM wine::macfixes-11.23-build4    # Wine is in the tree already
WINE::PREFIX --create
```

The top level is one stage, so it has one `FROM`. When you need more than
one base, write `STAGE`s, and copy from them with `stage://`, as below.

## Building a stage with `--target`

By default, wrappa builds the top level. To build the app from one of the
file's stages instead, name it with `--target`:

```sh
wrappa build app.wap --target bass --out "Beneath a Steel Sky.app"
```

With `--target`, the top level still runs first, but with no tree. Its
steps, the statements that change a tree, are skipped, and so is its
`FROM`. The rest of it, such as `CONST`s and `STORE`s, runs, and the stages
built after it see them.

So a top-level statement that runs with a target, such as a `CONST` or
`LAUNCH`, can't read a name only `FROM`'s stage declares. `lint` says so
with `read-only-through-from`. Declare the name at the top level, above
`FROM`, not in the stage.

## What a stage inherits

A stage built on another also gets what that stage declared, such as its
`CONST`s and stores
([inherited scope](../../wrapp/blocks-and-scope.md#inherited-scope)). So
does the top level from its `FROM`'s stage.

Here stages only group related statements, to make the file easier to
read:

<!-- lint-clean -->
```wrapp
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky

STAGE scummvm                    # starts from an empty tree
  CONST scummvm-version = "2026.4.0"
  CONST scummvm-checksum = "sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598"
  ADD --checksum=${const.scummvm-checksum} \
      --unpack=ScummVM.app \
      https://downloads.scummvm.org/frs/scummvm/${const.scummvm-version}/scummvm-${const.scummvm-version}-macosx.dmg \
      Resources/ScummVM.app
END

STAGE bass FROM scummvm          # starts from scummvm's tree, ScummVM.app and all
  ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \
      --unpack \
      "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
      Resources/
  LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 --auto-detect
END
```

`bass` starts with everything `scummvm` built, and can read
`${const.scummvm-version}` too.

## Copying files from a stage with `stage://`

As in Docker, you can copy some files from a stage in place of building on
it. `stage://<name>/<path>` is a file or folder in that stage's tree:

```wrapp
ADD stage://scummvm/Resources/ScummVM.app Resources/ScummVM.app
ADD stage://bass/Resources/bass-cd-1.2 Resources/bass-cd-1.2
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 --auto-detect
```

Only the files come with it. The stage is built, but what it declares
stays in the stage
([`stage://`](../../wrapp/paths.md#stage)).

## Built only when needed

A stage is built only when something needs it, the first time it does.
`--target` is one way. A stage's `FROM`, the top level's in the default
build, or a `stage://` that names it is another:

```text
 STAGE scummvm ──FROM──▶ STAGE bass          (--target bass: these two are built)
       │                      │
       └──── stage:// ────────┴──▶ top level (no --target: each built at the ADD that reads it)

 STAGE dosbox                                (nothing names it: never built)
```

## A common mistake

A file whose statements are all inside stages has nothing to build by
default. `wrappa plan app.wap` on the example in
[What a stage inherits](#what-a-stage-inherits) says so:

```text
error[nothing-to-build]: the top level has no steps to build: give a --target, one of its stages, or build on one with FROM
```

Give `--target bass`, or add `FROM bass` at the end of the file. The top
level then builds what `--target bass` would. Top-level steps that copy
from the stages, as in the `stage://` example, work too.

## Where to go next

- [What's in an app bundle](app-bundles-and-paths.md): the tree a stage
  builds, and the paths in it.
- [`STAGE`](../../wrapp/instructions.md#stage) and
  [`FROM`](../../wrapp/instructions.md#from): every rule, including
  building on a folder on your Mac.
- [The top level](../../wrapp/blocks-and-scope.md#the-top-level) and
  [The top level and the tree](../../execution-model.md#the-top-level-and-the-tree):
  how the top level runs with and without a target.
- [`stage://`](../../wrapp/paths.md#stage): copying from a stage.
