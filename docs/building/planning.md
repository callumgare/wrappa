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
([wrapp/instructions.md § "The block form"](../wrapp/instructions.md#the-block-form)).
It expands [custom instructions](../glossary.md#custom-instruction), works out
`${…}` and [expressions](../glossary.md#expression), and decides `IF`s for this build (the
Mac, and the [inputs](../glossary.md#input) it's given). Every path comes out in full form, an input's path included,
and each [instruction](../glossary.md#instruction) in upper case. The files the steps read are recorded with the plan, for
[layers](../glossary.md#layer) to hash. `wrappa plan` prints one, each
[statement](../glossary.md#statement) with where it was written: a step as
planned, and under a step that runs a command the programs it uses
([isolation.md § "How one is resolved"](../isolation.md#how-one-is-resolved));
a statement worked out while planning as written, with what it decided or
came to. With a target, the top level's statements come first, under
`TOP LEVEL`:

```text
STAGE download
  IF ${input.edition} == "deluxe"    # app.wap:6, taken
  ADD /Users/me/Downloads/bass-cd-1.2 Resources/game/    # app.wap:7
  ADD /Users/me/beneath-a-steel-sky/assets/beneath-a-steel-sky.icns Resources/beneath-a-steel-sky.icns    # app.wap:3 from app.wap:8
  RUN node build.js    # app.wap:9
    # uses node /opt/homebrew/Cellar/node/23.1.0/bin/node, installation /opt/homebrew/Cellar/node/23.1.0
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

- **Each statement is structured, not a line of text**: its [keyword](../glossary.md#keyword), its [options](../glossary.md#option)
  and its [arguments](../glossary.md#argument), as planned (`${…}` substituted, paths in full),
  the line as written, and where it was written.
- **A download's [mirrors](../glossary.md#mirror) are listed with it**, in
  the order they're tried: an `ADD`'s `--mirror`s among its options, a
  `fetch` mount's `mirror`s among its settings
  ([wrapp/instructions.md § "ADD"](../wrapp/instructions.md#add)),
  in text as in JSON. They're not in its layer key, as its checksum is.
- **What the plan [records](../glossary.md#record) is in it too**, in text as in JSON: each stage's `APP` (and so the
  app's executable, wrappa's launcher unless `APP --executable` names another) and `LAUNCH`,
  a `LAUNCH` block's steps planned as a build's are. So are the app's
  entitlements, the whole set its `APP`s add up to
  ([wrapp/instructions.md § "APP"](../wrapp/instructions.md#app)).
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

### Its schema

The document's top level, every field always present (`null` or empty where
there's nothing):

```json
{
  "format": "wrappa-plan/1",
  "wrappa": "<the revision that planned it>",
  "target": "game",
  "app": {
    "id": "com.example.beneath-a-steel-sky", "name": "Beneath a Steel Sky", "icon": "Resources/beneath-a-steel-sky.icns",
    "executable": { "launcher": "<revision>" },
    "entitlements": ["com.apple.security.cs.allow-unsigned-executable-memory"]
  },
  "inputs": { "disc-1": "/Users/me/Beneath a Steel Sky/disc-1" },
  "stores": [ { "names": ["saves"], "key": "com.example.beneath-a-steel-sky.saves", "retention": "keep", "shared-by": "app-bundle-id", "lock": { "key": "com.example.beneath-a-steel-sky.saves", "shared-by": "app-bundle-id" }, "launch": true } ],
  "signals": [ { "name": "progress", "schema": { "type": "object", … }, "triggers": [ … ] } ],
  "top-level": { "statements": [ <statement>, … ] },
  "stages": [ { "name": "game", "from": { "stage": "prefix" }, "statements": [ <statement>, … ] } ],
  "build-end": { "statements": [ <statement>, … ] },
  "space": { "volumes": [ { "volume": "Macintosh HD", "path": "/", "for": "build", "at-least": 2400000000 } ], "unknown": [ <step>, … ] },
  "launch": { "statements": [ <statement>, … ] },
  "warnings": [ { "check": "unread-input", "message": "…", "at": <at> } ]
}
```

- **`format`** is `wrappa-plan/<major>`. Within one major, a later wrappa
  only adds fields, and a reader ignores fields it doesn't know; anything
  else is a new major. The launcher refuses a launch of a major it doesn't
  know, naming it, as a launch read wrongly could do anything.
- **`target`** is the stage built, named as `stages` names it, or `null` for
  the default build.
- **`app.executable`** is `{"launcher": "<revision>"}`, wrappa's launcher of
  that revision, or `{"program": "MacOS/…"}` for `APP --executable`.
  **`app.entitlements`** is a set, written sorted. **`app.id`** is `null`
  when nothing gives one, which a plan shows and a build fails on.
- **`inputs`** are those the target read, each with the value it was
  read as: given, or its default; of its kind (`--input port=8123` for a
  `number` input is `8123`); a `host-relative-path` in full.
- **`stores`** are those the build or the launch use, and those
  [`APP --store`](../wrapp/instructions.md#app) names, each once. Each has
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
- **`signals`**, **`space`** and **`warnings`** are as above, and
  [The space it needs](#the-space-it-needs) says. **`signals`** are in the
  order each was first declared along the run order, each its `name`, its
  `schema` and its `triggers`; an `ON`'s watcher written in place is
  unnamed, and isn't among them. A signal's `schema` is
  `{"type": "object", "properties": {…}, "required": […]}`: each field of
  its data in the JSON form, its `FIELD`s' and its watcher's own
  ([wrapp/states-and-signals.md § "A trigger's data"](../wrapp/states-and-signals.md#a-triggers-data)),
  and in `required`, in the order they're declared, the `FIELD`s with no
  `--default`. A signal's `triggers`
  are those that follow the run order, in order, each
  `{"data": {…}, "after-step": <number>, "at": <at>}`. Its `data` is its
  data, and its `after-step` the `number` of the last step the build starts
  before it's reported (`0` before the first), as the builder's events
  count steps, a `TRIGGER` not being one
  ([swift-api.md § "The builder's events"](../swift-api.md#the-builders-events)).
  Its `at` is where the `TRIGGER` that makes it is written (in an `ON`'s
  body, the body's line). A signal whose triggers are known only as the
  build runs (a watcher's, a code instruction's) has `"triggers": null`;
  a `MANUAL TRIGGER` signal has a list, empty if only `ON`s hearing
  moments trigger it.
- **`stages`** are in the run order, a stage another one's step needs
  (`FROM`, `ADD stage://`) before it, as it's built first. Each has a
  `name`, what it's `from` (`{"stage": "<name>"}`,
  `{"path": "<absolute path>"}`, a link followed to the folder it leads to,
  or `null`), and its `statements`. Its `name` is as its `STAGE` declares
  it, a module's through the module's name as the target's `.wap` file
  calls it (`engine::base`). A module imported through several chains of
  `USE`s has a name through each (`wine::engine::base`, `engine::base`),
  any of which `--target` takes. It's shown by the shortest, the first in
  order among those as short. The `name` is `null` for the default build's
  top level, whose `from` is what its
  [`FROM`](../wrapp/instructions.md#from) names, if it has one, that stage
  coming before it; with a target, the top level runs without a tree, so it isn't
  among them. Its `statements` are every
  [statement](../glossary.md#statement) the run order reaches in it, in
  order (below), the steps the build runs and those worked out while
  planning alike. They include what it records (`APP`, `LAUNCH`, also in
  `app` and `launch`), its declarations (`INPUT`, `CONST`, `STATE`, `SET`,
  `STORE`, `LOCK`, `SIGNAL`, `USE`, `REGISTER`), a `TRIGGER`, an `ON`. An
  `IF` decided while planning is followed by the statements of the branch
  it took, and a `FOR` by each round's. A custom instruction's use is
  followed by its `PARAM`s, each with the value it was given as its
  `result`, then its body's, each with `via` naming the custom instructions
  it was expanded from. A `USE` is followed by its module's `PARAM`s, the first time it's
  used, and the step that arms a `SIGNAL` with parameters is preceded by
  the signal's `PARAM`s, each with what it was given. The built file's own
  `PARAM`s come first, each with its default. A step's `alive` lists what's
  alive as it starts, not its own `RUN --mount`, which is the step's.
- **`top-level`** is, with a target, the top level's statements, which run
  first without a tree, so it isn't among `stages`: `{"statements": [ … ]}`,
  but for the steps and the `FROM` skipped there, which have no effect at all
  ([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).
  `null` without a target, when the top level is the default build's
  stage.
- **`build-end`** is the target's
  [`ON BUILD END`](../wrapp/instructions.md#on-build-end) steps, in the
  order they'll run (last-registered first), each with where it was
  written, statements as a stage's are; `{"statements": []}` with none. In text, they're under `BUILD END`,
  after the last stage.
- **`launch`** is what the app runs when it's opened, the `LAUNCH` the
  target reached: `{"program": {"path": "MacOS/tool", "arguments": [ <value>, … ]}}`
  for one program, its arguments tagged values, as everything in a launch
  is (below); `{"statements": [ <statement>, … ], "states": {"<name>": <value>, …}, "signals": [ <node>, … ]}`
  for a block; or `null` for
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

**A statement** is one as planned, a node in the generic shape every line
has ([wrapp/syntax.md § "Lines"](../wrapp/syntax.md#lines)), as is
**a node** of a signal's body:

```json
{ "keyword": "RUN",
  "written": "RUN --network=default ./install.sh",
  "when": "built", "number": 5, "position": 3,
  "options": [ { "name": "network", "value": "default" } ],
  "arguments": [ <value>, … ],
  "as": null,
  "body": null,
  "decided": null, "result": null,
  "at": { "file": "app.wap", "line": 12, "column": 3, "via": [ "SETUP" ] } }
```

- **`written`** is its line as written, continuation lines joined (a
  block's, its first line); for one a handler's answer made, the line the
  handler gave. **`when`** is `built` for a statement the build runs (a
  step, a `MOUNT`), and `planned` for one worked out while planning.
  **`number`** and **`position`** are a step's, as the builder's events
  count them
  ([swift-api.md § "The builder's events"](../swift-api.md#the-builders-events)),
  `null` for a statement that isn't a step. A statement worked out while
  planning has `[]` for `options` and `arguments` and `null` for `body`
  (except a `TRIGGER`, which keeps its data as its options, and a
  `LAYER-HINT`, below), what it came to being in the statements after it.
  It has **`decided`** and **`result`**: what an `IF` decided or a
  `FOR`'s rounds, and what a declaration or `SET` came to, as its
  `statement-finished` event has them. A launch's statements have
  `written`, and no `when`, `number`, `position`, `decided` or `result`:
  nothing is built at launch, and what they read is worked out when
  reached.

- **`keyword`** is the node's, in upper case, a module's with its namespace
  (`WINE::DRIVE`). **`options`** are those written, in their order and with
  their repeats, each a `name` and, when given one, a `value`, read by the
  option's kind (`--chmod=755` is the text `"755"`, as `--chmod` takes
  text); an option left out isn't added with its default. **`arguments`**
  are values. **`as`** is the name after `AS`, or `null`. **`at`** is where
  it was written: its `file`, the `.wap` file's path from the folder of the
  `.wap` file the build was given (`app.wap`, `modules/steam.wap`),
  and its `line` and `column`, counted from 1, the column in Unicode
  scalars ([wrapp/syntax.md § "Places in a file"](../wrapp/syntax.md#places-in-a-file)). Its `via` is the custom
  instructions it was expanded from, outermost first, `[]` for a node
  written where it is (one an `IF` or `FOR` came to included). **`value`**
  is what follows `=`, for a node that has one (a launch's `CONST`,
  `STATE` and `SET`, a `MOUNT = {…}`), or absent. A `MOUNT`'s value and
  settings have their paths in full, as every path in a plan does.
- **`body`** is a block's nodes, or `null`. A node whose block has
  branches (`IF`, `ELSE IF`, `ELSE`; `TRY` and its `ELSE`) has
  `"branches": [ {"condition": <value or null>, "body": [ … ]}, … ]` in its
  place. A loop has its condition (`WHILE`, `UNTIL`) or its name and list
  (`FOR`) as `"condition"`, `"name"` and `"list"`. In a build, an `IF` and
  a `FOR` are statements worked out while planning, with no body, the
  statements they come to following them; in a launch they're kept with
  their bodies, even when what they read is known when planned (then a
  tagged `{"value": …}`). A `LAYER-HINT` is kept with its `body`, in a
  build's statements, as its layer is the build's to keep.
- **A raw command** (`RUN`'s, `START`'s) is one argument,
  `{"command": [ <part>, … ]}`. Each part is a piece of text as written
  (`$$` already a `$`, and a continued line joined to the one before it by
  one space, the `\` and the line's indent taken out). Or it's
  `{"read": <value>, "quoted": "none" | "double" | "single"}`, a `${…}` and
  where it stood in the shell's quotes. In a build's steps, `read` is the
  value it worked out to, of its own kind, so a number is a number. In a
  launch, it's a tagged value, below, the command itself staying
  `{"command": […]}`. Each run of text between two of them is one part, so
  whoever runs it quotes it as
  [wrapp/syntax.md § "A raw command"](../wrapp/syntax.md#a-raw-command)
  says.
- **A code instruction's use** names its implementation: a core module's
  as `"handler": {"core": "wine", "path": "./Handlers/", "revision": "…"}`
  (its module, the folder it registers its handlers at, and wrappa's
  revision of that folder), compiled into the
  launcher, which checks the revision; a third party's as
  `"handler": {"program": "Resources/wrappa/handlers/<sha256>/…",
  "sha256": "…"}`, copied into the app once by its hash. The same naming is
  used in a layer's key. Its planned **`statements`** follow, in its node, in
  order, as its `describe` answered them, sent to its `execute` at launch
  unchanged
  ([extensions/executable-handlers.md § "In a launch"](../extensions/executable-handlers.md#in-a-launch)):
  - **an instruction statement** is a full statement, as if written there,
    with its `key` and the rest a build's statement has, its `at` the
    use's, its `via` gaining the instruction;
  - **an execute step** is `{"execute": <its input>, "label": <text or
    null>, "needs": {…}, "calls": [ <statement>, … ], "process": <bool>,
    "ready": <bool>, "stop": <its input or null>, "unknowns": [ … ],
    "name": <the name its instruction was registered under>, "declared": [
    {"instruction", "options", "arguments", "nodes"}, … ], "signals": {
    <the handler's name>: {"name", "schema"}, … }, "key": <its layer key,
    null in a launch>, "at": <at>}`: its needs as
    declared
    ([extensions/extension-protocol.md § "What it needs"](../extensions/extension-protocol.md#what-it-needs)),
    and its calls each a node, fully planned. `declared` is each call as
    its `describe` declared it, which the handler's `call` is compared with,
    and `nodes` how many of `calls`' nodes it was planned into (one, or a
    custom instruction's several). Its `signals` is the signals its use
    declared, by the handler's names, each as the plan names it and its
    data's schema, which its `trigger`s are checked against
    ([extensions/extension-protocol.md § "The handler's requests"](../extensions/extension-protocol.md#the-handlers-requests)).
    In a launch, the step that's the process a use given `--monitor-process`
    runs also has `"options"`: one `{"name": "monitor-process", "value":
    {"value": <signal>}}` for each signal it arms with the process;
  - **`unknowns`**, in a launch, pair each `{"unknown": "<source text>"}`
    its `input` holds with the value it stands for:
    `[{"unknown": "${store.settings}/scummvm.ini", "expression": <expression>}]`,
    the expression tagged as below, which the launcher works out when it
    reaches the step and puts in place of every object in `input` exactly
    equal to `{"unknown": <that text>}`
    ([extensions/extension-protocol.md § "At launch"](../extensions/extension-protocol.md#at-launch)).
    `[]` in a build, where every value is known. One given where a path's
    kind is taken has `"path": true`: the launcher fails the step if the
    value has a path with a scheme in it, as one known only when reached
    isn't resolved
    ([wrapp/paths.md § "Where a path can have a scheme"](../wrapp/paths.md#where-a-path-can-have-a-scheme)).

  A use whose statements are all instruction statements is expanded: it
  has no node of its own, and its statements are where it was, each with
  `via` naming it, as a block custom instruction's are.
- **A step a handler takes part in has `handled-by`**: the registered
  handlers that do part of it, besides its own instruction, each
  `{"point": "unpacker" | "path-scheme" | "command-runner" | "editor" |
  "mount-type", "by": "zstd:2", "handler": <its implementation, as above,
  or null for a block>, "statements": [ <statement>, … ]}`. Its `by` is
  named as the text form names a registration
  ([extensions/extension-points.md § "Which one is used"](../extensions/extension-points.md#which-one-is-used)).
  Its `statements` are those its `describe` answered, part of this step; a
  command runner's block's, in a build its `PARAM`s first, each with the
  value the `RUN` gave it as its `result`. A mount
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
- **In a build's stages**, a node is a step as it will run, every value
  known, with what else planning found for it:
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
    `{"process": <its AS name, or null>, "at": <at>}` or
    `{"mount": <its AS name, or null>, "at": <at>}`, `at` where it was
    started or mounted
    ([wrapp/processes-and-mounts.md § "Known when planning"](../wrapp/processes-and-mounts.md#known-when-planning));
  - **`unpacker`**, for a step that unpacks: which unpacker does, as the
    text form names it (`"zstd:2"`), `"wrappa"` for wrappa's own, or `null`
    with its `candidates` when it's decided when built. With several
    `--unpack`s, it names the last level a registered unpacker unpacks, or
    `"wrappa"` when none does
    ([extensions/extension-points.md § "Which one is used"](../extensions/extension-points.md#which-one-is-used)).

**A value** in a build's steps is a JSON value, as everything there is known
when planned. In a launch, where some aren't, every value is tagged, so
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
