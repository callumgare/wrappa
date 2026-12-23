# Build planning

Before a build runs anything, its [target](../glossary.md#target) is worked out into a [plan](../glossary.md#plan).
The plan holds the [stages](../glossary.md#stage) it needs, in the [run order](../glossary.md#run-order), which the target fixes, so whatever a
[step](../glossary.md#step) reads is the same in every build of that target
([wrapp/states-and-signals.md § "The run order"](../wrapp/states-and-signals.md#the-run-order)).
It also holds the [top level](../glossary.md#top-level): run first, without a [tree](../glossary.md#tree), given a target, or as a stage
of its own without one
([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).
Planning works out everything [known when planned](../glossary.md#known-when-planned)
([execution-model.md § "When a value is known"](../execution-model.md#when-a-value-is-known)),
except what a `LAUNCH` [block](../glossary.md#block) leaves for when the [app](../glossary.md#app) runs
([wrapp/instructions.md § "The block form"](../wrapp/instructions/launch.md#the-block-form)).
It expands [custom instructions](../glossary.md#custom-instruction), works out
`${…}` and [expressions](../glossary.md#expression), and decides `IF`s for this build (the
Mac, and the [inputs](../glossary.md#input) it's given). Every path comes out in full form, an input's path included,
and each [instruction](../glossary.md#instruction) in upper case. The files the steps read are recorded with the plan, for
[layers](../glossary.md#layer) to hash. `wrappa plan` prints one, each
[statement](../glossary.md#statement) as `wrappa fmt` lays it out, its
comments left out, with each value in place where it's known: its chunks'
`display` ([Content and spans](#content-and-spans)). A branch an `IF`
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
it, as its runs are `in` that step's ([The run order](#the-run-order)).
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
  download already in the [download cache](caching.md#the-download-cache), when it's
  cloned onto another volume. A copy within one volume is an APFS clone,
  and costs nothing until it's changed, so it isn't counted; nor is a layer
  restored.
- **Not counted, and listed by step**: what a `RUN`, or an executable
  handler's work, writes; a download not yet in the cache, as planning
  makes no request; and a layer the build will keep, which costs what its
  step changed.
- **Where, by volume**: the tree is built on the volume the
  [layers](layers.md) are on, so restoring one is a clone; that volume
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

## The plan as JSON

`wrappa plan --format json` prints the same plan as one JSON document, versioned
(`"format": "wrappa-plan/1"`), for tools to read. It's the package's plan
value encoded, so a Swift [caller](../glossary.md#caller) and a tool reading the JSON see the same
thing.

- **What's written and what's run are kept apart.** `statements` holds each
  [statement](../glossary.md#statement) the build uses once, as its file
  holds it. `run-order` holds each time the build reaches one, in the
  [run order](../glossary.md#run-order), with what planning worked out for it
  there. The builder's events name a run by its id, so a reader looks up
  what they're about in the plan
  ([swift-api.md § "The builder's events"](../swift-api.md#the-builders-events)).
- **A statement is its text, as written and as shown**: its literal text,
  where it's written, and its `display`, `fmt`'s layout of it with comments
  removed, so no reader needs a formatter or the instructions' signatures to
  show it. Where values go in `display` is marked, and each run has the
  values that go there ([Content and spans](#content-and-spans)).
- **A download's [mirrors](../glossary.md#mirror) are listed with it**, in
  the order they're tried: an `ADD`'s `--mirror`s among its options, a
  `fetch` mount's `mirror`s among its settings
  ([wrapp/instructions.md § "ADD"](../wrapp/instructions/add.md)),
  in text as in JSON. They're not in its layer key, as its checksum is.
- **What the plan [records](../glossary.md#record) is in it too**, in text as in JSON: each stage's `APP` (and so the
  app's executable, wrappa's launcher unless `APP --executable` names another) and `LAUNCH`,
  a `LAUNCH` block's steps planned as a build's are. So are the app's
  entitlements, the whole set its `APP`s add up to
  ([wrapp/instructions.md § "APP"](../wrapp/instructions/app.md)).
- **Its [signals](../glossary.md#signal)**: every signal in the plan, which whoever runs the build
  can follow, each with its data's schema (the JSON form of its `FIELD`s,
  [wrapp/types.md § "The JSON form"](../wrapp/types.md#the-json-form)),
  for a caller to check against the shape it expects. Each signal also has the [triggers](../glossary.md#trigger) that follow the run order (a `TRIGGER`
  between steps, a [state](../glossary.md#state) changing at its `SET`), with their data, in the
  order they'll be reported among themselves; moments can come between
  them. A signal triggered by a [watcher](../glossary.md#watcher) that follows a
  process (a log, a file) is listed, its triggers known only as the build
  runs, as are a `QUIET`'s and the signals a code instruction's `describe`
  declares, with the schema it gave
  ([wrapp/states-and-signals.md § "Its signals"](../wrapp/states-and-signals.md#its-signals)).
- **An [executable handler](../glossary.md#executable-handler)'s statements are under its use**: in `statements`, each
  with the use it came from, and in `run-order`, `in` the use's run. An
  execute step has its needs, calls and downloads on its run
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
  its `launch` part, so what the plan shows is what the app runs, and
  there's no second format to keep in step with it.

### Its schema

The document's top level, every field always present (`null` or empty where
there's nothing):

```json
{
  "format": "wrappa-plan/1",
  "wrappa": "<the version of wrappa that planned it>",
  "target": "game",
  "app": {
    "id": "com.example.beneath-a-steel-sky", "name": "Beneath a Steel Sky", "icon": "Resources/beneath-a-steel-sky.icns",
    "executable": { "launcher": "<revision>" },
    "entitlements": ["com.apple.security.cs.allow-unsigned-executable-memory"]
  },
  "inputs": { "disc-1": "/Users/me/Beneath a Steel Sky/disc-1" },
  "stores": [ { "names": ["saves"], "key": "com.example.beneath-a-steel-sky.saves", "retention": "keep", "shared-by": "app-bundle-id", "lock": { "key": "com.example.beneath-a-steel-sky.saves", "shared-by": "app-bundle-id" }, "launch": true } ],
  "signals": [ { "name": "progress", "schema": { "type": "object", "properties": {} }, "triggers": [] } ],
  "files": { "app.wap": [ 1 ] },
  "statements": [ { "id": 1, "instruction": "STAGE", "content": [] } ],
  "run-order": [ { "run": 1, "statement": 1, "stage": "game", "from": null } ],
  "build-end": [],
  "space": { "volumes": [ { "volume": "Macintosh HD", "path": "/", "for": "build", "at-least": 2400000000 } ], "unknown": [ { "run": 4, "stage": "game", "keyword": "RUN" } ] },
  "launch": { "statements": [], "states": {}, "signals": [] },
  "warnings": [ { "check": "any-path-allowed", "message": "any path outside the app may be read: paths aren't being checked", "at": null, "statement": null } ]
}
```

- **`format`** is `wrappa-plan/<major>`. Within one major, a later wrappa
  only adds fields, and a reader ignores fields it doesn't know; anything
  else is a new major. The launcher refuses a launch of a major it doesn't
  know, naming it, as a launch read wrongly could do anything.
- **`target`** is the stage built, named as its `STAGE`'s run names it
  (`stage`), or `null` for the default build.
- **`app.executable`** is `{"launcher": "<revision>"}`, wrappa's launcher of
  that revision, or `{"program": "MacOS/…"}` for `APP --executable`.
  **`app.entitlements`** is a set, written sorted. **`app.id`** is `null`
  when nothing gives one, which a plan shows and a build fails on.
- **`inputs`** are those the target read, each with the value it was
  read as: given, or its default; of its kind (`--input port=8123` for a
  `number` input is `8123`); a `host-relative-path` in full.
- **`stores`** are those the build or the launch use, and those
  [`APP --store`](../wrapp/instructions/app.md) names, each once. Each has
  the `names` it's declared under, with their namespaces as a launch's
  `{"read": "store.…"}` names them (`platform::sign-in`). It has its
  [store key](../glossary.md#store-key), lower-cased, as worked out when
  planned, its retention, and its sharing (`app-bundle-id` or `key`). It
  has its lock, as the lock's `key` and `shared-by` (`null` without one), as
  the launch needs them to make, check and lock. Its **`launch`** is `true`
  when the launch reads the store (a `${store.…}`, a `store://` path, or a
  handler's `stores` need, in the launch), and `false` for one only the
  build uses or only `APP --store` names. The launcher makes, checks and
  locks only those with `launch: true`
  ([wrapp/stores.md § "At launch"](../wrapp/stores.md#at-launch)).
  They're in the order each was
  first declared along the run order, and an entry's `names` are sorted.
  - **A read finds its store by name**: `{"read": "store.<name>"}` finds
    the entry whose `names` hold `<name>`, and
    `{"read": "<modules>::store.<name>"}` (`platform::store.sign-in`) the
    one whose `names` hold `<modules>::<name>` (`platform::sign-in`). A
    `store://<store>/…` path's store is named the same way, and so is the
    name `WrappaRuntime`'s `StoreLocation(app:named:)` takes
    ([swift-api.md § "WrappaRuntime"](../swift-api.md#wrapparuntime)).
- **`signals`** are in the
  order each was first declared along the run order, each its `name`, its
  `schema` and its `triggers`; an `ON`'s watcher written in place is
  unnamed, and isn't among them. A signal's `schema` is
  `{"type": "object", "properties": {…}, "required": […]}`: each field of
  its data in the JSON form, its `FIELD`s' and its watcher's own
  ([wrapp/states-and-signals.md § "A trigger's data"](../wrapp/states-and-signals.md#a-triggers-data)),
  and in `required`, in the order they're declared, the `FIELD`s with no
  `--default`. A signal's `triggers`
  are those that follow the run order, in order, each
  `{"data": {…}, "after-step": <id>, "at": <at>}`. Its `data` is its data,
  and its `after-step` the `run` of the last step the build starts before
  it's reported (`null` before the first), a `TRIGGER` not being one
  ([swift-api.md § "The builder's events"](../swift-api.md#the-builders-events)).
  Its `at` is where the `TRIGGER` that makes it is written (in an `ON`'s
  body, the body's line), as a [node's](#a-launchs-nodes) `at` is, with
  `via`. A signal whose triggers are known only as the
  build runs (a watcher's, a code instruction's) has `"triggers": null`;
  a `MANUAL TRIGGER` signal has a list, empty if only `ON`s hearing
  moments trigger it.
- **`files`**, **`statements`** and **`run-order`** are below
  ([Statements](#statements), [The run order](#the-run-order)).
- **A field that doesn't apply is absent**, never `null`, except where
  `null` is a value meaning none: `branch-taken`, an entry of `values`,
  `after-step` and `from`, and the top level's fields above.
- **The top level's [`FROM`](../wrapp/instructions/from.md)**, in the
  default build, is a run of its own, just after the runs of the stage it
  names, with `from` as a `STAGE`'s run has it
  ([The run order](#the-run-order)). In text, a folder it names is shown in
  full, as one a `STAGE`'s `FROM` names is. That stage runs where the `FROM` is reached: after the
  declarations above it (a `USE` that imports the stage, an `APP`), and
  before the top level's first step. With a target, the
  top level runs without a tree, so its `FROM` and its steps have no runs
  ([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).
- **`build-end`** is the target's
  [`ON BUILD END`](../wrapp/instructions/on.md#on-build-end) steps' runs, in the
  order they'll run (last-registered first), each as a run in `run-order`
  is, their ids carrying on from its last; `[]` with none. An end step's
  run has `stage`, the stage whose `ON BUILD END` registered it (`null` for
  the top level's). In text, they're under `BUILD END`, after the last
  stage.
- **`space`** is as [The space it needs](#the-space-it-needs) says. Each of
  its `unknown` steps is `{"run", "stage", "keyword"}`: the step's run, its
  stage's name (`null` for the default build's), and its instruction's
  keyword.
- **`warnings`** are the plan's, each `{"check", "message", "at",
  "statement"}`: the id of the check that found it
  ([check-ids.md](../check-ids.md)), what it says, where it's written
  (`null` for one that's about no statement, such as `--allow-path='*'`
  allowing any path), and that statement's id (`null` likewise).
- **`launch`** is what the app runs when it's opened, the `LAUNCH` the
  target reached: `{"program": {"path": "MacOS/tool", "arguments": [ <value>, … ]}}`
  for one program, its arguments tagged values, as everything in a launch
  is (below); `{"statements": [ <node>, … ], "states": {"<name>": <value>, …}, "signals": [ <node>, … ]}`
  for a block, its statements [nodes](#a-launchs-nodes); or `null` for
  an app with `APP --executable`, which records none.
  - **One program's path is known when planned**, a path in the app or an
    absolute one, never an expression: a path worked out when the app is
    opened (one reading `${platform.…}`) fails the plan
    (`known-when-reached`), as a launch that works its program out is a
    block. **Its arguments** are known when planned too, but for those that
    read `${platform.…}`, which is the Mac the app is opened on, and are
    recorded as expressions. A state, in either, is read at its value at
    the build's end, recorded as a `{"value": …}`
    ([wrapp/states-and-signals.md § "Known when planning"](../wrapp/states-and-signals.md#known-when-planning)).
  - **A block's `states`** hold each state the target has at the build's
    end, with its value there, which the launch starts from.
  - **A block's `signals`** are the `SIGNAL`s declared outside the launch
    that it names (in an `ON SIGNAL`, a `--monitor-process` and the like,
    or a `TRIGGER`): a top-level one, a stage's, or a module's. Each is a
    planned `SIGNAL` node, its `PARAM`s, `ON` line and `FIELD`s in its
    `body`, in that order (below), so the
    launch can watch it without reading the `.wap` file. They're in the
    order each was first named in the launch; `[]` with none. Each is the
    launch's own: one with no parameters is armed afresh as the launch
    starts, and nothing the build triggered reaches it
    ([wrapp/states-and-signals.md § "Where `ON` can be written"](../wrapp/states-and-signals.md#where-on-can-be-written)). Every app keeps it as
  `Contents/Resources/wrappa/launch.json`: `{"format": "wrappa-plan/1",
  "launch": …, "stores": [ … ], "app": { … }}`, the parts of the plan the
  launcher reads. An app with `APP --executable` has one too, with
  `"launch": null`, so its program can find its stores by name: those the
  build uses and those `APP --store` names, and no others
  ([app-runtime.md § "Another executable"](../app-runtime.md#another-executable)).

#### Statements

`statements` lists every statement of every file the build reads, once
each, as the files hold them, whether the build reaches it or not: the
built `.wap` file's, its modules', and those a handler answers with. So
every body is whole; `run-order` holds only what's reached. **`files`**
maps each file, as a chunk's `at` names it, to the ids of its top-level
statements, in order. Each statement is:

```json
{ "id": 27,
  "instruction": "IF",
  "content": [ "<chunk>", "<chunk>", "<chunk>", "<chunk>" ],
  "bodies": [ [24], [25], [26], null ] }
```

- **`id`** is the statement's number in this plan, from 1, unique within
  it, the statements in a block's body numbered before the block. A
  module's statements are numbered right after the `USE` that first
  imports it, and those a handler answered with after every file's. A run,
  a warning and an event's error refer to a statement by it.
- **`instruction`** is wrappa's own by its keyword, in upper case
  (`"RUN"`), or a registered one as `{"keyword": "FONTS::INSTALL-FONTS",
  "registered-by": <id>}`: its keyword as this statement's file names it,
  a module's with its namespace, and the id of the `REGISTER INSTRUCTION`
  that registered it.
- **`content`** is its text, in [chunks](#content-and-spans): one for a
  statement that isn't a [block](../glossary.md#block). A block has one for
  its first line, then one for each `ELSE IF` and `ELSE`, and one for its
  `END`.
- **`bodies`** lines up with `content`. For each chunk, it's the ids of the
  statements in the body after that chunk, in order, or `null` where no
  body follows (an `END`'s). It's absent for a statement that isn't a
  block. **Every body is there, run or not**: a branch not taken, a
  `LAUNCH`'s, an `ON`'s, a `SIGNAL`'s and a `REGISTER`'s. A `STAGE` is a
  block statement, its steps its body.
- **`registers`** is on a `REGISTER INSTRUCTION`: the `keyword` it
  registers, as the file that uses it names it, and the `context` it's
  used in: `"stage"` or `"launch"`. It's `"any"` for one either takes: a
  body with nothing only one of them takes, or a code instruction whose
  signature's `used-in` holds both. It has its `signature`: its arguments'
  and options' names and
  schemas, and whether it takes a `block`. A code instruction's has its
  `handler` too, the program's path as the `REGISTER` names it.
- **`origin`** is on a statement no file holds, in place of each chunk's
  `at`: one a handler answered with while the build was planned (a code
  instruction's). It's `{"use": <id>, "handler": "<path>"}`, the id of the
  use it came from and the handler's path as registered. Each run of the
  use has the statements its answer gave, so a use in a `FOR`'s body has
  statements for each round, where they differ. Two alike in one answer
  are two statements, as two alike in a file are.
- **An execute step** is a statement with `origin` and `"execute": true`,
  its `instruction` the use's. Its one chunk has only `display`: the
  handler's name for it and its label, as the plan's text writes it
  (`install-fonts: rewrite font table`). What it does is on its run
  ([A step's run](#a-steps-run)).

#### Content and spans

A chunk is a piece of a statement's text:

```json
{ "text": "RUN patch -d Resources/bass-cd-1.2 -p1 \\\n        -i ../patches/${const.patch}.diff",
  "at": { "file": "app.wap", "line": 46, "column": 5 },
  "display": "RUN patch -d Resources/bass-cd-1.2 -p1 \\\n    -i ../patches/${const.patch}.diff",
  "spans": [ { "start": 59, "end": 73, "kind": "expression" } ] }
```

- **`text`** is the literal text, comments and continuation lines kept, as
  the file has it from the chunk's first character.
- **`at`** is where it's written: its `file`, the `.wap` file's path from
  the folder of the `.wap` file the build was given (`app.wap`,
  `modules/fonts.wap`), and its `line` and `column`, counted from 1, the
  column in Unicode scalars
  ([wrapp/syntax.md § "Places in a file"](../wrapp/syntax.md#places-in-a-file)).
  A statement with `origin` has none.
- **`display`** is `fmt`'s layout of the chunk, comments removed: its
  first line at no indent, continuation lines as `fmt` indents them
  ([cli.md § "The style"](../cli.md#the-style)). A registered
  instruction's is laid out by its signature. It's what a reader shows for
  the statement.
- **`spans`** are where values go in `display`, in order of `start`, a
  span before one inside it: `{"start", "end", "kind"}`. `start` and
  `end` are offsets in `display`, in Unicode scalars, `end` exclusive.
  `kind` is `expression` for a `${…}` and `path` for a path the statement
  reads or writes, whose value is the path in full: an argument or option
  its instruction's signature says is a path, and nothing else. A quoted
  word's `path`
  span includes its quotes. Spans may nest: a path with a `${…}` in it is
  a `path` span with an `expression` span inside it, and a path that's one
  `${…}` is a `path` span with an `expression` span of the same extent. A
  raw command's words aren't paths, so a `RUN`'s are spanned only where
  they're `${…}`. A chunk with no values has none.

#### The run order

`run-order` is each run of a statement the build reaches, in the order it
reaches them, as one flat list:

```json
{ "run": 22, "statement": 31, "in": 20, "round": 0, "values": ["subtitles"] }
```

- **`run`** is the run's id, numbered from 1 in the run order. Ids are per
  run, not per statement: a statement in a `FOR`'s body runs once a round,
  with values of its own. **`statement`** is its statement's id.
- **Nesting is by `in` alone**: the run of the block it's in, absent at
  the top level. That's a `STAGE`, the `IF` whose branch it's in, a `FOR`,
  a `LAYER-HINT`, or a custom or code instruction's use. A `USE` holds the
  runs of its module's statements the build reaches on its first use. A
  stage another needs partway through (`ADD stage://builder/…`) runs `in`
  the step that needs it, the step's run numbered before the stage's, and
  a `SIGNAL`'s `PARAM`s `in` the step that
  arms it. A reader never works nesting out from the order.
- **`round`** is on a run directly in a `FOR`: the index of its round,
  from 0.
- **`stage`** is on a `STAGE`'s run: the stage's name in the run order,
  as its `STAGE` declares it, a module's through the module's name as the
  target's `.wap` file calls it (`engine::base`). A module imported through several chains of
  `USE`s has a name through each (`wine::engine::base`, `engine::base`),
  any of which `--target` takes. It's shown by the shortest, the first in
  order among those as short. **`from`** is always beside it, and on the
  top level's `FROM`'s run:
  `{"stage": "<name>"}`, `{"folder": "<absolute path>"}`, a link followed
  to the folder it leads to, or `null`.
- **`branch-taken`** is on an `IF`'s run: the index in `content` of the
  chunk whose body ran, or `null` when no branch was taken.
- **`rounds`** is on a `FOR`'s run: the value of its name in each round,
  in order; `[]` for an empty list.
- **`values`** and **`result`** are below ([Values](#values)).

**What's in it.** A stage's runs follow its `STAGE`'s run, `in` it, in
the order its steps run; a stage it's built `FROM` is run before it. With
a target, the top level's statements that have an effect come first, and
then the target's stages. A top-level step is left out, as there's no
tree for it; an `IF` or `FOR` there is reached all the same, as what it
reads is worked out, with runs only for what's in it that isn't a step
([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).
Without a target, the top level is the default build's stage, its runs at
the top level, with no `STAGE` run. Every statement the run order reaches
has a run: the steps the build runs and those worked out while planning
alike, what it records (`APP`, `LAUNCH`), its declarations (`INPUT`,
`CONST`, `STATE`, `SET`, `STORE`, `LOCK`, `SIGNAL`, `USE`, `REGISTER`), a
`TRIGGER`, an `ON`.

- **An `IF`'s taken branch** has runs, `in` the `IF`'s; a branch not taken
  has none. **A `FOR`'s body** has runs for each round.
- **A definition's body has no runs of its own**: a `SIGNAL`'s, a
  `REGISTER`'s, a `LAUNCH`'s. An `ON` is reached, as it starts listening
  there, and its body has no runs: what it does is trigger signals, which
  the builder's `signal-triggered` event reports with what caused it. A
  handler block's statements (an unpacker's, a path scheme's, an
  editor's, a command runner's, a mount type's) are part of the step they
  take part in, listed under its `handled-by`, with no runs either.
- **A `PARAM` runs where it's given its value**, with that value as its
  `result`, as an `INPUT` does. The built file's own come first, each with
  its default. A custom instruction's run `in` each use, before its body's
  statements. A module's run `in` its first `USE`, as all its statements
  the build reaches then do, with the value the `USE` gives or its
  default. A `SIGNAL`'s run `in` each step that arms
  it, first, its `result` the handle's name, or `null` for a `RUN`'s own
  process. A `PARAM` given no value has its default.
- **A custom instruction's use** is a run, its body's statements runs `in`
  it. So is **a code instruction's use**, its statements' runs `in` it,
  an execute step's included.
- **Downloads made while planning** (a module, a handler, an archive read
  to match its unpacker) are no run's.
- A step's `alive` lists what's alive as it starts, not its own
  `RUN --mount`, which is the step's ([A step's run](#a-steps-run)).

#### Values

- **`values`** are one for each of the statement's spans, in the order
  of its chunks and each chunk's spans, each a JSON value. An
  `expression` span's is what the `${…}` came to, of its own kind, `null`
  included. A `path` span's is the path in full, as every path in a plan
  is, but for a path on the Mac a core module's file gives relative to
  itself, which is in no folder of the Mac's: that one is as written
  (`./Handlers/`), as its use's `handler` names it. On an `IF`'s run, a
  span in a chunk after `branch-taken` wasn't worked out, and its value
  is `null`; with no branch taken, every condition was. A run of a statement with no spans has no `values`.
- **`result`** is what a declaration or `SET` came to: an `INPUT`'s
  value, a `CONST`'s, a `STATE`'s or a `SET`'s, a `PARAM`'s. It's absent
  where it doesn't apply.

#### A step's run

A run of a step, or of a `MOUNT`, also has what planning found for it, every value
known:

- **`key`**: its [layer](../glossary.md#layer) key, in hex, or `null`
  when it's worked out when built
  ([layers.md § "What a source adds to a key"](layers.md#what-a-source-adds-to-a-key));
- **`programs`**: each program it uses outside macOS
  ([isolation.md § "Programs a step uses"](../isolation.md#programs-a-step-uses)),
  `{"name", "path", "interpreter", "installation"}`. That's its name as
  written, its real path (a path in the app, for one in the tree), its
  interpreter (a program in the same shape, `"decided when built"`, or
  `null` for none) and the installation allowed with it (`null` for
  none);
- **`search-path`**: its `PATH`, a list of folders
  ([isolation.md § "The search path"](../isolation.md#the-search-path));
- **`alive`**: what's alive beside it, newest first, each
  `{"process": <its AS name, or null>, "run": <id>}` or
  `{"mount": <its AS name, or null>, "run": <id>}`, `run` the run that
  started or mounted it
  ([wrapp/processes-and-mounts.md § "Known when planning"](../wrapp/processes-and-mounts.md#known-when-planning));
- **`unpacker`**, for a step that unpacks: which unpacker does, as the
  text form names it (`"zstd:2"`), `"wrappa"` for wrappa's own, or `null`
  with its `candidates` when it's decided when built. With several
  `--unpack`s, it names the last level a registered unpacker unpacks, or
  `"wrappa"` when none does
  ([extensions/extension-points.md § "Which one is used"](../extensions/extension-points.md#which-one-is-used));
- **`handled-by`**, for a step a handler takes part in
  ([Handlers a step uses](#handlers-a-step-uses));
- **`work`**, for an execute step: what it does, below.

**A code instruction's use** has, on its run, `handler`: its implementation.
A core module's is `{"core": "wine", "path": "./Handlers/", "revision": "…"}`
(its module, the folder it registers its handlers at, and wrappa's
revision of that folder), compiled into the launcher, which checks the
revision. A third party's is `{"program": "Resources/wrappa/handlers/<sha256>/…",
"sha256": "…"}`, copied into the app once by its hash. The same naming is
used in a layer's key. Its statements, as its `describe` answered them, are
in `statements` with `origin`, their runs `in` the use's
([extensions/executable-handlers.md § "When the build is planned"](../extensions/executable-handlers.md#when-the-build-is-planned)):

- **an instruction statement** is a statement, as if written there, its
  run a step's as any is;
- **an execute step's `work`** is `{"input": <its input>, "label": <text or
  null>, "needs": {…}, "calls": [ <node>, … ], "process": <bool>,
  "ready": <bool>, "stop": <its input or null>, "name": <the name its
  instruction was registered under>, "declared": [ {"instruction",
  "options", "arguments", "nodes"}, … ], "signals": { <the handler's name>:
  {"name", "schema"}, … }}`: its needs as declared
  ([extensions/extension-protocol.md § "What it needs"](../extensions/extension-protocol.md#what-it-needs)),
  and its calls each a [node](#a-launchs-nodes), fully planned. `declared` is each call as
  its `describe` declared it, which the handler's `call` is compared with,
  and `nodes` how many of `calls`' nodes it was planned into (one, or a
  custom instruction's several). Its `signals` is the signals its use
  declared, by the handler's names, each as the plan names it and its
  data's schema, which its `trigger`s are checked against
  ([extensions/extension-protocol.md § "The handler's requests"](../extensions/extension-protocol.md#the-handlers-requests)).

#### Handlers a step uses

**A step a handler takes part in has `handled-by`**, on its run in a build
and on its node in a launch: the registered handlers that do part of it,
besides its own instruction, each
`{"point": "unpacker" | "path-scheme" | "command-runner" | "editor" |
"mount-type", "by": "zstd:2", "handler": <its implementation, as above,
or null for a block>, "statements": [ <node>, … ]}`. Its `by` is
named as the text form names a registration
([extensions/extension-points.md § "Which one is used"](../extensions/extension-points.md#which-one-is-used)).
Its `statements` are those its `describe` answered, or its block holds,
part of this step; a command runner's block's, in a build its `PARAM`s
first, each with the value the `RUN` gave it as its `result`. A mount
type's has `place` and `remove` in place of `statements`, on the `RUN` whose
`--mount` it is, or on the `MOUNT`, its `remove` too (an `UNMOUNT` has
none). It also has `writes`, `replaces-target`, `name`
(the type's, as registered), `as` (a `MOUNT`'s name), `target` (its
`target` setting, when known when planned) and, in a launch,
`target-reached` (that setting's expression, when it's known only when
reached, for the launcher to check it's outside the app). An unpacker decided
when built has no entry, as the plan can't know its steps: `"unpacker":
null` and `candidates` say which could. Its `key` is known all the same,
as a step's key holds the unpackers that could unpack it, not which one
does ([building/layers.md § "Build layers"](layers.md#build-layers)).
Once it's in the download cache, a plan reads it and decides. A step no registered handler takes part in has none.

A path scheme's entry is only for a download it makes, and has `url`,
the path it downloads, and its program's `needs`, or, for a block,
`destination`, where its steps write the file. An unpacker's has
`source`, where the archive is put for it, `destination`, where it
unpacks to, `level`, which `--unpack` it unpacks from 0, and
`into-destination`, whether that's the step's own destination (the last,
whole) or a temporary folder; a `fetch` mount's has the mount's `url`
too. A path in the step's temporary folder, known only when it runs, is
written `/<step-temp>/…`. wrappa's own `https` and unpacking have no
entry.

**A `RUN` or `START` whose command a runner rewrote** has
`"rewritten-by": ["python:3", …]`, the runners that rewrote it in order,
named as `by` is, and `command`, its command as rewritten, a raw command
as a node's is (below). In a build they're on its run; in a launch, its
node keeps its node form with the command as rewritten.

#### An example

A build of the examples gallery's Beneath a Steel Sky, with a fonts module,
a code instruction (`VERIFY`), and signals added to show them, built with
`--target game`. Its `app.wap`:

```wrapp
INPUT edition --default=cd   # "cd" or "floppy"
INPUT patches --kind=list --of=text --default=["subtitles", "music-fix", "widescreen"]
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky
STORE saves --key=com.example.beneath-a-steel-sky.saves
SIGNAL patched
  ON MANUAL TRIGGER
  FIELD patch --kind=text
END
SIGNAL announced
  ON MANUAL TRIGGER
  FIELD patch --kind=text
END
LAUNCH
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 \
      --savepath=${store.saves} --auto-detect
END
USE ./modules/fonts.wap
REGISTER INSTRUCTION verify handlers/verify

STAGE scummvm
  CONST scummvm-version = "2026.4.0"
  CONST scummvm-checksum = "sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598"
  ADD --checksum=${const.scummvm-checksum} \
      --unpack=ScummVM.app \
      https://downloads.scummvm.org/frs/scummvm/${const.scummvm-version}/scummvm-${const.scummvm-version}-macosx.dmg \
      Resources/ScummVM.app
END

STAGE game FROM scummvm
  ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \
      --unpack \
      "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
      Resources/
  IF ${input.edition} == "floppy"
    ADD icon-floppy.icns Resources/icon.icns
  ELSE IF ${input.edition} == "cd"
    ADD icon.icns Resources/icon.icns
  ELSE
    ADD icon-other.icns Resources/icon.icns
  END
  ON SIGNAL patched
    TRIGGER announced --patch=${signal.patched.patch}
  END
  FOR patch IN ${input.patches}
    ADD patches/${const.patch}.diff Resources/patches/
    RUN patch -d Resources/bass-cd-1.2 -p1 \
        -i ../patches/${const.patch}.diff
    TRIGGER patched --patch=${const.patch}
  END
  FONTS::INSTALL-FONTS fonts/
  VERIFY Resources/bass-cd-1.2
END
```

Its `modules/fonts.wap`:

```wrapp
# Fonts for the game.

REGISTER INSTRUCTION install-fonts
  PARAM source --kind=host-relative-path
  ADD ${param.source} Resources/fonts/
  RUN fc-cache Resources/fonts
END
```

`VERIFY`'s handler answers with one statement, `RUN ./verify.sh
Resources/bass-cd-1.2`, which is statement 37 below. The game's zip is in
the download cache and ScummVM's disk image isn't, so `space` counts what
the zip unpacks to and lists the disk image's `ADD`. The plan, as
`wrappa plan --format json` prints it, leaves out here each step's own
fields ([A step's run](#a-steps-run)):

<details>
<summary>The whole plan</summary>

```json
{
  "format": "wrappa-plan/1",
  "wrappa": "0.4.0",
  "target": "game",
  "app": {
    "id": "com.example.beneath-a-steel-sky",
    "name": "Beneath a Steel Sky",
    "icon": null,
    "executable": {"launcher": "3f9ac21e"},
    "entitlements": []
  },
  "inputs": {"edition": "cd", "patches": ["subtitles", "music-fix", "widescreen"]},
  "stores": [
    {
      "names": ["saves"],
      "key": "com.example.beneath-a-steel-sky.saves",
      "retention": "keep",
      "shared-by": "app-bundle-id",
      "lock": null,
      "launch": true
    }
  ],
  "signals": [
    {
      "name": "patched",
      "schema": {"type": "object", "properties": {"patch": {"type": "string"}}, "required": ["patch"]},
      "triggers": [
        {
          "data": {"patch": "subtitles"},
          "after-step": 22,
          "at": {"file": "app.wap", "line": 48, "column": 5, "via": []}
        },
        {
          "data": {"patch": "music-fix"},
          "after-step": 25,
          "at": {"file": "app.wap", "line": 48, "column": 5, "via": []}
        },
        {
          "data": {"patch": "widescreen"},
          "after-step": 28,
          "at": {"file": "app.wap", "line": 48, "column": 5, "via": []}
        }
      ]
    },
    {
      "name": "announced",
      "schema": {"type": "object", "properties": {"patch": {"type": "string"}}, "required": ["patch"]},
      "triggers": [
        {
          "data": {"patch": "subtitles"},
          "after-step": 22,
          "at": {"file": "app.wap", "line": 42, "column": 5, "via": []}
        },
        {
          "data": {"patch": "music-fix"},
          "after-step": 25,
          "at": {"file": "app.wap", "line": 42, "column": 5, "via": []}
        },
        {
          "data": {"patch": "widescreen"},
          "after-step": 28,
          "at": {"file": "app.wap", "line": 42, "column": 5, "via": []}
        }
      ]
    }
  ],
  "files": {"app.wap": [1, 2, 3, 4, 7, 10, 12, 13, 18, 22, 36], "modules/fonts.wap": [17]},
  "statements": [
    {
      "id": 1,
      "instruction": "INPUT",
      "content": [
        {
          "text": "INPUT edition --default=cd   # \"cd\" or \"floppy\"",
          "at": {"file": "app.wap", "line": 1, "column": 1},
          "display": "INPUT edition --default=cd"
        }
      ]
    },
    {
      "id": 2,
      "instruction": "INPUT",
      "content": [
        {
          "text": "INPUT patches --kind=list --of=text --default=[\"subtitles\", \"music-fix\", \"widescreen\"]",
          "at": {"file": "app.wap", "line": 2, "column": 1},
          "display": "INPUT patches --kind=list --of=text --default=[\"subtitles\", \"music-fix\", \"widescreen\"]"
        }
      ]
    },
    {
      "id": 3,
      "instruction": "APP",
      "content": [
        {
          "text": "APP --name=\"Beneath a Steel Sky\" --default-id=com.example.beneath-a-steel-sky",
          "at": {"file": "app.wap", "line": 3, "column": 1},
          "display": "APP --name=\"Beneath a Steel Sky\" --default-id=com.example.beneath-a-steel-sky"
        }
      ]
    },
    {
      "id": 4,
      "instruction": "STORE",
      "content": [
        {
          "text": "STORE saves --key=com.example.beneath-a-steel-sky.saves",
          "at": {"file": "app.wap", "line": 4, "column": 1},
          "display": "STORE saves --key=com.example.beneath-a-steel-sky.saves"
        }
      ]
    },
    {
      "id": 5,
      "instruction": "ON",
      "content": [
        {
          "text": "ON MANUAL TRIGGER",
          "at": {"file": "app.wap", "line": 6, "column": 3},
          "display": "ON MANUAL TRIGGER"
        }
      ]
    },
    {
      "id": 6,
      "instruction": "FIELD",
      "content": [
        {
          "text": "FIELD patch --kind=text",
          "at": {"file": "app.wap", "line": 7, "column": 3},
          "display": "FIELD patch --kind=text"
        }
      ]
    },
    {
      "id": 7,
      "instruction": "SIGNAL",
      "content": [
        {
          "text": "SIGNAL patched",
          "at": {"file": "app.wap", "line": 5, "column": 1},
          "display": "SIGNAL patched"
        },
        {"text": "END", "at": {"file": "app.wap", "line": 8, "column": 1}, "display": "END"}
      ],
      "bodies": [[5, 6], null]
    },
    {
      "id": 8,
      "instruction": "ON",
      "content": [
        {
          "text": "ON MANUAL TRIGGER",
          "at": {"file": "app.wap", "line": 10, "column": 3},
          "display": "ON MANUAL TRIGGER"
        }
      ]
    },
    {
      "id": 9,
      "instruction": "FIELD",
      "content": [
        {
          "text": "FIELD patch --kind=text",
          "at": {"file": "app.wap", "line": 11, "column": 3},
          "display": "FIELD patch --kind=text"
        }
      ]
    },
    {
      "id": 10,
      "instruction": "SIGNAL",
      "content": [
        {
          "text": "SIGNAL announced",
          "at": {"file": "app.wap", "line": 9, "column": 1},
          "display": "SIGNAL announced"
        },
        {"text": "END", "at": {"file": "app.wap", "line": 12, "column": 1}, "display": "END"}
      ],
      "bodies": [[8, 9], null]
    },
    {
      "id": 11,
      "instruction": "RUN",
      "content": [
        {
          "text": "RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 \\\n      --savepath=${store.saves} --auto-detect",
          "at": {"file": "app.wap", "line": 14, "column": 3},
          "display": "RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 \\\n    --savepath=${store.saves} --auto-detect",
          "spans": [{"start": 95, "end": 109, "kind": "expression"}]
        }
      ]
    },
    {
      "id": 12,
      "instruction": "LAUNCH",
      "content": [
        {
          "text": "LAUNCH",
          "at": {"file": "app.wap", "line": 13, "column": 1},
          "display": "LAUNCH"
        },
        {"text": "END", "at": {"file": "app.wap", "line": 16, "column": 1}, "display": "END"}
      ],
      "bodies": [[11], null]
    },
    {
      "id": 13,
      "instruction": "USE",
      "content": [
        {
          "text": "USE ./modules/fonts.wap",
          "at": {"file": "app.wap", "line": 17, "column": 1},
          "display": "USE ./modules/fonts.wap",
          "spans": [{"start": 4, "end": 23, "kind": "path"}]
        }
      ]
    },
    {
      "id": 14,
      "instruction": "PARAM",
      "content": [
        {
          "text": "PARAM source --kind=host-relative-path",
          "at": {"file": "modules/fonts.wap", "line": 4, "column": 3},
          "display": "PARAM source --kind=host-relative-path"
        }
      ]
    },
    {
      "id": 15,
      "instruction": "ADD",
      "content": [
        {
          "text": "ADD ${param.source} Resources/fonts/",
          "at": {"file": "modules/fonts.wap", "line": 5, "column": 3},
          "display": "ADD ${param.source} Resources/fonts/",
          "spans": [
            {"start": 4, "end": 19, "kind": "path"},
            {"start": 4, "end": 19, "kind": "expression"},
            {"start": 20, "end": 36, "kind": "path"}
          ]
        }
      ]
    },
    {
      "id": 16,
      "instruction": "RUN",
      "content": [
        {
          "text": "RUN fc-cache Resources/fonts",
          "at": {"file": "modules/fonts.wap", "line": 6, "column": 3},
          "display": "RUN fc-cache Resources/fonts"
        }
      ]
    },
    {
      "id": 17,
      "instruction": "REGISTER",
      "content": [
        {
          "text": "REGISTER INSTRUCTION install-fonts",
          "at": {"file": "modules/fonts.wap", "line": 3, "column": 1},
          "display": "REGISTER INSTRUCTION install-fonts"
        },
        {
          "text": "END",
          "at": {"file": "modules/fonts.wap", "line": 7, "column": 1},
          "display": "END"
        }
      ],
      "bodies": [[14, 15, 16], null],
      "registers": {
        "keyword": "FONTS::INSTALL-FONTS",
        "context": "stage",
        "signature": {
          "arguments": [
            {
              "name": "source",
              "schema": {"type": "string", "format": "wrappa:host-relative-path"}
            }
          ],
          "options": [],
          "block": false
        }
      }
    },
    {
      "id": 18,
      "instruction": "REGISTER",
      "content": [
        {
          "text": "REGISTER INSTRUCTION verify handlers/verify",
          "at": {"file": "app.wap", "line": 18, "column": 1},
          "display": "REGISTER INSTRUCTION verify handlers/verify",
          "spans": [{"start": 28, "end": 43, "kind": "path"}]
        }
      ],
      "registers": {
        "keyword": "VERIFY",
        "context": "stage",
        "handler": "handlers/verify",
        "signature": {
          "arguments": [
            {
              "name": "folder",
              "schema": {"type": "string", "format": "wrappa:app-relative-path"}
            }
          ],
          "options": [],
          "block": false
        }
      }
    },
    {
      "id": 19,
      "instruction": "CONST",
      "content": [
        {
          "text": "CONST scummvm-version = \"2026.4.0\"",
          "at": {"file": "app.wap", "line": 21, "column": 3},
          "display": "CONST scummvm-version = \"2026.4.0\""
        }
      ]
    },
    {
      "id": 20,
      "instruction": "CONST",
      "content": [
        {
          "text": "CONST scummvm-checksum = \"sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598\"",
          "at": {"file": "app.wap", "line": 22, "column": 3},
          "display": "CONST scummvm-checksum = \"sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598\""
        }
      ]
    },
    {
      "id": 21,
      "instruction": "ADD",
      "content": [
        {
          "text": "ADD --checksum=${const.scummvm-checksum} \\\n      --unpack=ScummVM.app \\\n      https://downloads.scummvm.org/frs/scummvm/${const.scummvm-version}/scummvm-${const.scummvm-version}-macosx.dmg \\\n      Resources/ScummVM.app",
          "at": {"file": "app.wap", "line": 23, "column": 3},
          "display": "ADD --checksum=${const.scummvm-checksum} \\\n    --unpack=ScummVM.app \\\n    https://downloads.scummvm.org/frs/scummvm/${const.scummvm-version}/scummvm-${const.scummvm-version}-macosx.dmg \\\n    Resources/ScummVM.app",
          "spans": [
            {"start": 15, "end": 40, "kind": "expression"},
            {"start": 74, "end": 184, "kind": "path"},
            {"start": 116, "end": 140, "kind": "expression"},
            {"start": 149, "end": 173, "kind": "expression"},
            {"start": 191, "end": 212, "kind": "path"}
          ]
        }
      ]
    },
    {
      "id": 22,
      "instruction": "STAGE",
      "content": [
        {
          "text": "STAGE scummvm",
          "at": {"file": "app.wap", "line": 20, "column": 1},
          "display": "STAGE scummvm"
        },
        {"text": "END", "at": {"file": "app.wap", "line": 27, "column": 1}, "display": "END"}
      ],
      "bodies": [[19, 20, 21], null]
    },
    {
      "id": 23,
      "instruction": "ADD",
      "content": [
        {
          "text": "ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \\\n      --unpack \\\n      \"https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip\" \\\n      Resources/",
          "at": {"file": "app.wap", "line": 30, "column": 3},
          "display": "ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \\\n    --unpack \\\n    \"https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip\" \\\n    Resources/",
          "spans": [
            {"start": 108, "end": 192, "kind": "path"},
            {"start": 199, "end": 209, "kind": "path"}
          ]
        }
      ]
    },
    {
      "id": 24,
      "instruction": "ADD",
      "content": [
        {
          "text": "ADD icon-floppy.icns Resources/icon.icns",
          "at": {"file": "app.wap", "line": 35, "column": 5},
          "display": "ADD icon-floppy.icns Resources/icon.icns",
          "spans": [{"start": 4, "end": 20, "kind": "path"}, {"start": 21, "end": 40, "kind": "path"}]
        }
      ]
    },
    {
      "id": 25,
      "instruction": "ADD",
      "content": [
        {
          "text": "ADD icon.icns Resources/icon.icns",
          "at": {"file": "app.wap", "line": 37, "column": 5},
          "display": "ADD icon.icns Resources/icon.icns",
          "spans": [{"start": 4, "end": 13, "kind": "path"}, {"start": 14, "end": 33, "kind": "path"}]
        }
      ]
    },
    {
      "id": 26,
      "instruction": "ADD",
      "content": [
        {
          "text": "ADD icon-other.icns Resources/icon.icns",
          "at": {"file": "app.wap", "line": 39, "column": 5},
          "display": "ADD icon-other.icns Resources/icon.icns",
          "spans": [{"start": 4, "end": 19, "kind": "path"}, {"start": 20, "end": 39, "kind": "path"}]
        }
      ]
    },
    {
      "id": 27,
      "instruction": "IF",
      "content": [
        {
          "text": "IF ${input.edition} == \"floppy\"",
          "at": {"file": "app.wap", "line": 34, "column": 3},
          "display": "IF ${input.edition} == \"floppy\"",
          "spans": [{"start": 3, "end": 19, "kind": "expression"}]
        },
        {
          "text": "ELSE IF ${input.edition} == \"cd\"",
          "at": {"file": "app.wap", "line": 36, "column": 3},
          "display": "ELSE IF ${input.edition} == \"cd\"",
          "spans": [{"start": 8, "end": 24, "kind": "expression"}]
        },
        {"text": "ELSE", "at": {"file": "app.wap", "line": 38, "column": 3}, "display": "ELSE"},
        {"text": "END", "at": {"file": "app.wap", "line": 40, "column": 3}, "display": "END"}
      ],
      "bodies": [[24], [25], [26], null]
    },
    {
      "id": 28,
      "instruction": "TRIGGER",
      "content": [
        {
          "text": "TRIGGER announced --patch=${signal.patched.patch}",
          "at": {"file": "app.wap", "line": 42, "column": 5},
          "display": "TRIGGER announced --patch=${signal.patched.patch}",
          "spans": [{"start": 26, "end": 49, "kind": "expression"}]
        }
      ]
    },
    {
      "id": 29,
      "instruction": "ON",
      "content": [
        {
          "text": "ON SIGNAL patched",
          "at": {"file": "app.wap", "line": 41, "column": 3},
          "display": "ON SIGNAL patched"
        },
        {"text": "END", "at": {"file": "app.wap", "line": 43, "column": 3}, "display": "END"}
      ],
      "bodies": [[28], null]
    },
    {
      "id": 30,
      "instruction": "ADD",
      "content": [
        {
          "text": "ADD patches/${const.patch}.diff Resources/patches/",
          "at": {"file": "app.wap", "line": 45, "column": 5},
          "display": "ADD patches/${const.patch}.diff Resources/patches/",
          "spans": [
            {"start": 4, "end": 31, "kind": "path"},
            {"start": 12, "end": 26, "kind": "expression"},
            {"start": 32, "end": 50, "kind": "path"}
          ]
        }
      ]
    },
    {
      "id": 31,
      "instruction": "RUN",
      "content": [
        {
          "text": "RUN patch -d Resources/bass-cd-1.2 -p1 \\\n        -i ../patches/${const.patch}.diff",
          "at": {"file": "app.wap", "line": 46, "column": 5},
          "display": "RUN patch -d Resources/bass-cd-1.2 -p1 \\\n    -i ../patches/${const.patch}.diff",
          "spans": [{"start": 59, "end": 73, "kind": "expression"}]
        }
      ]
    },
    {
      "id": 32,
      "instruction": "TRIGGER",
      "content": [
        {
          "text": "TRIGGER patched --patch=${const.patch}",
          "at": {"file": "app.wap", "line": 48, "column": 5},
          "display": "TRIGGER patched --patch=${const.patch}",
          "spans": [{"start": 24, "end": 38, "kind": "expression"}]
        }
      ]
    },
    {
      "id": 33,
      "instruction": "FOR",
      "content": [
        {
          "text": "FOR patch IN ${input.patches}",
          "at": {"file": "app.wap", "line": 44, "column": 3},
          "display": "FOR patch IN ${input.patches}",
          "spans": [{"start": 13, "end": 29, "kind": "expression"}]
        },
        {"text": "END", "at": {"file": "app.wap", "line": 49, "column": 3}, "display": "END"}
      ],
      "bodies": [[30, 31, 32], null]
    },
    {
      "id": 34,
      "instruction": {"keyword": "FONTS::INSTALL-FONTS", "registered-by": 17},
      "content": [
        {
          "text": "FONTS::INSTALL-FONTS fonts/",
          "at": {"file": "app.wap", "line": 50, "column": 3},
          "display": "FONTS::INSTALL-FONTS fonts/",
          "spans": [{"start": 21, "end": 27, "kind": "path"}]
        }
      ]
    },
    {
      "id": 35,
      "instruction": {"keyword": "VERIFY", "registered-by": 18},
      "content": [
        {
          "text": "VERIFY Resources/bass-cd-1.2",
          "at": {"file": "app.wap", "line": 51, "column": 3},
          "display": "VERIFY Resources/bass-cd-1.2",
          "spans": [{"start": 7, "end": 28, "kind": "path"}]
        }
      ]
    },
    {
      "id": 36,
      "instruction": "STAGE",
      "content": [
        {
          "text": "STAGE game FROM scummvm",
          "at": {"file": "app.wap", "line": 29, "column": 1},
          "display": "STAGE game FROM scummvm"
        },
        {"text": "END", "at": {"file": "app.wap", "line": 52, "column": 1}, "display": "END"}
      ],
      "bodies": [[23, 27, 29, 33, 34, 35], null]
    },
    {
      "id": 37,
      "instruction": "RUN",
      "origin": {"use": 35, "handler": "handlers/verify"},
      "content": [
        {
          "text": "RUN ./verify.sh Resources/bass-cd-1.2",
          "display": "RUN ./verify.sh Resources/bass-cd-1.2"
        }
      ]
    }
  ],
  "run-order": [
    {"run": 1, "statement": 1, "result": "cd"},
    {"run": 2, "statement": 2, "result": ["subtitles", "music-fix", "widescreen"]},
    {"run": 3, "statement": 3},
    {"run": 4, "statement": 4},
    {"run": 5, "statement": 7},
    {"run": 6, "statement": 10},
    {"run": 7, "statement": 12},
    {"run": 8, "statement": 13, "values": ["/Users/you/beneath-a-steel-sky/modules/fonts.wap"]},
    {"run": 9, "statement": 17, "in": 8},
    {"run": 10, "statement": 18, "values": ["/Users/you/beneath-a-steel-sky/handlers/verify"]},
    {"run": 11, "statement": 22, "stage": "scummvm", "from": null},
    {"run": 12, "statement": 19, "in": 11, "result": "2026.4.0"},
    {
      "run": 13,
      "statement": 20,
      "in": 11,
      "result": "sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598"
    },
    {
      "run": 14,
      "statement": 21,
      "in": 11,
      "values": [
        "sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598",
        "https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg",
        "2026.4.0",
        "2026.4.0",
        "Resources/ScummVM.app"
      ]
    },
    {"run": 15, "statement": 36, "stage": "game", "from": {"stage": "scummvm"}},
    {
      "run": 16,
      "statement": 23,
      "in": 15,
      "values": [
        "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip",
        "Resources/"
      ]
    },
    {"run": 17, "statement": 27, "in": 15, "branch-taken": 1, "values": ["cd", "cd"]},
    {
      "run": 18,
      "statement": 25,
      "in": 17,
      "values": ["/Users/you/beneath-a-steel-sky/icon.icns", "Resources/icon.icns"]
    },
    {"run": 19, "statement": 29, "in": 15},
    {
      "run": 20,
      "statement": 33,
      "in": 15,
      "rounds": ["subtitles", "music-fix", "widescreen"],
      "values": [["subtitles", "music-fix", "widescreen"]]
    },
    {
      "run": 21,
      "statement": 30,
      "in": 20,
      "round": 0,
      "values": [
        "/Users/you/beneath-a-steel-sky/patches/subtitles.diff",
        "subtitles",
        "Resources/patches/"
      ]
    },
    {"run": 22, "statement": 31, "in": 20, "round": 0, "values": ["subtitles"]},
    {"run": 23, "statement": 32, "in": 20, "round": 0, "values": ["subtitles"]},
    {
      "run": 24,
      "statement": 30,
      "in": 20,
      "round": 1,
      "values": [
        "/Users/you/beneath-a-steel-sky/patches/music-fix.diff",
        "music-fix",
        "Resources/patches/"
      ]
    },
    {"run": 25, "statement": 31, "in": 20, "round": 1, "values": ["music-fix"]},
    {"run": 26, "statement": 32, "in": 20, "round": 1, "values": ["music-fix"]},
    {
      "run": 27,
      "statement": 30,
      "in": 20,
      "round": 2,
      "values": [
        "/Users/you/beneath-a-steel-sky/patches/widescreen.diff",
        "widescreen",
        "Resources/patches/"
      ]
    },
    {"run": 28, "statement": 31, "in": 20, "round": 2, "values": ["widescreen"]},
    {"run": 29, "statement": 32, "in": 20, "round": 2, "values": ["widescreen"]},
    {"run": 30, "statement": 34, "in": 15, "values": ["/Users/you/beneath-a-steel-sky/fonts/"]},
    {"run": 31, "statement": 14, "in": 30, "result": "/Users/you/beneath-a-steel-sky/fonts/"},
    {
      "run": 32,
      "statement": 15,
      "in": 30,
      "values": [
        "/Users/you/beneath-a-steel-sky/fonts/",
        "/Users/you/beneath-a-steel-sky/fonts/",
        "Resources/fonts/"
      ]
    },
    {"run": 33, "statement": 16, "in": 30},
    {
      "run": 34,
      "statement": 35,
      "in": 15,
      "handler": {
        "program": "Resources/wrappa/handlers/9f2c4e7a1b3d5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8/verify",
        "sha256": "9f2c4e7a1b3d5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8"
      },
      "values": ["Resources/bass-cd-1.2"]
    },
    {"run": 35, "statement": 37, "in": 34}
  ],
  "build-end": [],
  "space": {
    "volumes": [{"volume": "Macintosh HD", "path": "/", "for": "build", "at-least": 130500000}],
    "unknown": [
      {"run": 14, "stage": "scummvm", "keyword": "ADD"},
      {"run": 22, "stage": "game", "keyword": "RUN"},
      {"run": 25, "stage": "game", "keyword": "RUN"},
      {"run": 28, "stage": "game", "keyword": "RUN"},
      {"run": 33, "stage": "game", "keyword": "RUN"},
      {"run": 35, "stage": "game", "keyword": "RUN"}
    ]
  },
  "launch": {
    "statements": [
      {
        "keyword": "RUN",
        "written": "RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 --savepath=${store.saves} --auto-detect",
        "options": [],
        "arguments": [
          {
            "command": [
              "Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 --savepath=",
              {"read": {"expression": {"read": "store.saves"}}, "quoted": "none"},
              " --auto-detect"
            ]
          }
        ],
        "as": null,
        "body": null,
        "at": {"file": "app.wap", "line": 14, "column": 3, "via": []},
        "programs": [
          {
            "name": "Resources/ScummVM.app/Contents/MacOS/scummvm",
            "path": "Resources/ScummVM.app/Contents/MacOS/scummvm"
          }
        ]
      }
    ],
    "states": {},
    "signals": []
  },
  "warnings": []
}
```

</details>

Statement 37 is no file's: it has `origin` in place of `at`. The `ON`'s
run (19) has no runs in it, and statements 24 and 26, the branches not
taken, have none.

#### A launch's nodes

**A node** is a statement in the generic shape every line has
([wrapp/syntax.md § "Lines"](../wrapp/syntax.md#lines)): each of a
launch's statements, and a node of a signal's body, an execute step's
calls and a handler's statements in `handled-by`:

```json
{ "keyword": "RUN",
  "written": "RUN --network=default ./install.sh",
  "options": [ { "name": "network", "value": "default" } ],
  "arguments": [ "<value>" ],
  "as": null,
  "body": null,
  "at": { "file": "app.wap", "line": 12, "column": 3, "via": [ "SETUP" ] } }
```

- **`written`** is its line as written, continuation lines joined (a
  block's, its first line); for one a handler's answer made, the line the
  handler gave. Nothing is built at launch, so a launch's nodes have no
  key, and what they read is worked out when reached.
- **`result`** is on a node in a build that was given a value: a command
  runner's `PARAM` in a step's `handled-by`, with the value the `RUN` gave
  it. A node has no `alive`: what's alive beside a step is on its run
  ([A step's run](#a-steps-run)).
- **`keyword`** is the node's, in upper case, a module's with its namespace
  (`WINE::DRIVE`). **`options`** are those written, in their order and with
  their repeats, each a `name` and, when given one, a `value`, read by the
  option's kind (`--chmod=755` is the text `"755"`, as `--chmod` takes
  text); an option left out isn't added with its default. **`arguments`**
  are values. **`as`** is the name after `AS`, or `null`. **`at`** is where
  it was written, as a chunk's `at` is ([Content and spans](#content-and-spans)).
  Its `via` is the custom
  instructions it was expanded from, outermost first, `[]` for a node
  written where it is (one an `IF` or `FOR` came to included). **`value`**
  is what follows `=`, for a node that has one (a launch's `CONST`,
  `STATE` and `SET`, a `MOUNT = {…}`), or absent. A `MOUNT`'s value and
  settings have their paths in full, as every path in a plan does.
- **`body`** is a block's nodes, or `null`. A node whose block has
  branches (`IF`, `ELSE IF`, `ELSE`; `TRY` and its `ELSE`) has
  `"branches": [ {"condition": <value or null>, "body": [ … ]}, … ]` in its
  place. A loop has its condition (`WHILE`, `UNTIL`) or its name and list
  (`FOR`) as `"condition"`, `"name"` and `"list"`. In a launch, an `IF`
  and a `FOR` are kept with their bodies, even when what they read is
  known when planned (then a tagged `{"value": …}`).
- **A raw command** (`RUN`'s, `START`'s) is one argument,
  `{"command": [ <part>, … ]}`. Each part is a piece of text as written
  (`$$` already a `$`, and a continued line joined to the one before it by
  one space, the `\` and the line's indent taken out). Or it's
  `{"read": <value>, "quoted": "none" | "double" | "single"}`, a `${…}` and
  where it stood in the shell's quotes. In a build, `read` is the
  value it worked out to, of its own kind, so a number is a number. In a
  launch, it's a tagged value, below, the command itself staying
  `{"command": […]}`. Each run of text between two of them is one part, so
  whoever runs it quotes it as
  [wrapp/syntax.md § "A raw command"](../wrapp/syntax.md#a-raw-command)
  says.
- **A code instruction's use, in a launch,** names its implementation as
  `"handler"`, as its run does in a build ([A step's run](#a-steps-run)).
  Its planned **`statements`** follow, in its node, in order, as its
  `describe` answered them, sent to its `execute` at launch unchanged
  ([extensions/executable-handlers.md § "In a launch"](../extensions/executable-handlers.md#in-a-launch)):
  - **an instruction statement** is a full node, as if written there,
    its `at` the use's, its `via` gaining the instruction;
  - **an execute step** is `{"execute": <its input>, "label", "needs",
    "calls", "process", "ready", "stop", "unknowns", "name", "declared",
    "signals", "key": null, "at": <at>}`, its fields an execute step's
    `work` ([A step's run](#a-steps-run)). In a launch, the step that's the
    process a use given `--monitor-process` runs also has `"options"`: one
    `{"name": "monitor-process", "value": {"value": <signal>}}` for each
    signal it arms with the process;
  - **`unknowns`** pair each `{"unknown": "<source text>"}`
    its `input` holds with the value it stands for:
    `[{"unknown": "${store.settings}/scummvm.ini", "expression": <expression>}]`,
    the expression tagged as below, which the launcher works out when it
    reaches the step and puts in place of every object in `input` exactly
    equal to `{"unknown": <that text>}`
    ([extensions/extension-protocol.md § "At launch"](../extensions/extension-protocol.md#at-launch)).
    One given where a path's
    kind is taken has `"path": true`: the launcher fails the step if the
    value has a path with a scheme in it, as one known only when reached
    isn't resolved
    ([wrapp/paths.md § "Where a path can have a scheme"](../wrapp/paths.md#where-a-path-can-have-a-scheme)).

  A use whose statements are all instruction statements is expanded: it
  has no node of its own, and its statements are where it was, each with
  `via` naming it, as a block custom instruction's are.
- **A step a handler takes part in has `handled-by`** in a launch too, as
  [Handlers a step uses](#handlers-a-step-uses) says.
- **A `RUN` or `START` whose command a runner rewrote** keeps its node, its
  command as rewritten, with `"rewritten-by": ["python:3", …]`, the
  runners that rewrote it in order, named as `by` is. A field added within
  `wrappa-plan/1`.
- **In a launch, a `RUN` or `START` node has `programs`**: each program
  its command uses, found by a build's rule (its first word,
  and its `--uses`,
  [isolation.md § "Which programs"](../isolation.md#which-programs)), as
  written. Each is `{"name", "path"}`: its name as written, and its path.
  The path is a path in the app written as a one-program `LAUNCH`'s is,
  from `Contents/` with `.` and `..` taken out (`MacOS/tool`), or an
  absolute one. It's `null` for a bare name, which the launcher looks for
  on its own `PATH` when the app is opened. `programs` is `[]` for a
  command whose first word names no program. A `${…}` known when planned
  is read into the first word first, so `RUN ${const.game}/scummvm` uses
  `Resources/game/scummvm`; a first word or `--uses` that reads a value known
  only when reached isn't among them, and the launcher works it out, and
  looks for it, when it reaches the step. A script's
  interpreter isn't among them, as it's read from the script on the Mac
  that opens the app
  ([app-runtime.md § "Before the first step"](../app-runtime.md#before-the-first-step)).
- **In a launch, a `CONST`, `STATE` or `SET` node has `schema`**: the
  kind of the constant or state it declares or sets, as a schema
  ([wrapp/types.md](../wrapp/types.md)), which the launcher checks
  the value it works out when reached against, failing the step naming the
  value. It's absent for one of any kind. It's a field added within
  `wrappa-plan/1`.
- **In a launch, a `SIGNAL` node** (one the launch declares, or one of a
  block's `signals`) has its name as its one argument and its data's
  `schema`, as the plan's `signals` give one. Its `body` holds a `PARAM`
  node for each parameter, an `ON` node, and a `FIELD` node for each field.
  A `PARAM` node has its name as its argument, with `schema`
  `{"wrappa:handle": "process"}` for one of kind process and its default as
  `value`. The `ON` node has `"watcher"`, its watcher as the launcher reads
  it. A `LOG` watcher is
  `{"watchable": "LOG", "path": <value>, "contains" | "matches": <text>}`.
  `FILE`, `GROWS` and `STALLED` have `path`, `STALLED` and `QUIET` have
  `"for"` in seconds, and `QUIET` has `"signals"`, the names it listens
  to. `PROCESS` has `"event"` and the process it watches as read,
  `"process": "param.p"`, or `"named"`. `{"watchable": "MANUAL TRIGGER"}`
  is for one with none. A registered watchable's is
  `{"watchable": "NET::PORT-OPEN", "name": "PORT-OPEN", "handler": <its
  implementation, as a code instruction's>, "arguments": [ <value>, … ],
  "fields": <its signature's fields>, "context": <the context its `watch` is
  sent>}`, `name` as registered, its `fields` kept so the launcher checks
  each trigger of a watcher written in place too. A `FIELD` node has
  `schema` and its default as `value`.
- **In a launch, an `ON` node has `"listens"`**: `{"signal": <name>}`,
  `{"state": <name>}`, `{"condition": <value>}` or `{"watcher": …}`, a
  watcher written in place, in the `SIGNAL` node's form; its `--when`, a
  tagged value, and `--latest` are among its `options`, and its `body` is
  its nodes. **A `TRIGGER` node** has its signal's name as its argument and
  each field of its data as an option, tagged, defaults filled in. **A
  `STOP` or `WAIT` node** has the process's name as its argument. **An
  `EDIT` node whose file is known only when reached** has
  `"path-schemes"`, the path schemes visible where it's written, newest
  first, which the launcher resolves its file through. Each is
  `{"scheme", "by", "short"}` (`short`, its short form's pattern, or
  `null`). A declarative one's adds `"match"`, `"to"` and `"separator"`. A
  program's adds `"handler"` (its program as the app holds it, as a code
  instruction's) and `"context"` (what its `resolve` is sent). A block's
  adds `"block": true`; a block can't resolve
  ([extensions/extension-protocol.md § "At launch"](../extensions/extension-protocol.md#at-launch)).
  These are fields added within `wrappa-plan/1`.

**A value** in a build (a run's `values` and `result`, a node's in an execute
step's calls) is a JSON value, as everything there is known when planned. In a launch, where some aren't, every value is tagged, so
one can't be mistaken for the other: `{"value": <JSON value>}` for one
known when planned, `{"expression": <expression>}` for one known only when
reached, worked out as the launcher reaches it:

| Expression | Is |
| --- | --- |
| `{"read": "state.mode"}` | a value read by its name, as in `${…}` (`signal.progress.done`, `store.saves`, `platform.arch`) |
| `{"text": [ "Resources/", {"read": "state.dir"}, "/x" ]}` | a word with `${…}` and anything else in it, joined as text |
| `{"op": "==", "args": [ <expression>, <expression> ]}` | an operator, as [wrapp/value-expressions.md](../wrapp/value-expressions.md) defines it, with its operands |
| `{"index": <expression>, "key": <expression>}` | brackets: a key worked out from another value |
| `{"value": <JSON value>}` | a value written in it |
| `{"list": [ … ]}`, `{"object": { "<key>": … }}` | a list or object with expressions in it |
| `{"given": <expression>, "schema": <schema>, "param": "<INSTRUCTION> <name>", "folder": "<folder>"}` | a value given a custom instruction's `PARAM`, below |

So a launch is complete as recorded: the launcher reads no `.wap` file, and
fills in only what's known when it's reached.

**A value given for a kind that holds a path**, known only when reached
(a launch's `CONST`, `STATE` or `SET` with a `schema` holding one, a
`TRIGGER`'s field), is tagged
`{"expression": <expression>, "folder": "<folder>"}`. Its `folder` is the
folder of the `.wap` file whose line gives it, an absolute path on the Mac
that built the app, as a value known when planned is resolved in. Once
the launcher has worked the value out and checked it against its kind,
it writes its paths in full through that kind, as the planner does one
it knows. A `host-relative-path` is written from `folder`, and an
`app-relative-path` normalized (one leaving the app failing the step,
naming the value). One with a scheme stays as written. It writes them
through a list's items, a map's values and a record's fields, a
`REGISTER KIND`'s too
([wrapp/types.md § "Text with a meaning"](../wrapp/types.md#text-with-a-meaning)).
A value of another kind, or one known when planned (already in full), has
no `folder`. It's a field added within `wrappa-plan/1`.

**A value given a custom instruction's `PARAM`**, known only when reached,
is `{"given": <expression>, "schema": <its kind>, "param": "<INSTRUCTION>
<name>"}`, wherever the instruction's body reads the param. Once the
launcher has worked the expression out, it checks it against the
param's kind. If it doesn't match, the step reading it fails, naming the
param and the value
(`PICK mode = "gamma": expected one of "alpha", "beta", got "gamma"`), as
planning reports one known when planned. Then, for a kind that holds a
path, it writes its paths in full from `folder`, the folder of the
`.wap` file whose line uses the instruction (not the one defining it), as
above. Then it fills in the fields left out, as a kind's defaults do
([wrapp/types.md § "Text with a meaning"](../wrapp/types.md#text-with-a-meaning);
[wrapp/blocks-and-scope.md § "Lexical scope"](../wrapp/blocks-and-scope.md#lexical-scope)).
It's worked out each time the body reads it. It's an expression added
within `wrappa-plan/1`.

A launch's own `CONST` is filled in where it's read when its value is known
when planned and it's declared at the launch's top. One declared in a block
(an `IF`, a `TRY`), which may not run, and a `FOR`'s name, are read as
`{"read": "const.<name>"}`, the launch running the node that declares them.
