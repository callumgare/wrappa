# The Swift API

The wrappa package is the product; the [CLI](cli.md) parses arguments, calls
it and prints what it returns. This is the package's public API: what a
[caller](glossary.md#caller), an app that builds [apps](glossary.md#app)
with wrappa, can do, and how each call behaves. Every
CLI command and flag has its equivalent here. The reference for each type
comes from its documentation comments
([documentation-tooling.md](documentation-tooling.md)); this page is the
shape, and what the rest of the spec means where it says "or the Swift API".

| CLI | API |
| --- | --- |
| `wrappa lint` | `wrappa.lint(_:) async throws -> LintReport` |
| `wrappa plan` | `wrappa.plan(_:) async throws -> Plan`; `plan.text` is the plain form, `plan.json` the JSON |
| `wrappa build --out` | `wrappa.build(_:onEvent:)` with `request.destination`; or `startBuild(_:)`, then `StagedApp.install(at:replacing:)` |
| `wrappa fmt` | `wrappa.format(_:file:access:) async throws -> FormatResult`: a file's text in, `result.text` formatted and `result.notes` the lines it couldn't place; a file that doesn't parse throws `.problems` |
| `wrappa store list`, `remove` | `wrappa.stores.list()`, `.remove(key:sharing:retention:)` |
| `wrappa clean layers` (`--prune`) | `wrappa.layers.removeAll()`, `.prune(_:)` |
| `wrappa hash` | `Checksum.of(_:) async throws -> Checksum` |
| `wrappa lsp`, and `--progress tty`'s colours | `Wrappa.highlight(_:as:) -> [HighlightSpan]` and `Wrappa.lintSyntax(_:file:)`, with `lint` given the editor's text as `request.text` and `format` ([Highlighting](#highlighting)) |

Every call that reads files, runs a [handler](glossary.md#handler) or waits
is `async`, and none blocks the main actor. Reading a built app
(`AppInfo(at:)`) is synchronous.

## Quick start

This builds Stay Awake, from the [examples gallery](guide/examples.md), from
its folder. It checks the `.wap` file and prints its plan first. The build
reads `stay-awake.sh`, which is outside the app, so `request.access` allows
it, as `--allow-path` does. It's the Swift form of
`wrappa build app.wap --out "Stay Awake.app" --allow-path stay-awake.sh`.
The `configuration` is optional ([Configuring](#configuring)).

<!-- quick-start -->
```swift
import Foundation
import Wrappa

/// Builds the examples gallery's Stay Awake, an app made from one shell script.
func buildStayAwake(
  from folder: URL, to app: URL, configuration: Configuration = .init()
) async throws {
  let wrappa = try Wrappa(configuration: configuration)

  var request = BuildRequest(file: folder.appending(path: "app.wap"))
  request.access = .init(paths: [folder.appending(path: "stay-awake.sh")])
  request.destination = .init(app)

  // What's wrong with the file, as `wrappa lint` prints it.
  let report = try await wrappa.lint(request)
  for problem in report.problems + report.warnings { print(problem) }

  // What a build would do, as `wrappa plan` prints it. A file with problems throws.
  print(try await wrappa.plan(request).text)

  // Build it, and install it at `app`.
  try await wrappa.build(request) { event in print(event.kind) }
  print("Built \(app.path)")

  // Old layers are pruned in the background: a process waits for that before it exits.
  await wrappa.layers.waitForPruning()
}
```

## Configuring

```swift
import Wrappa
import WrappaWine            // a core module, linked only by callers that use it

let wrappa = try Wrappa(configuration: .init(
  coreModules: [Wine.self],
  caches: .standard,                      // or .isolated(at: folder)
  downloadProviders: [ShippedDownloads()],
  searchPath: .explicit(shellPATH),       // default: the caller's own process's
  log: { entry in record(entry) },        // optional
  layerPruning: .standard,                // or .limits(…), or .never
  inProcess: [MyInstall.self]             // optional (In-process handlers, below)
))
```

- **One `Wrappa` serves a process**, and is `Sendable`: several builds run at
  once, sharing nothing but the caches and [locks](glossary.md#lock), which
  are safe across processes already ([wrapp/stores.md](wrapp/stores.md),
  [building/caching.md](building/caching.md)).
- **Core modules are products of their own** (`WrappaWine`, …), linked by a
  caller that uses them, and given in `coreModules:` (each a `CoreModule`
  type). A core module brings the core modules it uses: `Wine.self` brings
  `Rosetta`, as `wine` uses `rosetta`. A `.wap` file's `USE` of one the
  caller didn't give fails `unknown-module`, saying the program using
  wrappa doesn't include it ([modules/overview.md § "Core modules"](modules/overview.md#core-modules)). The `wrappa` CLI gives them all.
- **`caches: .standard`** is the places [building/caching.md](building/caching.md)
  names: the layer cache in the account's caches folder, the
  [download cache](building/caching.md#the-download-cache) shared by every
  account, with the account's own as its fallback. **`.isolated(at:)`**
  keeps both in one folder of the caller's, shared with nothing, as a test
  wants, and [staging](#staging) and its index too (`staging/`,
  `staging-index/` in it).
- **A download provider** is asked for a pinned file by its checksum before
  the download cache and the network: `func file(for: Checksum) async throws -> URL?`.
  What it gives is checked against the checksum as any download is
  ([building/caching.md § "The download cache"](building/caching.md#the-download-cache));
  a file that doesn't match is passed over, with a warning, and the
  download cache and the network are tried as if it had none.
  A caller that ships downloads with itself can give them this way.
- **`searchPath`** is what a step's `PATH` is worked out from
  ([isolation.md § "The search path"](isolation.md#the-search-path)). A GUI
  app started by `launchd` has only macOS's folders on its own, so getting
  the person's shell's is the caller's job.
- **`log`** is given every entry wrappa logs, each a `LogEntry`: its build's
  id, a level, a category (`layers`, `locks`, `steps`, `downloads`,
  `handlers`, …) and the message. That's what the spec says the builder logs (a layer missed
  and why, [building/layers.md](building/layers.md); a hint not followed),
  for a caller's failure reports. wrappa also logs through `os.Logger`,
  subsystem `wrappa`, with the build's id in each message as public text.
- **`layerPruning`** says when the layer cache is pruned
  ([building/layers.md](building/layers.md)): `.standard`, the policy there;
  other limits, `.limits(maxAge:maxSize:)` (a `Duration` and bytes, either
  `nil` for none); or `.never`, for a caller that prunes on its own schedule
  with `wrappa.layers.prune(_:)`. A build prunes in the background once it's
  done; a process about to exit awaits `wrappa.layers.waitForPruning()`
  first, as the CLI does.
- **`init` throws** only for a configuration that can't work, such as a
  cache folder that can't be written. It also removes [staging](#staging)
  left by a build that crashed.
- **`Wrappa.version`** is wrappa's version: the release's at its tag, and
  the last release's on its branch between releases (`0.0.0-dev` before the
  first). Every plan records it. **`Wrappa.builderRevision`** is the
  builder's revision, a hash of the package's sources that every layer key
  holds ([building/layers.md](building/layers.md)). `wrappa --version`
  prints both ([cli.md § "The version"](cli.md#the-version)).

## Describing a build

```swift
var request = BuildRequest(file: fileURL)
request.target = "game"                              // nil: the default build
request.text = unsavedText                           // nil: the file as it is on disk
request.inputs = [
  "disc-1": .hostRelativePath(URL(filePath: "/Users/me/Library/Caches/Beneath a Steel Sky/disc-1")),
  "edition": "cd",
  "updates": .value(["taffy-sort"]),
]
request.access = .init(paths: [bundleURL], requests: ["https://example.com/patches/"])
request.app = .init(id: "com.example.beneath-a-steel-sky", icon: nil)
request.signing = .adHoc                             // or .identity("Developer ID Application: …")
request.cache = .all                                 // or .off
request.lockWait = .seconds(30 * 60)
request.destination = .init(URL(filePath: "/Applications/Beneath a Steel Sky.app"), replacing: .sameBundleID)
```

- **`BuildRequest` is a value** (`Sendable`, `Codable`), every flag of
  `wrappa build` by name: `file` (the `.wap` file), `text`, `target`,
  `inputs`, `access` (`--allow-path`, `--allow-net-req`), `app`
  (`--app-id`, `--icon`), `signing` (`--sign`), `cache`, `lockWait` and
  `destination` (`--out`, `--force`). `text` is the file's text in place of
  what's on disk, as a code editor has it, its path still `file`'s; no flag
  gives it. `lint` and `plan` take the same value and read what they need.
  Its JSON form uses wrappa's kebab-case names: `file`, `text`, `target`,
  `inputs` (each `{"text": …}`, `{"value": …}`, `{"host-relative-path":
  …}` or `{"url": …}`), `access` (`paths`, `any-path`, `requests`), `app`
  (`id`, `icon`), `signing` (`"ad-hoc"` or `{"identity": …}`), `cache`
  (`all`, `off`), `lock-wait` in seconds, `output-events`, and
  `destination` (`url`, `replacing`: `same-bundle-id`, `anything` or
  `never`); a URL is its text. Only `file` is needed; what's left out
  is the default. Its paths are read with every link followed
  ([wrapp/paths.md § "Paths given to wrappa"](wrapp/paths.md#paths-given-to-wrappa)).
- **An input's value** ([wrapp/input.md](wrapp/input.md)) is one of:
  - **`.text(String)`**, which a string literal makes, read by the input's
    [kind](glossary.md#kind) exactly as `--input` reads text, so a relative
    `host-relative-path` is from the process's current directory;
  - **`.value(JSONValue)`**, a JSON value as it is;
  - **`.hostRelativePath(URL)`**, an absolute file URL, for an input of kind
    `host-relative-path`;
  - **`.url(URL)`**, for an input of kind `url`.

  A path or URL given is allowed, as the CLI's is
  ([wrapp/input.md § "What it allows"](wrapp/input.md#what-it-allows)).
  One given to an input of another kind is an error naming both.
- **`destination`** is where the app goes, and what may be there: an app with
  the same bundle id (`.sameBundleID`, `--out`'s rule), anything
  (`.anything`, `--force`), or nothing (`.never`). It's checked before the
  first step, so an app there with another id fails the build at once, not
  after it, and checked again when the app is installed. Without one, the
  build ends with the app staged.

## Checking and planning

```swift
let summary = try await wrappa.inspect(fileURL, access: request.access)
let report = try await wrappa.lint(request)
let plan = try await wrappa.plan(request)
```

- **`inspect`** parses and binds a `.wap` file, needing no inputs, so a caller
  can ask only for what a target reads before asking the person: its
  targets, its inputs (name, kind, default, and the targets that may read
  each), and its [signals](glossary.md#signal), each with its data's schema.
  Whether a target reads an input can hang on an `IF` only a plan decides.
  Binding reads modules and asks code instructions for their signatures, so
  it takes `access`. It gives an `Inspection`: `targets` (`nil` for the
  default build, when the top level has something to build, a step or a
  `FROM`, then the `.wap` file's own
  stages), `inputs`, `signals` (each with its schema) and `unplanned`. Each
  of `inputs` has its kind as a schema, its default and `readBy`, the
  targets that reach it when each is planned as `lint` plans, with no
  inputs. `unplanned` holds each target that couldn't be planned so, with
  the problems that stopped it, so a caller knows its signals may be
  missing. Its inputs are every `INPUT`
  the `.wap` file declares: at its top level, in its stages, in their plain
  blocks, and in its `REGISTER` blocks. A `.wap` file that doesn't parse or
  bind throws its problems.
- **`lint`** is `wrappa lint`: its problems, each with a `SourceLocation`
  (file, line, column, and the chain through custom instructions), its
  warnings, and the uses no handler could check without planning
  ([cli.md § "What it checks"](cli.md#what-it-checks)).
- **`plan`** is `wrappa plan`, its result the package's plan value, the
  same the JSON form encodes ([building/planning.md](building/planning.md)).
  It holds its stages and steps, the inputs it read, its signals with their data's
  schemas, what it records (the app's id, name, icon, entitlements and
  executable, and its [launch](glossary.md#launch), none for an app with
  `APP --executable`), its space estimate, and its warnings. Problems are
  thrown. `Plan` is `Decodable`, for reading a recorded one, from its JSON
  form (`wrappa-plan/1`, [building/planning.md § "Its schema"](building/planning.md#its-schema)),
  and never made by a caller. A decoded plan has what the JSON holds but
  a step's `programs`, which aren't read back, and is for reading, not
  building; the JSON doesn't record where the `LAUNCH` is written.
- **`format(_:file:access:)`** is `wrappa fmt`. `file` is the file's path,
  absolute or from the current folder, as the CLI shows it: the notes'
  locations carry it as given, and a relative `REGISTER INSTRUCTION` or
  `USE` path in the text is read from its folder. Before formatting, it
  reads what `access` allows: the modules the file uses and its code
  instructions' signatures, each program asked once, so their lines are
  placed by them; a line whose signature it still can't read keeps its
  spacing, with a `signature-unknown` note
  ([cli.md § "The style"](cli.md#the-style)).
- **A signal's schema** is the JSON form of its `FIELD`s, for a caller to
  check against the shape it expects before building; the order its
  triggers arrive in isn't promised
  ([wrapp/states-and-signals.md § "Its signals"](wrapp/states-and-signals.md#its-signals)).

## Building

The usual form is structured: it runs the build and returns when it ends,
and cancelling the task that called it cancels the build.

```swift
let app = try await wrappa.build(request) { event in
  switch event.kind {
  case .statementStarted: show(event.statement!)
  case .trigger:     follow(event.signal!, event.data!)
  default:           break
  }
}
```

For a build that outlives the task that started it (a window's):

```swift
let build = wrappa.startBuild(request)
for try await event in build.events { … }
build.cancel()
let staged = try await build.result
```

- **The events are the builder's, in one stream, in order**
  ([§ "The builder's events"](#the-builders-events)):
  the same `wrappa build --progress json` prints, each a `BuildEvent` with
  its `kind`, its build's id and its time. A statement's events carry its
  `BuildEvent.Statement`: its keyword, as written, `when`, and its
  `number` and `position`, `nil` for a statement that isn't a step.
- **`events` has one consumer.** A typed view of one signal is a
  transformation of it, chosen instead of the plain stream:
  `build.events.triggers(of: "progress", as: Progress.self)` decodes each
  trigger's data.
- **Nothing that matters is dropped**: every event but `output` is kept
  until it's read. `output` lines are kept up to the newest 10,000, older
  ones dropped with an event saying how many, as a program can write
  without end; `request.outputEvents = false` leaves output to the log
  only. A build runs whether or not anything reads its events.
- **`build.cancel()` is the only way to cancel a started build**: awaiting
  its `result` from a task that's cancelled doesn't cancel it. A cancelled
  build stops its processes as `STOP` does, removes its session stores and
  its staging, releases its locks, and throws `CancellationError`;
  `build.startedFirstStep` says whether it got that far.
- **A sandboxed caller can't build**, as the sandbox a `RUN` runs in can't
  be made inside another ([isolation.md § "RUN's sandbox"](isolation.md#runs-sandbox)):
  `build` throws `.callerIsSandboxed`. `inspect`, `lint`, `plan` and
  `format` work for a `.wap` file whose handlers are all core modules' or
  answered in-process, and throw it when they'd have to ask a program.

### The builder's events

The builder reports what it's doing, each as it happens: each
[statement](glossary.md#statement) the run order reaches, starting and
finishing, a layer restored, a wait for a store's lock. A statement is
named by its stage, its place among the stage's steps if it's a
[step](glossary.md#step), and its line in the `.wap` file, as Docker's
output names one (`#5 [game 3/7] RUN ./install.sh`).

These, and the build's [triggers](glossary.md#trigger), are one stream,
in the order they happen: what `wrappa build --progress json` prints
([cli.md § "Progress"](cli.md#progress)) and a caller reads from a
build's `events`.

| `kind` | When | Its fields, besides `kind`, `build` and `time` |
| --- | --- | --- |
| `build-started` | the build begins, after planning | `format` (`wrappa-events/1`), `target` (a stage's name, or `null` for the default build) |
| `build-finished` | it ends | `outcome` (`succeeded`, `failed` or `cancelled`), `duration` |
| `stage-started` | a stage begins | `stage` |
| `stage-finished` | it ends | `stage`, `outcome` (`built`, `restored`: every step from a layer, `failed` or `cancelled`) |
| `statement-started` | the run order reaches a statement | `statement` (below), `handled-by` (below) |
| `statement-finished` | it's done | `statement`, `outcome` (`ran`, `restored` from a layer, `failed` or `cancelled` for one the build runs; `planned` for one worked out while planning), `decided`, `result`, `duration`, `handled-by` (below) |
| `trigger` | a signal is triggered | `signal` (its name as the target's `.wap` file names it, a module's with its namespace: `wine::busy`), `data` (an object of its fields), `replayed` (`true` for a lasting trigger reported again for a restored layer) |
| `lock-waiting` | a lock is taken by another, and the step waits | `lock` (below), `holder` (as the lock file records it, [wrapp/stores.md § "How a lock is held"](wrapp/stores.md#how-a-lock-is-held)) |
| `lock-taken` | the lock it waited for is its | `lock` |
| `download-progress` | a download goes on, at most once a second for each | `url`, `received` (bytes), `total` (bytes, or `null` when the server doesn't say) |
| `output` | a statement or started process writes a line | `source` (`{"statement": <statement>}`, or `{"process": <its AS name, or null>}`), `stream` (`stdout` or `stderr`), `line` |
| `output-dropped` | lines were dropped for a reader that fell behind ([§ "Building"](#building)) | `source`, `count` |
| `warning` | something worth knowing that isn't an error (a hint not followed, an input given that isn't read) | `message`, `check` (the id of the check that found it, [check-ids.md](check-ids.md); `null` for one the build came across as it ran, such as a hint not followed), `at` (where in a `.wap` file, if anywhere: `file`, `line` and `column`) |
| `signing-started`, `signing-finished` | the app is signed | `identity` (`ad hoc`, or the identity's name) |
| `installed` | a build given a destination put the app there | `path`, `replaced` (`true` when an app was there) |

- **`build`** is the build's id, the same in every event of one build and in
  its log entries; **`time`** an ISO 8601 time with its offset.
- **A `statement`** is `{"keyword": "RUN", "written": "RUN ./install.sh",
  "when": "built", "number": 5, "position": 3, "stage": "game", "of": 7,
  "at": {"file": "app.wap", "line": 12}, "via": [], "planned": "RUN
  ./install.sh"}`, as the plain form writes it: `#5 [game 3/7] RUN
  ./install.sh`, the same fields as a statement in the plan
  ([building/planning.md § "Its schema"](building/planning.md#its-schema)).
  - **`written`** is its line as written, continuation lines joined (a
    block's, its first line); for one a handler's answer made, the line the
    handler gave.
  - **`when`** is `built` for a statement the build runs (a step, a
    `MOUNT`), and `planned` for one worked out while planning: a
    declaration, a `SET`, an `IF`, a `FOR`, an `APP`, a `LAUNCH`, a `USE`,
    a `REGISTER`, a `SIGNAL`, an `ON`, a `TRIGGER`, a `LAYER-HINT`, a
    custom instruction's use.
  - **`number`** counts the build's steps in the run order, from 1, on
    through the [`ON BUILD END`](wrapp/instructions.md#on-build-end) steps, as
    planned, so a step has the same number whether or not layers were
    restored. **`position`** is its place among its stage's steps, of
    **`of`**. A statement that isn't a step has `null` for `number` and
    `position`, and one at the top level with a target, which has no steps,
    `null` for `of` too.
  - **`via`** names the custom instructions it was expanded from,
    outermost first, as the plan's does.
  - **`planned`** is a step's line as planned, its values filled in and
    its paths in full; `null` for a statement that isn't a step.
- **A statement is reported each time the run order reaches it**, but a
  `STAGE`, which has `stage-started` and `stage-finished`, and a step at the
  top level with a target, skipped there as there's no tree, which has no
  effect at all
  ([execution-model.md § "The top level and the tree"](execution-model.md#the-top-level-and-the-tree)).
  A branch not taken isn't reached.
  A statement's closing words (`END`, `ELSE`) belong to it, and have no
  events of their own.
- **A definition's statements are reached only through what uses it**: a
  `SIGNAL`'s body where a step arms the signal, a `REGISTER INSTRUCTION`'s
  where a use expands it, a `REGISTER KIND`'s never (it's a kind's schema).
  A handler block's statements (an unpacker's, a path scheme's, an
  editor's, a command runner's, a mount type's) are part of the step they
  take part in, listed under its `handled-by` in the plan, with no events of
  their own.
- **A `PARAM` is reported where it's given its value**, with that value as
  its `result`, as an `INPUT`'s is. The built file's own are reported as its
  top level starts, each with its default. A custom instruction's are
  reported at each use, after the use's own events and before its body's
  statements. A module's are reported at its first `USE`, with the value the
  `USE` gives or its default. A `SIGNAL`'s are reported just before the
  `statement-started` of the step that arms it, once each time it's armed,
  its `result` the handle's name, or `null` for a `RUN`'s own process. A
  `SIGNAL`'s are never reported for a step restored from a layer, which doesn't run,
  so arms nothing. A command runner's `PARAM`s are listed first
  among its statements in the `RUN`'s `handled-by`, with their values, and
  have no events of their own. A `PARAM` given no value has its default.
- **A statement worked out while planning** has its two events one after
  the other, its outcome `planned`: nothing runs, and they say where in the
  run order it took effect. **`decided`** is what an `IF` decided
  (`taken`, `not taken`, and with more than one branch `branch 2 taken`,
  `ELSE taken` or `no branch taken`) or a `FOR`'s rounds (`2 rounds`).
  **`result`** is what a `CONST`, `STATE` or `SET` came to, when it isn't
  what its expression says as written, and an `INPUT`'s value. Both are
  `null` where they don't apply. An `IF`'s events come before its taken
  branch's statements, which follow them; a branch not taken has none. A
  `FOR`'s body's statements are reported for each round.
- **An `ON`'s body's statements are reported each time it runs**, the
  build's watchers' and code instructions' triggers' included.
- **A custom instruction's use** is reported, then its body's statements,
  each with `via`. **A code instruction's execute step** is a step of its
  own, its `keyword` its statement's instruction as the statement's line
  names it (`INSTALL-FONTS`, `FONTS::INSTALL`), and its `at` the
  statement's line; its use isn't reported apart from its steps. The calls
  its work makes are part of it, with no events of their own: their output
  is the step's
  ([extensions/executable-handlers.md § "When it's built"](extensions/executable-handlers.md#when-its-built)).
- **A statement a handler takes part in** (an unpacker, a path scheme's
  download, a command runner, an editor, a mount type) has, in
  `statement-started`, **`handled-by`**: the names of those handlers as
  [extension-points.md § "Which one is used"](extensions/extension-points.md#which-one-is-used)
  writes them (`["zstd:2"]`). The plain form shows them after the step as
  `# unpacked by zstd:2`. A statement no handler takes part in has none.
  `handled-by` is a key of the event itself, a list of names. A path
  scheme is named only for a download it makes: one that only resolves a
  path to another, or to a file, takes no part. wrappa's own, its `https`
  and its unpacking, are never named.
- **`statement-finished` has `handled-by` too**, for one that was run (one
  restored from a layer has none): every handler that took part, named the
  same way. `statement-started`'s come first, then those chosen only as it
  ran, which `statement-started` can't name: the unpacker of an archive inside
  another, or of one a registered scheme downloads, read only as the step
  unpacks it
  ([extension-points.md § "Which one is used"](extensions/extension-points.md#which-one-is-used)).
- **An end step is named by the stage whose `ON BUILD END` registered it**
  (`null` for a top level's), and positioned among the end steps:
  `position` and `of` count the end steps, in the order they run, not its
  stage's. The end steps have no `stage-started` or `stage-finished` of
  their own.
- **A `TRIGGER`'s `trigger` event follows its `statement-finished`.**
- **A `MOUNT` isn't a step, but the build runs it**: `when` is `built`, and
  its outcome `ran`, `restored`, `failed` or `cancelled`. One that fails
  fails the build naming its line ([wrapp/instructions.md § "MOUNT"](wrapp/instructions.md#mount)).
- **The plan's warnings** (an input given that the target never reads) are
  reported as `warning` events right after `build-started`, before the
  first stage starts.
- **A restored statement is reported as any is**: each step and `MOUNT` a
  restored layer covers has its own events, with the outcome `restored`,
  and a statement worked out while planning among them is `planned` as
  ever. A stage a restored layer covers, which isn't built as nothing
  still to run reads it ([building/layers.md](building/layers.md)), is
  reported the same way, where the run order would have built it: its
  `stage-started`, its statements, each step and `MOUNT` `restored`, and
  its `stage-finished`, `restored`. So a build reports every step in the
  run order, whether it ran or not.
- **A `lock`** is `{"key": "com.example.beneath-a-steel-sky.saves", "shared-by":
  "app-bundle-id", "stores": ["saves"]}`: the lock's key and sharing, which
  say which lock it is ([wrapp/stores.md § "How a lock is held"](wrapp/stores.md#how-a-lock-is-held)),
  with the names of the stores in this build that use it.
- **The list grows**: a reader ignores a `kind` it doesn't know and a field
  it doesn't know, so a later wrappa can add both. A field is never removed
  or given another meaning within one `wrappa-events/1`, which
  `build-started` carries as its `format`.

## Staging

Every build ends with the app complete and signed in a
[staging](glossary.md#staging) folder. It's installed at once when the build
was given a destination, and otherwise when the caller says, so a caller can
build first and ask where to save afterwards. Both `build(_:onEvent:)` and a
started build's `result` give the `StagedApp`: one already installed when the
build had a destination, its `url` the destination's.

- **The staging folder is on the destination's volume** when there's a
  destination, beside it, hidden (`.<app name>.wrappa-staging-<build id>/`),
  so installing is a rename, not a copy of a game; otherwise it's in the
  caches, `~/Library/Caches/wrappa/staging/<build id>/`. The app is built
  where the layers are (its trees in `~/Library/Caches/wrappa/builds/<build id>/`,
  removed when the build ends), then moved into staging: a rename on the
  same volume, or a copy when staging is on another, which the plan's space
  estimate counts for that volume ([building/planning.md § "The space it needs"](building/planning.md#the-space-it-needs)).
  Installing or discarding the app removes its staging folder, so nothing
  is left beside the destination or in the caches.
- **A `StagedApp` owns it**: `install(at:replacing:)` puts the app in place,
  and `discard()` removes it. One dropped without either is removed once
  it's freed, in the background, never on the thread that dropped it; one
  whose process ended first is removed by the next `Wrappa.init`, below. Installing or discarding one that's already been
  installed or discarded is an `invalid-request`.
- **One a crash left is removed** by the next `Wrappa.init`, or the next
  `wrappa build`: each staging folder holds a [lock](glossary.md#lock) while
  its build or `StagedApp` lives, so one whose lock is free is abandoned.
  A staging folder beside a destination is found through an index: each
  build writes the folder's path to
  `~/Library/Caches/wrappa/staging-index/<build id>`, removed with the
  folder. That file is the lock: it's written before either folder is
  made, and held with `flock` for as long as the build or its `StagedApp`
  lives, so the kernel lets go of it however the process ends. Its build's
  `builds/` and `staging/` folders, and the folder it names, go with it; a
  folder in `builds/` or `staging/` with no index entry is abandoned too,
  when it's named as wrappa names a build's (its id, a lowercase UUID) and
  is at least a minute old. An entry that's empty or only a few seconds
  old is left alone, as it may be a build's that hasn't locked it yet.
  Before an abandoned build's folders go, what it left running is stopped
  and the disk images it attached are detached
  ([wrapp/processes-and-mounts.md § "A `RUN`'s processes"](wrapp/processes-and-mounts.md#a-runs-processes)),
  in the background too.
- **`init` removes nothing itself**: the abandoned folders in the caches
  are renamed aside (into `removing/`) and removed in the background. One
  beside a destination is removed in the background with its entry's lock
  held, the entry removed after it, so one a process that ends first
  didn't finish is found again by the next `Wrappa.init`. A process about
  to exit awaits `wrappa.layers.waitForPruning()`, which waits for these
  removals too.

## Installing

```swift
try await staged.install(at: URL(filePath: "/Applications/Beneath a Steel Sky.app"), replacing: .sameBundleID)
```

- **The app is moved in under a hidden name, then swapped into place in one
  step** (`renamex_np`'s `RENAME_SWAP`), so a failure leaves the app that
  was there as it was. On a volume that can't swap, it's `replaceItemAt`,
  which isn't one step: a process that ends during it can leave nothing at
  the destination, the new app still in its hidden staging folder beside
  it, which the next `Wrappa.init` removes. An
  app staged in the caches is first cloned, or copied, beside the
  destination, as the staging folder of a build given one is.
- **A destination whose folder isn't there** has it made.
- **A destination that's a symbolic link is refused** with
  `destination-taken`, whatever `replacing` allows: it's never followed,
  so an app is installed only where the person said. A destination given
  with a trailing slash (`Beneath a Steel Sky.app/`) is read without it,
  so it names the link, not what the link leads to.
- **What may be replaced** is `replacing`'s. `.sameBundleID` replaces only
  an app with the same id (compared ignoring case, as LaunchServices
  compares bundle ids), and anything else there that has no id to match (a
  file, a folder that isn't an app, an app with no id). It refuses an app
  with another id, naming both, as `wrappa build --out` does
  ([cli.md § "wrappa build"](cli.md#wrappa-build)). `.anything` is
  `--force`; `.never` refuses anything there.
- **A failed install leaves the app staged**: `install(at:replacing:)`
  that's refused (`destination-taken`, `app-running`) or fails leaves the
  `StagedApp` as it was, so the caller can install it again once the
  person has quit the app, or discard it. A build given a destination
  that fails at the install removes its staging, as a failed build does,
  leaving what was there as it was.
- **An app that's running is refused**, naming its processes. A process
  counts when its executable is inside the app's bundle, the app's own and
  one it started from inside it (a `wineserver` in `SharedSupport/`) alike.
  It also counts when its first argument that isn't an option is a path
  inside the bundle, as a script is run (`/bin/sh` running an
  `APP --executable` script, named by the script's path). The caller asks the person to quit it. Only the person's own processes are
  seen, as macOS doesn't show another account's executables without root,
  so an app another account is running isn't refused. It's checked before
  the app is moved in beside the destination, and again just before the
  swap; one opened in the moment between is not caught.
- **`wrappa.build(_:onEvent:)` with a `destination` installs too**, as
  `wrappa build --out` does.

## Reading an app

```swift
let info = try AppInfo(at: appURL)
```

`AppInfo` reads a built app and changes nothing: its bundle id, name,
entitlements and executable (wrappa's launcher, or the program
`APP --executable` named), and, for one with wrappa's launcher, the
launcher's revision and its launch's plan format. The entitlements are its
signature's, read with `SecStaticCode`. Given something that isn't an app
(no `Contents/Info.plist`), it throws `invalid-request`. A caller updating an app
reads its own record from it (a file its `.wap` file added) and builds with
the old app's `Contents/` as an input, which its `.wap` file starts a stage
from (`STAGE update FROM ${input.previous}`).

## Failing

A failure is a `WrappaError`:

| `code` | When | Also has |
| --- | --- | --- |
| `problems` | `lint` or `plan` found errors in the `.wap` file, or in what it was given | the problems, with their locations |
| `step-failed` | a step failed, or a started process was ended by its `START --fail-when` signal (its `START` being the step), or the build's signals failed it while a step ran, or between steps (a watcher's data that doesn't fit its `FIELD`s, an `ON` that couldn't run, triggers without end: [wrapp/states-and-signals.md § "Signals"](wrapp/states-and-signals.md#signals)) | the step (its `statement`), its exit code, the last lines of its output; for a `--fail-when`, the signal that triggered |
| `lock-timed-out` | a [lock](glossary.md#lock) wasn't free within the lock wait | the lock, the stores using it, its holder |
| `download-failed` | a download failed, or didn't match its checksum, at every URL it has | `failures`: each URL tried, in order, and why it failed |
| `no-space` | the disk filled | the volume |
| `program-missing` | the program a `LAUNCH` or `APP --executable` names in the app isn't there once the app is built | the path |
| `link-out-of-app` | a symlink in the app leads out of it, which signing would refuse ([cli.md § "Signing"](cli.md#signing)) | the link |
| `special-file` | a special file (a FIFO, a socket, a device) left in a stage's tree, found where the tree is cloned for a stage built `FROM` it, or becomes the app: nothing can copy one, and an app can't hold one | the file, in the tree |
| `signing-failed` | signing a file failed | the file, `codesign`'s message |
| `destination-taken` | the destination holds an app `replacing` refuses, or is a symbolic link | what's there, its bundle id |
| `app-running` | the app to replace is running | its processes |
| `caller-is-sandboxed` | a program would have to run in a sandbox inside the caller's | |
| `tool-failed` | a module's tool failed, or gave back a value its `returns` doesn't take ([Modules' tools](#modules-tools)) | the tool, its error, its last lines |
| `invalid-request` | a call given something it can't take: a store key that breaks the rules, `remove` with a retention not needed or missing ([cli.md § "wrappa store"](cli.md#wrappa-store)), `AppInfo(at:)` given something that isn't an app, a `StagedApp` installed or discarded twice | |
| `store-not-found` | `stores.remove` names a store that isn't there | |
| `store-locked` | `stores.remove` finds a store's lock held: it's left alone, without waiting; its summary names the holder | |
| `store-failed` | reading, making or removing a store failed: its files, or its recorded declaration (one declared otherwise, which a build refuses too) | |

- **`code` is extensible**: a struct of static values, not an enum, as a
  Swift package's public enums are exhaustive for its callers, and a new
  code would break their `switch`. Each code's text is stable, for a
  caller's reports to group by; a caller handling codes keeps a `default`.
- **Every error has a `summary`**, the failure summary the CLI prints, for a
  report to attach.
- **Event kinds are extensible the same way.**

## WrappaRuntime

A small public product, with no planner and no AppKit. It does what a
program running an app must do exactly as wrappa's builds do: find a
[store](glossary.md#store)'s folder
([wrapp/stores.md § "Where each lives"](wrapp/stores.md#where-each-lives)),
check its recorded declaration, and take, hold and release its lock
([wrapp/stores.md § "How a lock is held"](wrapp/stores.md#how-a-lock-is-held)).
wrappa's launcher uses it, and so can a caller's own launcher made an app's
executable with `APP --executable`
([app-runtime.md § "Another executable"](app-runtime.md#another-executable)),
so the part that must match is one implementation.

```swift
import WrappaRuntime

// by its key, retention, sharing and lock, which the program gives itself
// (STORE saves --key=com.example.beneath-a-steel-sky.saves --exclusive)
let saves = try StoreLocation(
  app: bundleID, key: "com.example.beneath-a-steel-sky.saves", retention: .keep, sharedBy: .appBundleID,
  lock: StoreLockKey(key: "com.example.beneath-a-steel-sky.saves", sharedBy: .appBundleID))
// or by its name in the .wap file, looked up in the app's launch.json
let signIn = try StoreLocation(app: appURL, named: "platform::sign-in")
try saves.prepare()   // checks store.json, makes the folders and the link to the lock
let lock = try await StoreLock.take(for: saves, holder: .app(bundleID))
defer { lock.release() }
try saves.complete()  // holding the lock, makes or checks contents/ and store.json
```

- **A store is found by its key, retention, sharing and lock** (the
  lock's key and sharing, or none for a store without `--exclusive`), or
  by its name, which reads them from the app's `launch.json`, where the
  build recorded each store's key and lock as it worked them out
  ([building/planning.md](building/planning.md)). Every app has one, an app
  with `APP --executable` included, so a program needn't repeat a key the
  `.wap` file made from an input or a module's param.
- **`StoreLocation(app:named:)` finds only a recorded store**: one the
  build uses, or one the `.wap` file names with
  [`APP --store`](wrapp/instructions.md#app). Any other name fails,
  saying so, though the store may exist; a program that needs it names it
  on `APP`, or finds it by its key.
- **A name is written as the `.wap` file names the store**: `saves` for one
  of its own, and through a module's namespace for a module's
  (`wine::prefix-data`, `platform::sign-in`), matched against the names
  `launch.json` records
  ([building/planning.md § "Its schema"](building/planning.md#its-schema)).
- **Making a store, and taking its lock**, follow
  [wrapp/stores.md § "How a lock is held"](wrapp/stores.md#how-a-lock-is-held)
  exactly: the order, the link to the lock's file, and the check that the
  link reached it. Making a store shared by app adds the app to the index
  of apps with stores ([wrapp/stores.md § "Where each lives"](wrapp/stores.md#where-each-lives)).
- **Taking a lock for a moment**:
  `StoreLock.tryTakeForAMoment(for:)` tries once to take the lock of a
  store that's there, to read or change what's in it without being its
  holder, as a tool does. It makes the same open and check, empties the
  holder rather than writing it, and makes nothing of the store, so a link
  that's missing, or leads where no file can be made, fails, naming it. The wine
  module's tools take `prefix-data`'s lock this way
  ([modules/wine.md § "Tools"](modules/wine.md#tools)).

## In-process handlers

A caller's own [executable handlers](glossary.md#executable-handler) come
in through a module like anyone's, imported by path, registering a program
([extensions/executable-handlers.md](extensions/executable-handlers.md)).
The caller can also have wrappa answer their asking actions in its own
process, given their WrappaExtensionKit types (`inProcess:`):

- **The handler is split in two**: its code a library, which the caller
  links, and the program at the registered path a thin executable around
  it.
- **Only the asking actions** (`signature`, `describe`, `match`, `resolve`)
  are answered in-process, which
  [extensions/extension-protocol.md § "Processes"](extensions/extension-protocol.md#processes)
  leaves to wrappa. `execute`, `download` and `watch` are sent to the
  program, in a build in the sandbox its needs make, and a built app
  carries the program, so a launch runs it without the caller.
- **The type and the program must be the same code**: each reports an
  implementation revision, the type as its `static var revision` and the
  program in its `hello`'s reply
  ([extensions/extension-protocol.md § "The handshake"](extensions/extension-protocol.md#the-handshake)).
  wrappa answers a request in-process only with a type that serves that
  request's provider and name, whose revision is the program's, and which
  the program's `hello` lists as serving that provider and name, by the
  type's fully qualified Swift name (`serves`). So the program is always
  started, for its `hello`. A type with no revision,
  another one, or one the program doesn't list (as an unpacker, editor or
  command runner has no name to tell it by) is passed over, and the
  program is asked instead. A program not built on the kit lists none, so
  it's always asked.
- **In-process answers are trusted, not sandboxed**: they run outside the
  planning sandbox, so wrappa checks what they declare (needs, downloads,
  calls) against `access` as it checks a program's, but can't stop what
  their code reads. It's for a caller's own handlers, never a third
  party's.

## Stores and layers

```swift
let stores = try await wrappa.stores.list()      // key, retention, its app or shared by key, size, locked
try await wrappa.stores.remove(key: "com.example.platform.sign-in.alice", sharing: .shared)
try await wrappa.stores.remove(key: "com.example.beneath-a-steel-sky.saves", sharing: .app("com.example.beneath-a-steel-sky"), retention: .keep)
// sharing: .app(id), .allApps (every app in the index) or .shared; retention only when two stores share the key
try await wrappa.layers.prune(.standard)          // how many it removed; never one a build is using
try await wrappa.layers.removeAll()
await wrappa.layers.waitForPruning()              // the pruning builds started, finished
```

As `wrappa store` and `wrappa clean layers` ([cli.md](cli.md)).

## Modules' tools

```swift
let shadows = try await wrappa.modules.runTool("shadows", of: .core("wine"),
                                               arguments: [.hostRelativePath(appURL)], options: [:])
// a JSON value, checked against the tool's `returns`
let signOut = try await wrappa.modules.runTool("sign-out", of: .path(platformModuleURL),
                                               params: ["account": "alice"], arguments: [], options: [:])
let tools = try await wrappa.modules.tools(of: .path(platformModuleURL))   // [ModuleTool], needing no params
let audit = try await wrappa.modules.runTool("audit", of: .path(moduleURL, access: .init(paths: [toolsURL])),
                                             commandLine: ["--verbose", "Notepad++.app"],
                                             currentFolder: URL.currentDirectory())
```

As `wrappa module` ([cli.md § "wrappa module"](cli.md#wrappa-module)): a
module's [tool](glossary.md#tool), run outside any build, unsandboxed,
given the module's params (`params:`), and its arguments and options, which are checked against its signature,
returning the value it gives back
([extensions/extension-points.md § "REGISTER TOOL"](extensions/extension-points.md#register-tool)).
A module by path may be given `access:`, the paths it may read, as a
build's `access` gives them. They allow the handlers it registers, and
any module it uses ([isolation.md § "Paths outside the app"](isolation.md#paths-outside-the-app)),
so a tool registered without `--checksum` can run. `.core(_:)` needs
none, as a core module's are part of wrappa. It's `wrappa module`'s
`--allow-path`.

- **What it's given** is `BuildRequest.InputValue`s, as an input's value
  is: params by name, arguments in order, options by name. Or
  `commandLine:`, the words after the tool's name parsed by its signature
  as `wrappa module` parses them, a relative path made absolute from
  `currentFolder`.
- **`tools(of:)`** gives each tool's name, its options' and arguments'
  schemas, its `returns`, and `help`, the usage `wrappa module <module>
  <tool> --help` prints. It finds them as `wrappa module` does, so it
  needs none of the module's params.
- **What doesn't match the signature fails before the tool runs**, with
  `invalid-request`: a tool the module doesn't have, an unknown or
  missing param, an option or argument that isn't the tool's or isn't of
  its kind. A tool that fails, or gives back a value its `returns`
  doesn't take, fails with `tool-failed`.

## Highlighting

```swift
let spans = Wrappa.highlight(text, as: .file)        // a whole .wap file
let line = Wrappa.highlight(event.written, as: .statement)
for span in spans { colour(span.line, span.column, span.length, as: span.scope.rawValue) }
```

`Wrappa.highlight(_:as:)` is how wrappa colours Wrapp, in `wrappa build
--progress tty` and its language server: the text's parts, each a
`HighlightSpan` (its `line` and `column`, a
[place](glossary.md#place) counted in Unicode scalars, its `length`, in
scalars too, and its `scope`), in order, none overlapping and none spanning
lines. A span's `scope` is a `HighlightScope`, whose raw value is its
TextMate scope name ([language-support.md § "What's highlighted"](language-support.md#whats-highlighted)).
Text no span covers isn't coloured.

- **`.file`** reads a whole `.wap` file, each statement in its context, by
  its own `REGISTER INSTRUCTION` blocks' signatures.
- **`.statement`** reads one statement as an event gives it (`written`): a
  block's first line alone, with no body or `END`, isn't a problem.
- **It reads the text alone**: no file, module or handler, so it's
  synchronous and never runs a program. Text that doesn't parse is
  coloured as far as it does.

`Wrappa.lintSyntax(_:file:)` gives the syntax's problems and warnings in a
`.wap` file's text, as `lint` reports them, a `LintReport` with no
unchecked uses, reading nothing else either: what a code editor shows as
it's typed, before a full `lint`.

## Where it lives

The package's public products are `Wrappa` (everything above but the
runtime), `WrappaRuntime`, `WrappaExtensionKit`, one for each core module,
and the libraries a core module is built on, where a caller's own launcher
needs them too.

**`WrappaExtensionKit`** is what an executable handler written in Swift
links, and only it: its package depends on wrappa's by URL, and the kit
depends on none of wrappa's other targets, and on Foundation alone
([extensions/executable-handlers.md § "WrappaExtensionKit"](extensions/executable-handlers.md#wrappaextensionkit)).
A caller's [in-process handlers](#in-process-handlers) are its types.

For Wine there are two, each plain Swift that knows nothing of `.wap` files,
depending on none of wrappa's other targets and named without "wrappa"
([modules/wine.md § "The libraries"](modules/wine.md#the-libraries)):

- **`WineKit`** manages Wine in general (prefixes, running programs,
  shutting Wine down, the registry, drives, the disk image), with no
  AppKit. The wine module adapts it, and a caller's own launcher uses it
  directly, opening a [Wine session](glossary.md#wine-session) through the same code the module's
  launch half runs, given the stores' folders, whose locks it holds
  through `WrappaRuntime`
  ([modules/wine.md § "A caller's own launcher"](modules/wine.md#a-callers-own-launcher)).
- **`WineHostKit`** depends on `WineKit` and adds Wine's
  [host mode](glossary.md#host-mode), which shows a program's windows as
  the app's own, with AppKit. The wine module never links it; a caller's
  own launcher does. Its service, `WineHostService`, is what Wine's
  Mac driver connects to, and its host, `WineWindowHost`, shows the
  windows; the protocol's header comes with it, as the C module
  `WineHostProtocol`, whose structs its messages carry
  ([*A program's windows in the app's own*](../Sources/WineHostKit/WineHostKit.docc/HostMode.md), `WineHostKit`'s article).

For Rosetta there's one, the same kind of library
([modules/rosetta.md § "A caller's own launcher"](modules/rosetta.md#a-callers-own-launcher)):

- **`RosettaKit`** checks whether this Mac can run x86_64 code, opens the
  rosetta module's helper through Launch Services to have macOS offer
  Rosetta, and waits until it's installed, with no AppKit.

Each core module is a product named for it: **`WrappaRosetta`**, whose
`Rosetta` is given in `coreModules:`, and **`WrappaWine`**, whose `Wine`
brings `Rosetta`.

The launcher an
app gets is built by wrappa's release and ships compiled in the `Wrappa`
product, so a caller adds nothing to its own build for it
([implementation-notes.md § "The package's layers"](implementation-notes.md#the-packages-layers)).

**It needs macOS 15 or later**, and so does every app it builds, as each
carries its launcher.
