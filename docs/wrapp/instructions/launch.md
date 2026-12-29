# LAUNCH

Says what the app does when someone opens it: start one program, or, as a
block, run steps.

```wrapp
LAUNCH <program> [<argument>…]
```

```wrapp
LAUNCH
  <steps>
END
```

```wrapp
LAUNCH MacOS/stay-awake.sh                       # a program in the app
LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/games/bass --auto-detect
LAUNCH /usr/bin/open -e Resources/readme.txt     # a program of the Mac's

STORE saves
LAUNCH                                           # the block form: steps, with a store
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 \
      --savepath=${store.saves} --auto-detect
END
```

**Good to know**

- **The program is a path in the app** (`MacOS/…`, `Resources/…`) or an
  absolute path on the Mac, and it starts in the app's `Contents/`.
- A launch never writes to the app, which is signed when it's built.
  A program keeps its data in a [store](../stores.md), whose folder a
  `LAUNCH` block's `RUN` passes it as `${store.<name>}`.
- The last `LAUNCH` a stage reaches wins, and a target must reach one, or
  have an `APP --executable` instead.
- A `LAUNCH <program>` takes no stores, and sets environment only through
  `/usr/bin/env`. A program that needs a store's folder is started by the
  block form.

> **Familiar with Docker?** It does the job of `CMD` and `ENTRYPOINT`: what
> runs when the app is opened. As Docker
> keeps `CMD` in the Dockerfile, how the app starts its program is decided
> by the build, as it depends on where the build put the program.

<details>
<summary>Full rules: arguments, the program, stores, which one wins, and launch.json</summary>

- **Its arguments are text**, as a program's are: a word with no `${…}` is
  its text (`3` is the text `3`). A value read alone that's a number or a
  boolean is written as JSON writes it, a list is one argument for each
  item, and an object is an error.
