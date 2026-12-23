# Build planning

Before a build runs anything, its [target](../glossary.md#target) is worked out into a
[plan](../glossary.md#plan): what the build will do, with every value a
[step](../glossary.md#step) reads.

```sh
wrappa plan app.wap --target game                  # the plan as text
wrappa plan app.wap --target game --format json    # as JSON, for a program to read
```

- **The plan holds the [stages](../glossary.md#stage) the target needs**, in the
  [run order](../glossary.md#run-order). The target fixes that order, so whatever a
  step reads is the same in every build of that target
  ([execution-model.md § "The run order"](../execution-model.md#the-run-order)).
- **It holds the [top level](../glossary.md#top-level) too.** Given a target, the
  top level runs first, without a [tree](../glossary.md#tree). Without one, it's a
  stage of its own
  ([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).
- **Planning works out everything [known when planned](../glossary.md#known-when-planned)**
  ([execution-model.md § "When a value is known"](../execution-model.md#when-a-value-is-known)),
  except what a `LAUNCH` [block](../glossary.md#block) leaves for when the
  [app](../glossary.md#app) runs
  ([LAUNCH § "The block form"](../wrapp/instructions/launch.md#the-block-form)).
  It expands [custom instructions](../glossary.md#custom-instruction) and works
  out `${…}` and [expressions](../glossary.md#expression). It decides each `IF`
  for this build: this Mac, and the [inputs](../glossary.md#input) it's given.
- **Every path comes out in full**, an input's path included, and each
  [instruction](../glossary.md#instruction) in upper case.
- **The files the steps read are recorded with it**, for
  [layers](what-builds-keep.md#layers) to hash.

`wrappa plan` prints a plan as text ([cli/plan.md](../cli/plan.md)) or as JSON
([formats/plan.md](../formats/plan.md)).

## The space it needs

A plan estimates the disk space its build will use, so a
[caller](../glossary.md#caller) can check there's room before anything runs,
rather than fail halfway through an install. It's a lower bound, with what
it couldn't count listed. `wrappa plan` prints it last, and the plan's JSON has
it as `space` ([formats/plan.md § "Its schema"](../formats/plan.md#its-schema)):

```text
needs at least 2.4 GB on Macintosh HD, and 6.1 GB on Games, and what 3 steps write
```

- **Counted**: what an `ADD` copies from another volume (a disc's files, by
  their sizes), and what an archive unpacks to, where its listing gives sizes.
  zip, 7z, tar and the other formats wrappa unpacks itself list them. So is a
  pinned download already in the
  [download cache](what-builds-keep.md#the-download-cache), when it's
  cloned onto another volume. A copy within one volume is an APFS clone,
  and costs nothing until it's changed, so it isn't counted; nor is a layer
  restored.
- **Not counted, and listed by step**: what a `RUN`, or an executable
  handler's work, writes; and a download not yet in the cache, as planning
  makes no request. A layer the build will keep, which costs what its step
  changed, isn't counted either.
- **What's listed** is every step that writes but `ADD`: `RUN`, `START`,
  `EDIT`, and a module's or custom instruction. `STOP`, `WAIT`, `MOUNT`,
  `UNMOUNT`, `TRIGGER` and `SET` write nothing of their own. An `ADD` is
  listed only when what it writes can't be counted: one from a store, a
  download not yet in the cache, an archive whose listing gives no sizes (a
  disk image, a lone compressed file), or an archive another stage makes.
  The steps an `ON BUILD END` runs are counted and listed as any are. A step that a layer already kept covers, by its
  key, is neither counted nor listed, as it's restored.

Each volume is named with what it needs:

- **The build's, always.** The tree is built on the volume the
  [layers](what-builds-keep.md#layers) are on, so restoring one is a clone. That
  volume needs what's counted above.
- **[Staging](../glossary.md#staging)'s, only when it's on another volume.** The
  finished app is put in staging, beside its destination when it has
  one ([swift-api.md § "Staging"](../swift-api.md#staging)). On the same volume
  it's cloned, which costs nothing. Copied to another, it needs the whole app,
  as far as it's known. That's what's counted of the stages the app's tree is
  built from, and the size of the deepest layer restored along them. Those are
  the target and the stages it's built `FROM`, never a stage only copied from.

`lint` plans without estimating it.
