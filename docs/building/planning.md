# Build planning

Before a build runs anything, its [target](../glossary.md#target) is worked out into a [plan](../glossary.md#plan):
the [stages](../glossary.md#stage) it needs, in the [run order](../glossary.md#run-order), which the target fixes, so whatever a
[step](../glossary.md#step) reads is the same in every build of that target
([wrappfile/states-and-signals.md § "The run order"](../wrappfile/states-and-signals.md#the-run-order)),
and the [top level](../glossary.md#top-level): run first, without a [tree](../glossary.md#tree), given a target, or as a stage
of its own without one
([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).
Planning works out everything [known when planned](../glossary.md#known-when-planned)
([execution-model.md § "When a value is known"](../execution-model.md#when-a-value-is-known)):
[custom instructions](../glossary.md#custom-instruction) expanded,
`${…}` and [expressions](../glossary.md#expression) worked out, and `IF`s decided for this build (the
Mac, and the [inputs](../glossary.md#input) it's given), except what a `LAUNCH` [block](../glossary.md#block) leaves for when the [app](../glossary.md#app) runs
([wrappfile/instructions.md § "The block form"](../wrappfile/instructions.md#the-block-form)). Every path comes out in full form, an input's path included,
and each [instruction](../glossary.md#instruction) in upper case. The files the steps read are recorded with the plan, for
[layers](../glossary.md#layer) to hash. `wrappa plan` prints one, each step with where it was written:

```text
STAGE download
  ADD /Users/me/Downloads/drift Resources/game/    # Wrappfile:7
  ADD /Users/me/drift/assets/drift.icns Resources/drift.icns    # Wrappfile:3 from Wrappfile:8
```

## The space it needs

A plan estimates the disk space its build will use, so a
[caller](../glossary.md#caller) can check there's room before anything runs,
rather than fail halfway through an install. It's a lower bound, with what
it couldn't count listed:

- **Counted**: what an `ADD` copies from another volume (a disc's files, by
  their sizes, which planning reads anyway to fingerprint them); what an
  archive unpacks to, where its listing gives sizes (zip, 7z, tar and the
  other formats wrappa unpacks itself list them); and a pinned download
  already in the [download cache](caching.md#the-download-cache), when it's
  cloned onto another volume. A copy within one volume is an APFS clone,
  and costs nothing until it's changed, so it isn't counted; nor is a layer
  restored.
- **Not counted, and listed by step**: what a `RUN`, or an executable
  handler's work, writes; a download not yet in the cache, as planning
  makes no request; and a layer the build will keep, which costs what its
  step changed.
- **Where**: the volume the build's tree and layers are on, named in the
  estimate, as that's where it's needed.

`wrappa plan` prints it last (`needs at least 2.4 GB on Macintosh HD, and
what 3 steps write`); the JSON form has it as `space`, its `at-least` in
bytes, its `volume`, and the `unknown` steps.

## The plan as JSON

`wrappa plan --format json` prints the same plan as one JSON document, versioned
(`"format": "wrappa-plan/1"`), for tools to read. It's the package's plan
value encoded, so a Swift [caller](../glossary.md#caller) and a tool reading the JSON see the same
thing.

- **Each step is structured, not a line of text**: its [keyword](../glossary.md#keyword), its [options](../glossary.md#option)
  and its [arguments](../glossary.md#argument), as planned (`${…}` substituted, paths in full), and
  where it was written.
- **What the plan [records](../glossary.md#record) is in it too**: each stage's `APP` (and so the
  app's executable, wrappa's launcher unless `APP --executable` names another) and `LAUNCH`,
  a `LAUNCH` block's steps planned as a build's are, and the app's
  entitlements, the whole set its `APP`s add up to
  ([wrappfile/instructions.md § "APP"](../wrappfile/instructions.md#app)), in
  text as in JSON.
- **Its [signals](../glossary.md#signal)**: every signal in the plan, which whoever runs the build
  can follow, each with its data's schema (the JSON form of its `FIELD`s,
  [wrappfile/types.md § "The JSON form"](../wrappfile/types.md#the-json-form)),
  for a caller to check against the shape it expects, and the [triggers](../glossary.md#trigger) that follow the run order (a `TRIGGER`
  between steps, a [state](../glossary.md#state) changing at its `SET`), with their data, in the
  order they'll be reported. A signal triggered by a [watcher](../glossary.md#watcher) that follows a
  process (a log, a file) is listed, its triggers known only as the build
  runs
  ([wrappfile/states-and-signals.md § "Its signals"](../wrappfile/states-and-signals.md#its-signals)).
- **An [executable handler](../glossary.md#executable-handler)'s steps are under its use**, and under an
  execute step its needs, calls and downloads
  ([extensions/executable-handlers.md § "When the build is planned"](../extensions/executable-handlers.md#when-the-build-is-planned)),
  in text as in JSON. An [unpacker](../glossary.md#unpacker) chosen only while building is shown as
  `decided when built`, with the unpackers that could match, newest first;
  in JSON, `"unpacker": null` and its `candidates`
  ([extensions/extension-points.md § "Which one is used"](../extensions/extension-points.md#which-one-is-used)).
  A script's interpreter found only when the build reaches its step is
  shown as `decided when built` too
  ([layers.md § "A script's interpreter"](layers.md#a-scripts-interpreter)),
  and a command a runner rewrote or runs shows which
  ([extensions/extension-points.md § "REGISTER COMMAND-RUNNER"](../extensions/extension-points.md#register-command-runner)).
- **It's the one form a plan is written in.** The [launch](../glossary.md#launch) a build records in
  the app ([app-runtime.md § "Launching"](../app-runtime.md#launching)) is
  its `LAUNCH` part in this form, so what the plan shows is what the app
  runs, and there's no second format to keep in step with it.

Not specified yet: the schema itself. It's specified before the planner is
written (Callum, 2026-11-21), at least its `launch` part, as every app
keeps its launch in this form (`launch.json`) and its launcher refuses a
format it doesn't know, so the schema is part of the app's format, not
only `wrappa plan`'s output.
