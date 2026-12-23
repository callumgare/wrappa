# STAGE

A stage: a tree that can be built on, copied from or built as the target,
made by the statements in its body. It's a scope block, written only at the
top level ([Blocks and scope](../blocks-and-scope.md#scope-blocks)). What's
declared in it is passed on to the stages built `FROM` it
([Inherited scope](../blocks-and-scope.md#inherited-scope)).

```wrapp
STAGE <name> [FROM <stage or path>]
  …
END
```

```wrapp
STAGE scummvm                              # starts from an empty tree
  ADD --checksum=sha256:5614… --unpack=ScummVM.app \
      https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
      Resources/ScummVM.app
END

STAGE game FROM scummvm                    # starts from scummvm's tree; build it with --target=game
  ADD --checksum=sha256:5320… --unpack \
      "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
      Resources/
  LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 --auto-detect
END

STAGE update FROM ./last-build/Contents    # starts from a folder on the Mac, which must be allowed
  ADD stay-awake.sh MacOS/stay-awake.sh
END
```

**Good to know**

- **A stage is built only when it's needed**: as the target (`--target`), or
  because the top level or a stage being built is built on or copies from it.
- How the top level runs, with a `--target` and without one, is
  [execution-model.md § "The top level and the tree"](../../execution-model.md#the-top-level-and-the-tree).
- A `FROM` with a `/` in it is a folder on the Mac; any other is a stage's name.

> **Familiar with Docker?** A `STAGE … END` block is a build stage, like a
> Dockerfile's `FROM … AS <name>`, with its statements inside the block.
> `FROM <stage>` builds on another stage. `ADD stage://<stage>/<path>` copies
> from one, as `COPY --from` does. Docker builds the last stage when none is
> named. Here a stage is built only when it's asked for.

<details>
<summary>Full rules: names, FROM a stage or a path, and when a stage is built</summary>

- **`<name>`** is required, and follows the rule for stage names
  ([syntax.md](../syntax.md)). A stage can be named anywhere in the file,
  above or below it; one that builds on or copies from itself, directly or
  through others, is an error ([Inherited scope](../blocks-and-scope.md#inherited-scope)).
- **Without `FROM`**, the stage starts from an empty tree, and, with a target, from what the top level recorded.
  A module's stage starts from none of its module's top-level `APP`s and
  `LAUNCH`es, which are its own default build's
  ([USE](use.md)).
- **`FROM <stage or path>`** starts it from something else:
  - **A stage** starts it from that stage's tree, and what that stage records
    (its launch, `APP`) and declares: another stage of the file, or a
    module's (`FROM wine::macfixes-11.23-build4`). A module's stage records
    only its own, so with a target, a stage of the built file built from
    one starts from the top level's records with that stage's over them, as
    `APP`s combine: its own values win, entitlements add up, and its
    launch, if it has one, wins.
  - **A path** names a folder of the Mac's (`FROM /Volumes/PuTTY/Contents`),
    and starts the stage with a clone of everything in it as its tree,
    recording nothing and declaring nothing: the stage starts from the top
    level's declarations, and with a target its records, as one without
    `FROM` does. Nothing in it is special: a
    folder an app was built into, a `launch.json` or an `Info.plist` among
    its files, is copied as any file is, and the stage's own `LAUNCH` and
    `APP` say what the app does. It's read only if it's allowed, as any path
    outside the app is ([isolation.md](../../isolation.md#paths-outside-the-app));
    a relative one is in the `.wap` file's folder. The clone isn't kept as a
    layer, as it's on the Mac already; the stage's steps are, their keys
    starting from the folder's fingerprint, so a change in the folder
    builds them again
    ([building/what-builds-keep.md](../../building/what-builds-keep.md#layers)).
  - **A value with a `/` in it is a path**; any other is a stage's name, as no
    stage's name has one.
  - **A path can come from a value**, as any argument can
    ([value-expressions.md](../value-expressions.md)):
    `STAGE update FROM ${input.previous}` starts from the folder an input
    gives, which the input's path allows. A value naming a stage is an
    error: a stage passes on what it declares and registers, and which
    instructions a stage has, so how its statements read, mustn't depend on a
    value ([execution-model.md § "What may be computed when"](../../execution-model.md#what-may-be-computed-when)).
- **A stage is built only when it's needed**: when it's the target
  (`--target`), or the top level, or another stage being built, is built on or
  copies from it
  ([execution-model.md § "The top level and the tree"](../../execution-model.md#the-top-level-and-the-tree)).
- **A file with stages whose top level has no step and no [`FROM`](from.md)
  can't be built without a `--target`**, as an empty Dockerfile can't be. A
  top-level `LAUNCH` there is only the stages' default.
- **A file with no stage whose top level has a `LAUNCH` and no step builds an
  app that runs a program already on the Mac**, from an empty tree, as a
  Dockerfile of `FROM` and `CMD` builds an image that adds no files.
  `APP --default-id=com.example.stay-awake` and
  `LAUNCH /usr/bin/caffeinate -d` alone make an app. With no step, `FROM` or
  `LAUNCH`, it can't be built.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`bad-name`](../../check-ids.md#bad-name) | A name that breaks the rule for stage names. |
| [`uppercase-name`](../../check-ids.md#uppercase-name) | A warning: a name written all in upper case, as an instruction is. |
| [`wrong-context`](../../check-ids.md#wrong-context) | A `STAGE` inside another block. |
| [`stage-cycle`](../../check-ids.md#stage-cycle) | A stage that builds on or copies from itself, directly or through others. |
| [`path-not-allowed`](../../check-ids.md#path-not-allowed) | `FROM` a folder the build may not read. |
| [`file-missing`](../../check-ids.md#file-missing) | `FROM` a path with no folder there. |
| [`unknown-target`](../../check-ids.md#unknown-target) | A `--target` naming no stage. |
| [`nothing-to-build`](../../check-ids.md#nothing-to-build) | A file whose top level builds nothing (no step and no `FROM`, nor, in a file with no stage, a `LAUNCH`) built without a `--target`. |

</details>
