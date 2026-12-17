# Stages and `FROM`

A small `.wap` file is one list of statements, built from top to bottom.
A bigger one can split its build into *stages*: named parts that build on
each other, or that other parts copy files from. This page explains what a
stage is, how `FROM` and `stage://` connect stages, and why wrappa builds a
stage only when something asks for it.

## A stage is a tree of files

Each stage builds a *tree*: a folder laid out like an app's `Contents/`.
The statements in its body run against that tree, and it starts empty
unless `FROM` says otherwise.

<!-- lint-clean -->
```dockerfile
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky

STAGE scummvm                    # starts from an empty tree
  ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
      --unpack=ScummVM.app \
      https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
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

`STAGE bass FROM scummvm` starts `bass` with a copy of everything `scummvm`
built. It also gets what `scummvm` declared, such as its `CONST`s and
stores ([Inherited scope](../../wrapp/blocks-and-scope.md#inherited-scope)).
`FROM` can name a module's stage too. The PuTTY example starts from
`wine::macfixes-11.23-build4`, a stage of the wine module with Wine in it.

## The target, and the default build

The *target* is what a build turns into the app. You pick a stage with
`--target`:

```text
wrappa build app.wap --target bass --out "Beneath a Steel Sky.app"
```

Without `--target`, the target is the *top level*: every statement outside
the stages, read as one stage of its own. That's the *default build*, and
it's how the gallery's Stay Awake and Beneath a Steel Sky are built.

The two cases treat the top level differently:

- With `--target`, the top level runs first, with no tree. Its
  declarations, such as `CONST` and `STORE`, are in place for every stage,
  and every stage starts from its `APP`. Its steps are skipped.
- Without one, the top level is the build. Its steps run in order, from
  an empty tree.

## Copying from a stage: `stage://`

The top level can't build `FROM` a stage, but it can copy from one. A path
starting `stage://<name>/` reads a file in that stage's tree:

```dockerfile
ADD stage://scummvm/Resources/ScummVM.app Resources/ScummVM.app
ADD stage://bass/Resources/bass-cd-1.2 Resources/bass-cd-1.2
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 --auto-detect
```

Only files come across, never the stage's declarations. A stage can copy
from another stage the same way. The stage it names is built first.

```text
 STAGE scummvm ──FROM──▶ STAGE bass          (--target bass: these two are built)
       │                      │
       └──── stage:// ────────┴──▶ top level (no --target: each built at the ADD that reads it)

 STAGE dosbox                                (nothing names it: never built)
```

## Built only when asked

**A stage is built only when the target needs it**: as the target itself, or
because a stage being built starts `FROM` it or copies from it. A stage
nothing asks for costs nothing, so one file can hold several variants of an
app side by side. Where a stage sits in the file doesn't matter either.

> **Coming from Docker?** `STAGE <name> … END` is `FROM … AS <name>` with its
> statements inside the block, and `ADD stage://<stage>/<path>` is
> `COPY --from=<stage>`. With no target, `docker build` builds the last
> stage. wrappa never guesses which stage you meant.

## A common mistake

A file whose statements are all inside stages has nothing to build by
default. `wrappa plan app.wap` on the first example on this page says so:

```text
error[nothing-to-build]: the top level has no steps to build: give a --target, one of its stages
```

Give `--target bass`, or add top-level steps that copy from the stages, as
in the `stage://` example above.

## Where to go next

- [What's in an app bundle](app-bundles-and-paths.md): the tree a stage
  builds, and the paths in it.
- [`STAGE`](../../wrapp/instructions.md#stage): every rule, including `FROM`
  a folder on your Mac.
- [The top level](../../wrapp/blocks-and-scope.md#the-top-level) and
  [The top level and the tree](../../execution-model.md#the-top-level-and-the-tree):
  how the top level runs with and without a target.
- [`stage://`](../../wrapp/paths.md#stage): copying from a stage.
