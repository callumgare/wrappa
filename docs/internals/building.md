# The builder

For people working on wrappa: how a build runs, beneath what the
[Reference](../building/planning.md) promises. The code is the truth; this page explains why
it's built as it is.

## The build's output, drawn from its events

`wrappa build` draws its progress table from the builder's events alone. The spec for both
is [cli.md § "Progress"](../cli.md#progress) and
[swift-api.md § "The builder's events"](../swift-api.md#the-builders-events).

- **The CLI draws only what the builder's events say.** `wrappa build`'s
  table (`--reporter pretty` and `plain`) is a function of the events and
  the time alone. The CLI never reads the builder's state, the plan's Swift
  types or the `.wap` file to draw it. So a caller of the Swift API, or a
  program reading `--reporter json`, can draw the same table, and the table
  is the test of whether the events say enough.
- **The plan carries what drawing needs**: each statement's display text
  (`fmt`'s layout, comments removed) and the spans its values go in. No
  reader needs a formatter or the instructions' signatures.
- **The drawing is tested by golden files.** Each is an event stream for one
  scenario (nothing changed, a step that fails, a cancelled build, …). Each
  is drawn at each detail level, plain and coloured, narrow and ASCII,
  through the code of [`wrappa replay`](../testing.md#wrappa-replay).
- **The scenarios a test can build are built for real**, from a copy of the
  example that builds with no network (`cli/Tests/wrappaTests/RealBuilds/`),
  with a fixed clock. Each tells the story its hand-written stream does, and
  draws what its checked-in copy (`real-<scenario>`) does.
- **The hand-written streams stay beside them** as the spec's own build of
  the example. They hold what a test doesn't make: the downloads, other
  volumes and other builds' locks.

## Run keys

A statement worked out while planning, such as an `IF` or a `FOR`, has a run key, which
tells a later build whether it's unchanged. The spec is
[building/layers.md § "Statements unchanged since an earlier build"](../building/layers.md#statements-unchanged-since-an-earlier-build).

- **A statement worked out while planning has no layer key**, so it gets a
  run key. That's a hash of two things. The first is the key of the last step
  before it in its chain (its stage's base for the first). The second is the
  planned forms, in order, of every statement worked out while planning since
  that step, its own last.
- **A planned form** is the statement's display text with its run's values,
  the branch an `IF` took, a `FOR`'s rounds' values and its result.
- **Run keys are worked out beside the step keys** (`KeyWorker`, with
  `StageKeys`), and recorded in `LayerStore`.
- **A statement's `unchanged` is known when it's reported.** The builder sets
  `unchanged` and `cache-miss-reason` in its walk of statements and stages.
  The restore point `openStage` chooses decides what's restored before the
  stage starts. A deeper restore only turns a step that would run into one
  restored.
- **No extra rule says which statements change later ones.** A statement
  whose change reaches a step's key makes that step run, and the steps' keys
  carry it on.
- **Each recorded run key is a file named by its hash.** Its modification time
  is when a build last reached it. The records are pruned by that time, as the
  records that explain misses are.

## The builder's revision

A layer key holds the builder's revision
([building/layers.md § "Build layers"](../building/layers.md#build-layers)).
The revision must change with any of wrappa's code, the builder's and the
planner's included, or a fixed bug's layers would still be restored.

`Scripts/rebuild-revision` writes a hash of `Package.swift` and everything
under `Sources/` into `Sources/Wrappa/BuilderRevision.swift`, and a test fails
while it's stale. It's kept apart from the launcher's revision, so a builder
change doesn't need the launcher rebuilt. `Scripts/format` and
`Scripts/rebuild-launcher` run it.

It's one revision for all of wrappa, not one for each instruction. That's
coarser than the spec allows: any change to wrappa makes every old layer
unrestorable.
