# Build planning

Before a build runs anything, its [target](../glossary.md#target) is worked out into a [plan](../glossary.md#plan).
The plan holds the [stages](../glossary.md#stage) it needs, in the [run order](../glossary.md#run-order), which the target fixes, so whatever a
[step](../glossary.md#step) reads is the same in every build of that target
([execution-model.md § "The run order"](../execution-model.md#the-run-order)).
It also holds the [top level](../glossary.md#top-level): run first, without a [tree](../glossary.md#tree), given a target, or as a stage
of its own without one
([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).
Planning works out everything [known when planned](../glossary.md#known-when-planned)
([execution-model.md § "When a value is known"](../execution-model.md#when-a-value-is-known)),
except what a `LAUNCH` [block](../glossary.md#block) leaves for when the [app](../glossary.md#app) runs
([LAUNCH § "The block form"](../wrapp/instructions/launch.md#the-block-form)).
It expands [custom instructions](../glossary.md#custom-instruction), works out
`${…}` and [expressions](../glossary.md#expression), and decides `IF`s for this build (the
Mac, and the [inputs](../glossary.md#input) it's given). Every path comes out in full form, an input's path included,
and each [instruction](../glossary.md#instruction) in upper case. The files the steps read are recorded with the plan, for
[layers](../glossary.md#layer) to hash. `wrappa plan` prints one, each
[statement](../glossary.md#statement) as `wrappa fmt` lays it out, its
comments left out, with each value in place where it's known: its chunks'
`display` ([Content and spans](../formats/plan.md#content-and-spans)). A branch an `IF`
didn't take is shown `(Not taken)`, and a custom or code instruction's
statements are indented under its use, as a module's are under its `USE`.
The `LAUNCH` the target records has its steps as planned for the launch,
the handlers that take part in each under it. An `INPUT` has the value it
was read as under it (`# is`). Any other body that has no runs (a
`SIGNAL`'s, an `ON`'s, a `REGISTER`'s) is shown as written, and a `PARAM`
isn't shown, its value being in place where it's read, but for a command
runner's, under the step it runs (`# is`). Under an execute
step are what its work needs (`# needs`) and its calls, and under a step
that runs a command the programs it uses
([isolation.md § "How one is resolved"](../isolation.md#how-one-is-resolved)).
A stage another needs partway through is shown under the step that needs
it, as its runs are `in` that step's ([The run order](../formats/plan.md#the-run-order)).
With a target, the top level's statements come first, under `TOP LEVEL`,
then the stages it builds:

```text
TOP LEVEL
  INPUT edition --default=deluxe
    # is "deluxe"
STAGE download
  IF "deluxe" == "deluxe"
    ADD /Users/me/Downloads/bass-cd-1.2 Resources/game/
  ELSE
    (Not taken)
  END
  INSTALL-ICON /Users/me/beneath-a-steel-sky/assets/beneath-a-steel-sky.icns
    ADD /Users/me/beneath-a-steel-sky/assets/beneath-a-steel-sky.icns Resources/beneath-a-steel-sky.icns
  RUN node build.js
    # uses node /opt/homebrew/Cellar/node/23.1.0/bin/node, installation /opt/homebrew/Cellar/node/23.1.0
END
```

## The space it needs

A plan estimates the disk space its build will use, so a
[caller](../glossary.md#caller) can check there's room before anything runs,
rather than fail halfway through an install. It's a lower bound, with what
it couldn't count listed:

- **Counted**: what an `ADD` copies from another volume (a disc's files, by
  their sizes, which planning reads anyway to fingerprint them). What an
  archive unpacks to is counted, where its listing gives sizes (zip, 7z, tar
  and the other formats wrappa unpacks itself list them). So is a pinned
  download already in the [download cache](what-builds-keep.md#the-download-cache), when it's
  cloned onto another volume. A copy within one volume is an APFS clone,
  and costs nothing until it's changed, so it isn't counted; nor is a layer
  restored.
- **Not counted, and listed by step**: what a `RUN`, or an executable
  handler's work, writes; a download not yet in the cache, as planning
  makes no request; and a layer the build will keep, which costs what its
  step changed.
- **Where, by volume**: the tree is built on the volume the
  [layers](what-builds-keep.md#layers) are on, so restoring one is a clone; that volume
  needs what's counted above. The finished app is then put in
  [staging](../glossary.md#staging), beside its destination when it has
  one ([swift-api.md § "Staging"](../swift-api.md#staging)). It's cloned on
  the same volume, which costs nothing, or copied to another, which then
  needs the whole app, as far as it's known. That's what's counted of the stages the
  app's tree is built from (the target and those it's built `FROM`, never
  a stage only copied from), and the size of the deepest layer restored
  along them, which each layer records. Each volume is named with
  what it needs: the build's always, and staging's only when it's on another
  volume, as a clone costs nothing.
- **What's listed** is every step that writes but `ADD`: `RUN`, `START`,
  `EDIT`, and a module's or custom instruction; `STOP`, `WAIT`, `MOUNT`,
  `UNMOUNT`, `TRIGGER` and `SET` write nothing of their own. An `ADD` is
  listed only when what it writes can't be counted: a download not yet in
  the cache, or an archive whose listing gives no sizes (a disk image, a
  lone compressed file). A step that a layer already kept covers, by its
  key, is neither counted nor listed, as it's restored.

`wrappa plan` prints it last (`needs at least 2.4 GB on Macintosh HD, and
6.1 GB on Games, and what 3 steps write`); the JSON form has it as
`space`: its `volumes`, each a `volume` (its name) and `path` (where it's
mounted, as two volumes can share a name), what it's for (`build` or
`staging`) and its `at-least` in bytes, and the `unknown` steps. `lint`
plans without estimating it.
