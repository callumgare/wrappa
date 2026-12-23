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
| `wrappa lsp`, and `--reporter pretty`'s colours | `Wrappa.highlight(_:as:) -> [HighlightSpan]` and `Wrappa.lintSyntax(_:file:)`, with `lint` given the editor's text as `request.text` and `format` ([Highlighting](#highlighting)) |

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
- **An input's value** ([INPUT](wrapp/instructions/input.md)) is one of:
  - **`.text(String)`**, which a string literal makes, read by the input's
    [kind](glossary.md#kind) exactly as `--input` reads text, so a relative
    `host-relative-path` is from the process's current directory;
  - **`.value(JSONValue)`**, a JSON value as it is;
  - **`.hostRelativePath(URL)`**, an absolute file URL, for an input of kind
    `host-relative-path`;
  - **`.url(URL)`**, for an input of kind `url`.

  A path or URL given is allowed, as the CLI's is
  ([INPUT § "What it allows"](wrapp/instructions/input.md#what-it-allows)).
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
  thrown. Its JSON form (`wrappa-plan/1`,
  [building/planning.md § "Its schema"](building/planning.md#its-schema))
  lists each statement once, as written and as `fmt` lays it out, and
  each run of one in the run order, with its values. `Plan` is
  `Decodable`, for reading a recorded one, from that form, and never made
  by a caller. A decoded plan has what the JSON holds, as the JSON has
  it: its files, statements and runs, each step's own fields as JSON on its
  run. It has no stages or steps, which only planning makes, so it's for
  reading, not building.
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

> **Not yet supported:** building from an app that runs in the App Sandbox.
> A step's sandbox is made with `sandbox-exec`, which can't run inside
> another sandbox.

```swift
let app = try await wrappa.build(request) { event in
  switch event.kind {
  case .statementReached: show(event.run!)
  case .signalTriggered:  follow(event.signal!, event.data!)
  default:                break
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
  the same `wrappa build --reporter json` prints, each a `BuildEvent` with
  its `kind`, its build's id and its time. The first after
  `build-started` is `build-planned`, which carries the plan's JSON, a
  `JSONValue`, as `wrappa plan --format json` prints it. Every event about
  a statement after it carries its `run`, the id of a run in that JSON's
  run order, where a caller looks up its statement and values.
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

The builder reports what happens to each part of its
[plan](glossary.md#plan), as it happens. Planning sends the plan once
(`build-planned`). After it, each event about a statement names the run
it's about by its id, `run`, which the plan's `run-order` lists with its
[statement](glossary.md#statement), the block it's in and its values
([building/planning.md § "The run order"](building/planning.md#the-run-order)).
A reader draws a row when the build reaches a run, looking the run and its
statement up in the plan, so rows come in run order, live.

These, and the build's [triggers](glossary.md#trigger), are one stream,
in the order they happen: what `wrappa build --reporter json` prints
([cli.md § "Progress"](cli.md#progress)) and a caller reads from a
build's `events`. The format is `wrappa-events/1`, and every event fits
its JSON Schema,
[`wrappa-events-1.schema.json`](building/wrappa-events-1.schema.json).

| `kind` | When | Its fields, besides `kind`, `build` and `time` |
| --- | --- | --- |
| `build-started` | first, before planning | `format` (`wrappa-events/1`), `wrappa` (its `version` and `revision`), `file` (the `.wap` file as given), `target` (a stage's name, or `null` for the default build), `inputs` (those given, not defaults), `cache` (the build's cache policy, as `--cache` names it: `all` or `off`), `out` (the destination's path, or `null`) |
| `build-planned` | planning is done | `plan`: the plan's JSON, as `wrappa plan --format json` prints it ([building/planning.md § "Its schema"](building/planning.md#its-schema)), in Swift too, a `JSONValue` |
| `statement-reached` | the build reaches a run | `run`, `ends` (whether a `statement-ended` follows), `unchanged`, `cache-miss-reason` (on a step that runs), `handled-by` (on a step or a `MOUNT` that runs: those known before it runs) |
| `statement-ended` | a run that runs something (a step, a `MOUNT`, `UNMOUNT`, `START`, `STOP` or `WAIT`), or one whose body has runs, after them (a `STAGE`, an `IF`, a `FOR`, a `LAYER-HINT`, a custom or code instruction's use, a `USE`) | `run`, `outcome` (`ran`, `restored`, `failed` or `cancelled`), `duration`, `handled-by` (on a step or a `MOUNT` that ran: every handler that took part), `error` |
| `layer-restoring-started`, `layer-restoring-finished` | a [layer](glossary.md#layer) is restored | `run`; on a finish, `outcome`, `duration`, `error`, and `size` when the layer store knows it without walking the tree |
| `layer-keeping-started`, `layer-keeping-finished` | a layer is kept, after a step, or once nothing is alive after it, or at a block's end | as restoring's, and `after` (the run of the step whose result it holds, when it's kept later than that step's end) |
| `output` | a run, or a process a `START` began, writes a line | `run`, `process` (a started process's `AS` name, absent for the run's own output), `stream` (`stdout` or `stderr`), `line` |
| `output-dropped` | lines were dropped for a reader that fell behind ([§ "Building"](#building)) | `run`, `process`, `count` |
| `process-ended` | a process a `START` began ends: when it ends, before the `statement-ended` of the `STOP` or `WAIT` that ended it, and at the latest before its stage's or the build's end | `run` (the `START`'s), `process` (its `AS` name, or, without one, its command's first word), `outcome` (`exited`: status 0, by itself or at a `WAIT`; `stopped`: by a `STOP`, or at its stage's or the build's end; `failed`: a non-zero status, or a signal not wrappa's), `exit-code` (when it exited), `signal` (its name, such as `SIGKILL`, when a signal not wrappa's ended it), `duration`, `error` (on `failed`) |
| `warning` | the build comes across something worth knowing that isn't an error, such as a hint not followed | `statement`, `run`, `at`, `message` |
| `signal-triggered` | a signal is triggered | `run`, `signal`, `data`, `by`, `replayed` ([Triggers](#triggers)) |
| `download-started` | a step starts a download | `run`, `url` (the first it tries, when it has several) |
| `download-progress` | it goes on, at most once a second for each | `run`, `url` (the one it's downloading from), `received` (bytes), `total` (bytes, or `null` when the server doesn't say) |
| `download-finished` | it ends | `run`, `url` (the one that served it, or, when it failed, the last tried), `outcome`, `size` (when it succeeded), `duration`, `from-cache`, `unpacked` (the seconds unpacking took, when it unpacked), `error` |
| `lock-waiting` | a [lock](glossary.md#lock) another holds: a store's, or a download another build is making | `run`, `lock`, `holder` ([Locks](#locks)) |
| `lock-taken`, `lock-given-up` | the wait ends | `run`, `lock`; on giving up, `reason` (`timed-out` or `cancelled`) |
| `signing-started`, `signing-finished` | the app is signed, after the last step | on a start, `identity` (`ad hoc`, or the identity's name); on a finish, `outcome`, `duration`, `error` |
| `installing-started`, `installing-finished` | a build given a destination puts the app there: moved beside it (a copy, on another volume), then renamed into place | on a start, `path`, `copies` (whether it's copied to another volume), `replaced` (`true` when an app is there); on a finish, `outcome`, `duration` (both parts), `error` |
| `build-finished` | last; at once when planning fails | `outcome` (`succeeded`, `failed` or `cancelled`), `duration`, `steps` (how many `ran`, were `restored`, `failed` and were `cancelled`), `error` |

- **`build`** is the build's id, the same in every event of one build and in
  its log entries; **`time`** an ISO 8601 time with its offset.
  **`duration`** is in seconds.
- **A field that doesn't apply is absent**, never `null`. `null` is a
  value meaning none where a field has it: `target`, `out`, `total`, a
  `signal-triggered`'s `run`.
- **`steps`** counts each step once, by how it ended: `ran` (and
  succeeded), `restored`, `failed` or `cancelled`. A `MOUNT`, `START` or
  the like isn't counted, as it isn't a step.
- **The list grows**: a reader ignores a `kind` it doesn't know and a field
  it doesn't know, so a later wrappa can add both. A field is never removed
  or given another meaning within one `wrappa-events/1`, which
  `build-started` carries as its `format`.

#### Runs reached and ended

- **Every run in the plan's `run-order` gets `statement-reached`** when the
  build reaches it, and `build-end`'s runs too, in the order the build
  reaches them. **`ends`** is `true` when the run runs something or has
  runs in its body, and then its `statement-ended` follows. One with
  `ends: false` has nothing to run, and nothing follows it: a statement
  worked out while planning, an `ON` (it starts listening), a block with
  no run in it (an `IF` with no branch taken, an empty `FOR`).
- **Nesting is the plan's**: each run's `in`. The run `in` names has had
  its `statement-reached` already, and its `statement-ended`, if it has
  one, comes after. So a block's `statement-reached` and `statement-ended`
  bracket its body's events, and its end and its time are its
  `statement-ended`. A `USE` whose module's statements run in it brackets
  them so, and a `SIGNAL`'s `PARAM`s come after the `statement-reached` of
  the step that arms it, before its `statement-ended`.
- **`unchanged`** is `true` when an earlier build reached the run in the
  same planned form, after the same statements worked out while planning,
  and every step before it in its chain (its stage, and the stages it's
  built `FROM`) was restored; a step is `unchanged` when it's restored
  ([building/layers.md](building/layers.md)). With `--cache off`, nothing
  is.
- **A restored step has `statement-ended` too**, its outcome `restored`
  and its duration 0. Each step and `MOUNT` a restored layer covers is
  reached and ended so. The restore itself (`layer-restoring-*`) is on the
  run of the step whose layer is restored. It comes as the build reaches
  that step's stage, before the stage it's built `FROM` and the statements
  written before it, so before every run it restores is reached; one found
  partway through a stage, as a key is worked out when built, comes before
  the `statement-reached` of the first step it covers. Only a layer that's
  restored makes its runs `restored` and its lasting triggers `replayed`. A restore
  that fails ends `failed`, the steps it covered then run instead, and a
  `warning` says the layer couldn't be restored. A stage a restored layer
  covers, which isn't built as nothing still to run reads it
  ([building/layers.md](building/layers.md)), is reported where the run
  order would have built it, its runs reached and ended `restored`, with
  no layer events of its own. So a build reports every run in the plan,
  whether it ran or not.
- **A block's `outcome`** is `failed` when a run in it failed,
  `cancelled` when the build was cancelled while it ran, `restored` when
  every step in it was restored, and `ran`
  otherwise, a block with no step that ran or was restored included (an
  `IF` whose branch holds only a `TRIGGER`).
- **A step's `duration` is its run alone**, waiting for what it left
  running included
  ([wrapp/processes-and-mounts.md § "A `RUN`'s processes"](wrapp/processes-and-mounts.md#a-runs-processes)).
  Keeping its layer is reported apart (`layer-keeping-*`, on the step's
  run), and counts toward its block's `duration`, as restoring a layer
  found partway through the block does (a stage's layer is restored before
  its `STAGE` is reached, so not in its `duration`). A layer that can't be kept as the step ends, as a process is alive
  or a mount in place ([building/layers.md](building/layers.md)), is kept
  once nothing is, with `after` naming the step. It's reported on the run
  at whose end that is: the `STOP`, `WAIT` or `UNMOUNT`, after its
  `statement-ended`, or the block, before its.
- **A `MOUNT` isn't a step, but the build runs it**: it's ended as a step
  is, its outcome `ran`, `restored`, `failed` or `cancelled`. One that fails
  fails the build naming its line ([wrapp/instructions.md § "MOUNT"](wrapp/instructions/mount.md)).
  Its `handled-by` names its mount type when that's a registered handler's
  ([Handlers a step uses](#handlers-a-step-uses)).
  So are an `UNMOUNT`, a `START`, a `STOP` and a `WAIT`. A `START` ends once
  its process has started (with `--ready-when`, once it's ready). The
  process's own end is its `process-ended`, which every started process
  has, as wrappa stops what's still alive at its stage's end, at a failure
  and when the build is cancelled.
- **The plan's warnings are in the plan**, not reported again. A
  `warning` event is one the build comes across as it runs. Its
  `statement` is the statement it's about, when it's about one, and `run`
  the run too, when it's about one run rather than what's written; `at` is
  where that's written, if anywhere. It has no check id: only planning's
  warnings, the plan's, have one ([check-ids.md](check-ids.md)).

#### Every run is in the plan

The build reports nothing the plan doesn't hold, so a reader never meets
a run it can't look up.

- **An unpacker chosen while building is part of its step**, named in its
  `handled-by` ([Handlers a step uses](#handlers-a-step-uses)).
- **A step whose key is worked out when built** is reached when its key is
  known. When that key lets the build restore a later layer than it found
  before, the restore is reported on the run of the step that layer was
  kept after, and the steps it covers are `restored`.
- **What the build's processes do** is reported on the run that started
  them: a `START`'s, for a started process's output and the triggers of
  the signals watching it. What a mount type's remove steps write is
  reported on the `UNMOUNT`'s run, or, for a mount removed at its stage's
  end, on its `MOUNT`'s.

#### Why a step ran

`cache-miss-reason` says why a step ran rather than being restored. It's on
the first step of its chain that ran (a step after it ran because it did).
That's past any that ran with their own key unchanged and keep no layer,
such as an `ADD` ([building/layers.md § "Why a step ran"](building/layers.md#why-a-step-ran)).
It's also on a stage's first step that ran because the stage or folder it's
built `FROM` changed. It's never on a restored step, a statement worked out while
planning, a build with `--cache off`, or a build with nothing to compare
to. How it's found is in [building/layers.md](building/layers.md).

| `kind` | When |
| --- | --- |
| `changed`, with `differs` | an earlier build ran another key after the same key before it: the step, or something it reads, changed |
| `new` | no earlier build ran a step after the same key before it, though one reached that key; or the step it ran there is a different step |
| `pruned` | its key is the one an earlier build ran, and a layer is kept after it, but the cache no longer holds that layer |
| `from`, with `stage` or `folder` | a stage's first step that ran because a step of the stage it's built `FROM` ran with a key no earlier build had, or because the folder it's built `FROM` holds something else |
| `always`, with `reason` (`session-store`, `known-when-built`) | it can never be restored: it writes a session store, or what it downloads is known only when built |

Each of `differs` is `{"input", "name"?, "before"?, "after"?}`. `input` is the
part of the key that differs: `text`, `source`, `store`, `program`, `path`,
`alive`, `unpacker` or `revision`. `name` is what it is, where there's one
to give: a path, an input's or store's name, a `${…}`'s expression.
`before` and `after` are its values where there are values to read (text,
a `${…}`'s value), never a hash. Each is absent where there's
nothing to give.

#### Every start has its finish

Every `*-started` has its `*-finished`, whatever happens, so a reader never
leaves a note of something going on. Its `outcome` is `succeeded`, `failed`
(with `error`) or `cancelled`. A wait for a lock ends with `lock-taken` or
`lock-given-up`. A cancelled build ends what it had started, then each
block still open, innermost first, each `cancelled`, then itself.

#### An error

A failed `statement-ended`, a failed `*-finished` and a failed
`build-finished` carry `error`, the [`WrappaError`](#failing) as JSON. A
block that failed because a run in it did carries none: that run's
`statement-ended` has it.

```json
{
  "code": "step-failed",
  "message": "Exited with status 1",
  "run": 28,
  "statement": 31,
  "at": {"file": "app.wap", "line": 46, "column": 5},
  "exit-code": 1,
  "last-lines": ["Hunk #1 FAILED at 214.", "1 out of 1 hunk FAILED -- saving rejects to file sky.dnr.rej"]
}
```

- **`code`** is its [code](#failing), **`check`** the id of the check it
  has, when it has one ([check-ids.md](check-ids.md)), most step failures
  having none, and **`message`** what went wrong there
  (`Exited with status 1`), which doesn't name the step, as its place says
  where. `WrappaError`'s `summary`, which the CLI prints, does, by its
  keyword and where it's written: `RUN (app.wap:46) failed: exited with status 1`.
- **Where it happened**, when it happened somewhere: `run`, `statement`
  and `at`, so a reader needs no plan to say where.
- **What else it knows**, where it applies: `problems` (planning's, each
  `{"check", "severity", "at"?, "message"}`, printed as `lint` prints
  them; `at` is absent for one about no place in a file), `failures` (a download's, each `{"url", "reason"}`, in the order
  tried), `exit-code`, `last-lines`, and `lock` and `holder` (the lock it
  waited for and its holder, as `lock-waiting` has them). What else a
  [code](#failing) has beyond these is in its `message` only.
- **A planning failure** has no plan: `build-finished` follows
  `build-started` at once, its `error` the `problems`.

#### Triggers

`signal-triggered` is a [signal](glossary.md#signal) triggered
([wrapp/states-and-signals.md § "Following a build"](wrapp/states-and-signals.md#following-a-build)):

- **`signal`** is its name as the target's `.wap` file names it, a module's
  with its namespace (`wine::busy`). **`data`** is an object of its fields.
- **`run`** is where it happened: the `TRIGGER`'s run, or, for one an
  `ON` made, the run of what the `ON` heard (a `TRIGGER`, a `SET`). A
  watcher's is the run whose process it watches, otherwise the step
  running, or `null` when nothing is.
- **`by`** says what caused it:
  - `{"trigger": <id>}`, a `TRIGGER`, by its statement's id;
  - `{"on": <id>, "trigger": <id>}`, an `ON` that heard another trigger or
    a state's change (a `SET`), and the `TRIGGER` in its body;
  - `{"watcher": <id>}`, a watcher: the `SIGNAL` it's declared in, or the
    `ON` it's written in place in;
  - `{"handler": <run>}`, a code instruction's handler, sending `trigger`
    as it works, by the run of its use.
- **`replayed`** is `true` for a lasting trigger reported again for a
  restored layer, and for what an `ON` triggered on hearing it.
- **A `TRIGGER`'s `signal-triggered` follows its `statement-reached`.**

#### Locks

- **A `lock`** is the lock's `kind`, `store` or `download`, and its `key`.
  A store's lock has its sharing (`shared-by`) and the names of the
  stores in this build that use it (`stores`), which say which lock it is
  ([wrapp/instructions/lock.md](wrapp/instructions/lock.md)).
  A download's key is its checksum
  ([building/caching.md § "The download cache"](building/caching.md#the-download-cache)).
- **A `holder`** is the holder the lock's file records,
  `{"pid", "kind", "app", "name"?, "since"}`: the process holding it, `build`
  or `app`, the id of the app being built or run, the app's name when the
  holder knows it, and when it took the lock, written as RFC 3339 does
  (`2026-12-01T10:00:00+11:00`).
  It's absent when the file records none.

#### Handlers a step uses

- **A step a handler takes part in** (an unpacker, a path scheme's
  download, a command runner, an editor, a mount type) has
  **`handled-by`**: the names of those handlers as
  [extension-points.md § "Which one is used"](extensions/extension-points.md#which-one-is-used)
  writes them (`["zstd:2"]`). It's a list of names, where the plan's
  `handled-by` is a list of objects. A step no handler takes part in has
  `[]`.
  A path scheme is named only for a download it makes: one that only
  resolves a path to another, or to a file, takes no part. wrappa's own,
  its `https` and its unpacking, are never named.
- **`statement-reached`'s are those known before it runs.**
  `statement-ended`'s, for one that was run (a restored one has none), are
  every handler that took part: `statement-reached`'s first, then those
  chosen only as it ran. Those are the unpacker of an archive inside
  another, or of one a registered scheme downloads, read only as the step
  unpacks it
  ([extension-points.md § "Which one is used"](extensions/extension-points.md#which-one-is-used)).
- **A code instruction's calls are part of its execute step**, with no
  runs of their own: their output is the step's
  ([extensions/executable-handlers.md § "When it's built"](extensions/executable-handlers.md#when-its-built)).

#### Examples

From a build of the example in
[building/planning.md § "An example"](building/planning.md#an-example),
whose runs these name, with only its icon changed since the build before,
except where an example says otherwise. Every event has `build` and `time`,
left out here after the first.

**The start.** `build-planned`'s `plan` is that example's.

```json
{
  "kind": "build-started",
  "build": "6f1c2e0a-8d4b-4c1e-9a7f-2b3c4d5e6f70",
  "time": "2026-12-19T10:42:00.000+11:00",
  "format": "wrappa-events/1",
  "wrappa": {"version": "0.4.0", "revision": "3f9ac21e"},
  "file": "app.wap",
  "target": "game",
  "inputs": {"edition": "cd"},
  "cache": "all",
  "out": "/Users/you/Games/Beneath a Steel Sky.app"
}
```

**A statement with nothing to run, the restore, and a step run again with
its key unchanged.** Stage `scummvm`'s layer, kept after run 14 at its end
as `game` is built `FROM` it, is restored as the build reaches that stage,
before any of the runs it restores is reached.
Run 16, an `ADD`, which keeps no layer, runs again, with no reason, its
download from the download cache:

```jsonl
{"kind": "statement-reached", "run": 10, "ends": false, "unchanged": true}
{"kind": "layer-restoring-started", "run": 14}
{"kind": "layer-restoring-finished", "run": 14, "outcome": "succeeded", "duration": 0.41}
{"kind": "statement-reached", "run": 11, "ends": true, "unchanged": true}
{"kind": "statement-reached", "run": 12, "ends": false, "unchanged": true}
{"kind": "statement-reached", "run": 13, "ends": false, "unchanged": true}
{"kind": "statement-reached", "run": 14, "ends": true, "unchanged": true}
{"kind": "statement-ended", "run": 14, "outcome": "restored", "duration": 0}
{"kind": "statement-ended", "run": 11, "outcome": "restored", "duration": 0.002}
{"kind": "statement-reached", "run": 15, "ends": true, "unchanged": true}
{"kind": "statement-reached", "run": 16, "ends": true, "unchanged": false, "handled-by": []}
{"kind": "download-started", "run": 16, "url": "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip"}
{"kind": "download-finished", "run": 16, "url": "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip", "outcome": "succeeded", "size": 41600000, "duration": 0.0, "from-cache": true, "unpacked": 3.02}
{"kind": "statement-ended", "run": 16, "outcome": "ran", "duration": 3.02, "handled-by": []}
```

**The step that changed, in an `IF`'s branch**, with why it ran. The `IF`
comes after run 16 ran in its chain, so it isn't unchanged:

```jsonl
{"kind": "statement-reached", "run": 17, "ends": true, "unchanged": false}
{"kind": "statement-reached", "run": 18, "ends": true, "unchanged": false, "handled-by": [], "cache-miss-reason": {"kind": "changed", "differs": [{"input": "source", "name": "icon.icns"}]}}
{"kind": "statement-ended", "run": 18, "outcome": "ran", "duration": 0.061, "handled-by": []}
{"kind": "statement-ended", "run": 17, "outcome": "ran", "duration": 0.063}
```

**An `ON` reached, a `FOR`'s first round, a step's output, keeping its
layer, and triggers.** The second trigger is the `ON`'s, hearing the
first:

```jsonl
{"kind": "statement-reached", "run": 19, "ends": false, "unchanged": false}
{"kind": "statement-reached", "run": 20, "ends": true, "unchanged": false}
{"kind": "statement-reached", "run": 21, "ends": true, "unchanged": false, "handled-by": []}
{"kind": "statement-ended", "run": 21, "outcome": "ran", "duration": 0.052, "handled-by": []}
{"kind": "statement-reached", "run": 22, "ends": true, "unchanged": false, "handled-by": []}
{"kind": "output", "run": 22, "stream": "stdout", "line": "patching file sky.dnr"}
{"kind": "statement-ended", "run": 22, "outcome": "ran", "duration": 1.381, "handled-by": []}
{"kind": "layer-keeping-started", "run": 22}
{"kind": "layer-keeping-finished", "run": 22, "outcome": "succeeded", "duration": 0.9, "size": 1048576}
{"kind": "statement-reached", "run": 23, "ends": false, "unchanged": false}
{"kind": "signal-triggered", "run": 23, "signal": "patched", "data": {"patch": "subtitles"}, "by": {"trigger": 32}, "replayed": false}
{"kind": "signal-triggered", "run": 23, "signal": "announced", "data": {"patch": "subtitles"}, "by": {"on": 29, "trigger": 28}, "replayed": false}
```

**A code instruction's use**, a block whose statement runs in it:

```jsonl
{"kind": "statement-reached", "run": 34, "ends": true, "unchanged": false}
{"kind": "statement-reached", "run": 35, "ends": true, "unchanged": false, "handled-by": []}
{"kind": "statement-ended", "run": 35, "outcome": "ran", "duration": 0.3, "handled-by": []}
{"kind": "statement-ended", "run": 34, "outcome": "ran", "duration": 0.31}
```

**A download, in a first build, waiting for another build making it:**

```jsonl
{"kind": "download-started", "run": 16, "url": "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip"}
{"kind": "lock-waiting", "run": 16, "lock": {"kind": "download", "key": "sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593"}, "holder": {"pid": 4121, "kind": "build", "app": "com.example.beneath-a-steel-sky", "since": "2026-12-19T10:41:12+11:00"}}
{"kind": "lock-taken", "run": 16, "lock": {"kind": "download", "key": "sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593"}}
{"kind": "download-finished", "run": 16, "url": "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip", "outcome": "succeeded", "size": 41600000, "duration": 2.5, "from-cache": true, "unpacked": 3.02}
```

**A store's lock, given up** when the build is cancelled, were `fc-cache`
(run 33) to mount a cache store, `font-cache`, while the app holds it:

```jsonl
{"kind": "lock-waiting", "run": 33, "lock": {"kind": "store", "key": "com.example.beneath-a-steel-sky.font-cache", "shared-by": "app-bundle-id", "stores": ["font-cache"]}, "holder": {"pid": 3870, "kind": "app", "app": "com.example.beneath-a-steel-sky", "name": "Beneath a Steel Sky", "since": "2026-12-19T09:15:40+11:00"}}
{"kind": "lock-given-up", "run": 33, "lock": {"kind": "store", "key": "com.example.beneath-a-steel-sky.font-cache", "shared-by": "app-bundle-id", "stores": ["font-cache"]}, "reason": "cancelled"}
```

**A step that fails**, its block, then the build:

```jsonl
{"kind": "statement-ended", "run": 28, "outcome": "failed", "duration": 0.31, "handled-by": [], "error": {"code": "step-failed", "message": "Exited with status 1", "run": 28, "statement": 31, "at": {"file": "app.wap", "line": 46, "column": 5}, "exit-code": 1, "last-lines": ["Hunk #1 FAILED at 214."]}}
{"kind": "statement-ended", "run": 20, "outcome": "failed", "duration": 5.03}
{"kind": "statement-ended", "run": 15, "outcome": "failed", "duration": 11.31}
{"kind": "build-finished", "outcome": "failed", "duration": 11.92, "steps": {"ran": 7, "restored": 1, "failed": 1, "cancelled": 0}, "error": {"code": "step-failed", "message": "Exited with status 1", "run": 28, "statement": 31, "at": {"file": "app.wap", "line": 46, "column": 5}, "exit-code": 1, "last-lines": ["Hunk #1 FAILED at 214."]}}
```

**A build cancelled while a step's layer is kept**, the step having
ended `ran`: what it had started, each open block, then the build.

```jsonl
{"kind": "layer-keeping-finished", "run": 22, "outcome": "cancelled", "duration": 0.4}
{"kind": "statement-ended", "run": 20, "outcome": "cancelled", "duration": 1.83}
{"kind": "statement-ended", "run": 15, "outcome": "cancelled", "duration": 4.92}
{"kind": "build-finished", "outcome": "cancelled", "duration": 5.53, "steps": {"ran": 4, "restored": 1, "failed": 0, "cancelled": 0}}
```

**A started process's output, its end, and a layer kept once it has
ended**, were stage `game` to run `START ./serve-music.sh AS server`
(run 36), a step beside it (run 38), then `STOP server` (run 40). The
layer holding run 38's result is kept once the server is stopped:

```jsonl
{"kind": "output", "run": 36, "process": "server", "stream": "stdout", "line": "GET /music/track01.ogg 200"}
{"kind": "statement-reached", "run": 40, "ends": true, "unchanged": false}
{"kind": "process-ended", "run": 36, "process": "server", "outcome": "stopped", "duration": 6.15}
{"kind": "statement-ended", "run": 40, "outcome": "ran", "duration": 0.21}
{"kind": "layer-keeping-started", "run": 40, "after": 38}
{"kind": "layer-keeping-finished", "run": 40, "after": 38, "outcome": "succeeded", "duration": 0.9, "size": 42991616}
```

**Signing, installing on another volume, and the end:**

```jsonl
{"kind": "signing-started", "identity": "ad hoc"}
{"kind": "signing-finished", "outcome": "succeeded", "duration": 2.2}
{"kind": "installing-started", "path": "/Volumes/Games/Beneath a Steel Sky.app", "copies": true, "replaced": true}
{"kind": "installing-finished", "outcome": "succeeded", "duration": 41.3}
{"kind": "build-finished", "outcome": "succeeded", "duration": 58.94, "steps": {"ran": 11, "restored": 1, "failed": 0, "cancelled": 0}}
```

**A planning failure**: no plan, and every problem, each placed.

```json
{"kind": "build-finished", "outcome": "failed", "duration": 0.21, "steps": {"ran": 0, "restored": 0, "failed": 0, "cancelled": 0}, "error": {"code": "problems", "message": "app.wap:37:5: /Users/you/beneath-a-steel-sky/icon.icns is outside the app, and nothing allows reading it: allow it (--allow-path), pin it with --checksum, or give it as an input", "problems": [{"check": "path-not-allowed", "severity": "error", "at": {"file": "app.wap", "line": 37, "column": 5}, "message": "/Users/you/beneath-a-steel-sky/icon.icns is outside the app, and nothing allows reading it: allow it (--allow-path), pin it with --checksum, or give it as an input"}]}}
```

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
| `step-failed` | a step failed, or a started process was ended by its `START --fail-when` signal (its `START` being the step), or the build's signals failed it while a step ran, or between steps (a watcher's data that doesn't fit its `FIELD`s, an `ON` that couldn't run, triggers without end: [wrapp/states-and-signals.md § "Signals"](wrapp/states-and-signals.md#signals)) | its place (the step's), its exit code, the last lines of its output; for a `--fail-when`, the signal that triggered |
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
- **A failure that happened somewhere has its place**: `run`, the id of
  the run in the plan's run order, `statement`, the id of its statement,
  and `at`, where that's written (a `SourceLocation`), each `nil` when
  there's none, as for a failure to sign or install. A failure while
  planning has none, its problems each placed instead.
- **The builder's events carry it as `error`**: `code`, `check`,
  `message`, its place, and what else it knows (`problems`, `failures`,
  `exit-code`, `last-lines`, `lock`, `holder`), so a reader of the JSON
  needs no plan to say where it happened
  ([§ "An error"](#an-error)).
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
  [`APP --store`](wrapp/instructions/app.md). Any other name fails,
  saying so, though the store may exist; a program that needs it names it
  on `APP`, or finds it by its key.
- **A name is written as the `.wap` file names the store**: `saves` for one
  of its own, and through a module's namespace for a module's
  (`wine::prefix-data`, `platform::sign-in`), matched against the names
  `launch.json` records
  ([building/planning.md § "Its schema"](building/planning.md#its-schema)).
- **Making a store, and taking its lock**, are done exactly as wrappa's own
  builds and launches do them: the order, the link to the lock's file, and the
  check that the link reached it
  ([internals/building.md § "A store's lock file"](internals/building.md#a-stores-lock-file)). Making a store shared by app adds the app to the index
  of apps with stores ([internals/building.md § "A store's folder"](internals/building.md#a-stores-folder)).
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
  [extensions/protocol/messages.md § "Processes"](extensions/protocol/messages.md#processes)
  leaves to wrappa. `execute`, `download` and `watch` are sent to the
  program, in a build in the sandbox its needs make, and a built app
  carries the program, so a launch runs it without the caller.
- **The type and the program must be the same code**: each reports an
  implementation revision, the type as its `static var revision` and the
  program in its `hello`'s reply
  ([extensions/protocol/messages.md § "The handshake"](extensions/protocol/messages.md#the-handshake)).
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
let line = Wrappa.highlight(chunk.display, as: .statement)   // a chunk of a statement in the plan
for span in spans { colour(span.line, span.column, span.length, as: span.scope.rawValue) }
```

`Wrappa.highlight(_:as:)` is how wrappa colours Wrapp, in `wrappa build
--reporter pretty` and its language server: the text's parts, each a
`HighlightSpan` (its `line` and `column`, a
[place](glossary.md#place) counted in Unicode scalars, its `length`, in
scalars too, and its `scope`), in order, none overlapping and none spanning
lines. A span's `scope` is a `HighlightScope`, whose raw value is its
TextMate scope name ([language-support.md § "What's highlighted"](language-support.md#whats-highlighted)).
Text no span covers isn't coloured.

- **`.file`** reads a whole `.wap` file, each statement in its context, by
  its own `REGISTER INSTRUCTION` blocks' signatures.
- **`.statement`** reads one chunk of a statement as the plan gives it
  (`display`, [building/planning.md § "Content and spans"](building/planning.md#content-and-spans)):
  a block's first line alone, with no body or `END`, or an `ELSE` or `END`
  alone, isn't a problem.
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
([extensions/swift-handlers.md § "Writing a handler in Swift"](extensions/swift-handlers.md#writing-a-handler-in-swift)).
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
([internals/launcher.md § "How it ships"](internals/launcher.md#how-it-ships)).

**It needs macOS 15 or later**, and so does every app it builds, as each
carries its launcher.