- **What it reads is known when planned**, except for `${platform.…}` in an
  argument, worked out on the Mac the app is opened on. A variable, in its
  program or its arguments, is read at its value at the build's end. Its
  program's path reading anything known only when reached
  (`LAUNCH Resources/${platform.arch}/dosbox`) fails the plan
  (`known-when-reached`), as a launch that works its program out is a block
  ([variables-and-signals.md § "Known when planning"](../variables-and-signals.md#known-when-planning)).
  So does an argument reading anything known only when reached except
  `${platform.…}`, `${store.…}` among them, as it takes no stores (below).
- **The program is a path in the app** (`LAUNCH MacOS/tool`), **or an
  absolute path, a program of the [host](../../glossary.md#host)'s**
  (`LAUNCH /usr/bin/env WINEPREFIX=… MacOS/tool`), started by the app's
  launcher itself ([app-runtime.md](../../app-runtime.md#launching)). One
  outside the app is checked for when the app is opened, not built, as the
  Mac that opens an app may not be the one that built it. Everything after
  it is its arguments. It starts
  in the app's `Contents/`, as a `LAUNCH` block's `RUN` does. It takes no
  environment and no stores of its own, except through `/usr/bin/env` as above,
  which sets variables before starting the program. A program that needs a
  store's folder, or that writes to the folder it starts in, is started by a
  `LAUNCH` block's `RUN`. That `RUN` sets its environment as any shell
  command can, passes it a store's folder, or starts it there
  ([The block form](#the-block-form)):

  ```wrapp
  STORE data
  LAUNCH
    RUN cd ${store.data} && exec "$$OLDPWD/Resources/game/start.sh"   # writes ./saves/ in the store
  END
  ```

- **A launch changes nothing in the app.** The app is signed when it's
  built, so wrappa's own mounts, which place something in the app, aren't
  taken in a launch; a module's [mount type](../../glossary.md#mount-type)
  usable at launch is, as its target is outside the app (in a disk image
  the launch attached). A program reaches a store through its folder's
  path, `${store.<name>}`, given to it by a `LAUNCH` block's `RUN`
  ([Stores](../stores.md#at-launch)).
- **The last `LAUNCH` a stage reaches wins, whichever form each has**: a
  program replaces an earlier block's steps, and a block an earlier
  program. What a stage inherits through `FROM` counts, and `IF`s are
  decided first; a stage with none has its
  parent's. The top level reaches its [`FROM`](from.md) stage's `LAUNCH`
  where its `FROM` is, so one above it that the stage's replaces is a
  warning. Each one reached is checked at its statement, those a later one
  replaces too. The target must reach one, or have an
  `APP --executable` instead ([APP](app.md)), which planning checks,
  and a build fails when a program in the app it runs isn't there once
  it's built (`program-missing`,
  [swift-api.md § "Failing"](../../swift-api.md#failing)).
- **It isn't a step**: the plan records it, so it changes no layer key, and
  the build writes it into the app, as `Resources/wrappa/launch.json`, which
  the launcher reads ([formats/plan.md § "Its schema"](../../formats/plan.md#its-schema),
  [app-runtime.md](../../app-runtime.md)). A launch records its format, so the
  app can tell one recorded before an option it reads. A launch the
  launcher can't read, or of a format's major it doesn't know, fails, shown
  in the error window and the log, and the launcher exits with 1
  ([app-runtime.md § "Before the first step"](../../app-runtime.md#before-the-first-step)).

</details>

## The block form

Written as a block, `LAUNCH` runs steps when the app is opened, in place of
one program:

```wrapp
STORE settings

LAUNCH
  RUN [ -e "${store.settings}/dosbox.conf" ] || cp Resources/dosbox.conf "${store.settings}/dosbox.conf"
  RUN "Resources/DOSBox Staging.app/Contents/MacOS/dosbox" --conf "${store.settings}/dosbox.conf"
END
```

The first `RUN` starts the person's settings from the default the build put
in the app, the first time only.

**Good to know**

- **It takes only what can run when the app is opened**: steps such as
  `RUN`, `STOP`, `WAIT` and `EDIT` of a file in a store, `IF`,
  `TRY` and loops, its own `CONST`, `VAR` and `SIGNAL`, and mounts and
  code instructions usable at launch. `ADD`, `APP`, `STORE`, `LOCK`,
  `INPUT` and `USE` aren't taken.
- Its steps run in order, and a step that fails fails the launch, unless
  it's in a [`TRY`](try.md).
- A `RUN` in it ends when its command and everything the command started
  have ended.
- It's planned when the app is built, and runs unsandboxed, as the person
  who opened the app.

<details>
<summary>Full rules: what its body takes, planning, the build's end, steps, mounts and quitting</summary>

- **Its body context is a launch's**. It takes the instructions whose
  signatures say so: `RUN`, `STOP` and `WAIT`, `EDIT` (of a file in a store,
  `${store.<name>}/…`, as the app isn't written to: [EDIT](edit.md)), and code
  instructions that can be used in a launch
  ([extensions/executable-handlers.md § "Where it can be used"](../../extensions/executable-handlers.md#where-it-can-be-used)).
  It also takes `SET`, `ON`, `TRIGGER`, `TRY`, the loops (`FOR`, `REPEAT`,
  `WHILE` and `BREAK`), the declarations `CONST`, `VAR` and `SIGNAL`, a
  `MOUNT` of a mount type usable at launch (on its own or in a `RUN`'s
  `WITH`), `UNMOUNT`, and `IF`s and custom instructions made only of these.
  - **The rest aren't taken there**: `ADD`, every record (`APP`, `LAUNCH`), the
    other declarations (`STORE`, `LOCK`, `INPUT`, …), a mount of wrappa's
    own types, `USE`, `STAGE` and `LAYER-HINT`. What a launch may reach,
    and what the app is, are decided when it's built.
  - **One reached any way fails the plan**: written in the block, in a custom
    instruction's block it uses, or among a code instruction's steps or
    calls in it, however deep. The error names the instruction and the
    chain that reached it (`LAUNCH` › `SETUP` › `ADD`).
  - **A code instruction whose signature takes only a launch's context** can
    only be used here: anywhere else, it fails the plan the same way.
- **It's planned when the app is built**, as a build's steps are: what's
  known when planned worked out, custom instructions' blocks expanded, and
  each step checked. The
  build records it, planned, so the app runs it without reading the
  `.wap` file
  ([formats/plan.md § "The plan as JSON"](../../formats/plan.md)).
  What's known only when reached (a `${var.…}`, `${event.…}`,
  `${process.…}`, `${store.…}`, `${platform.…}` or `${error.…}`, an `IF`, a
  loop) is left for the app
  ([execution-model.md § "When a value is known"](../../execution-model.md#when-a-value-is-known)).
  A `${platform.…}` is the Mac the app is opened on, which may not be the
  one that built it, so `IF platform.arch == "arm64"` in a launch picks the
  program for the Mac it runs on.
- **It runs after the whole build, so it starts from the build's end**, as if
  it were written there: with everything the target has at its end, each
  variable at its value there, not at the `LAUNCH` statement. What it declares is the
  launch's own, read below it in the launch; the build never sees it. A
  process the build started can't be named in it: it was stopped by its
  stage's end
  ([processes-and-mounts.md](../processes-and-mounts.md#what-ends-them)).

  ```wrapp
  VAR mode = "a"
  STAGE base
    LAUNCH
      RUN echo ${var.mode}   # "b" when the target is game: the launch starts from game's end
    END
  END
  STAGE game FROM base
    SET mode = "b"
  END
  ```

- **Its steps run in order**, each when the one before it ends. A step that
  fails fails the launch, as a program that fails does
  ([app-runtime.md § "Launching"](../../app-runtime.md#launching)), unless it's
  in a [`TRY`](try.md). A process
  it starts with `RUN --detach` runs beside the steps after it, until its `STOP` or the
  launch's end ([processes-and-mounts.md § "In a `LAUNCH` block"](../processes-and-mounts.md#in-a-launch-block)).
- **The launch is all of them**: quitting the
  app ends the step running and every started process, and the launch ends
  when its last step does
  ([app-runtime.md § "Launching"](../../app-runtime.md#launching)).
- **Its `ON`s react as the app runs**, their bodies beside its steps
  ([variables-and-signals.md § "Where `ON` can be written"](../variables-and-signals.md#where-on-can-be-written)).
- **A `RUN` in it starts in the app's `Contents/`**, so its paths mean what
  they do when the app is built, and runs with the launcher's environment, as
  the program does, plus `WRAPPA_LAUNCH`
  ([app-runtime.md § "The launch's processes"](../../app-runtime.md#the-launchs-processes)).
  It ends when its command and everything the command started have ended
  ([processes-and-mounts.md § "In a `LAUNCH` block"](../processes-and-mounts.md#in-a-launch-block)).
  It must not write to the app, which is never written to once built: a
  step writes to a store, through its folder, `${store.<name>}`.
- **A mount in it is of a module's mount type usable at launch**, by a
  `MOUNT`, in a `RUN`'s `WITH` or on its own, lasting until its step ends
  (a `RUN --detach`'s, its `STOP` or `WAIT`), its `UNMOUNT`, or the launch's
  end. Its target is outside the app, so it
  changes nothing signed, and it may name a kept store
  (`--source=store://saves`). wrappa's own types (`store`, `bind`, `fetch`)
  fail the plan there: each places something in the app, and a `bind` or
  `fetch` mount reads what only the Mac that builds has
  ([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](../../extensions/extension-points.md#register-mount-type)).
- **It isn't a step of the build**, and keeps no layer.
- **It's unsandboxed**: its steps run as the person, as the program does
  ([isolation.md § "At launch"](../../isolation.md#at-launch)).

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`no-launch`](../../check-ids.md#no-launch) | A target reaches no `LAUNCH` and has no `APP --executable`. |
| [`launch-and-executable`](../../check-ids.md#launch-and-executable) | A target reaches a `LAUNCH` and has an `APP --executable`. |
| [`known-when-reached`](../../check-ids.md#known-when-reached) | A `LAUNCH <program>`'s program, or an argument, reads a value known only when reached (except `${platform.…}` in an argument). |
| [`wrong-context`](../../check-ids.md#wrong-context) | A `LAUNCH` block reaches an instruction a launch's body context doesn't take. |
| [`mount-type-not-at-launch`](../../check-ids.md#mount-type-not-at-launch) | A launch mounts one of wrappa's own types (`store`, `bind`, `fetch`). |
| [`launch-writes-app`](../../check-ids.md#launch-writes-app) | A launch edits a path in the app. |
| [`overridden-by-from`](../../check-ids.md#overridden-by-from) | A warning: a top-level `LAUNCH` above `FROM` that the stage's `LAUNCH` replaces. |

</details>
