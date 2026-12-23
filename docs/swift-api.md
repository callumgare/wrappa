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
  [building/what-builds-keep.md](building/what-builds-keep.md)).
- **Core modules are products of their own** (`WrappaWine`, …), linked by a
  caller that uses them, and given in `coreModules:` (each a `CoreModule`
  type). A core module brings the core modules it uses: `Wine.self` brings
  `Rosetta`, as `wine` uses `rosetta`. A `.wap` file's `USE` of one the
  caller didn't give fails `unknown-module`, saying the program using
  wrappa doesn't include it ([modules/overview.md § "Core modules"](modules/overview.md#core-modules)). The `wrappa` CLI gives them all.
- **`caches: .standard`** is the places [building/what-builds-keep.md](building/what-builds-keep.md)
  names: the layer cache in the account's caches folder, the
  [download cache](building/what-builds-keep.md#the-download-cache) shared by every
  account, with the account's own as its fallback. **`.isolated(at:)`**
  keeps both in one folder of the caller's, shared with nothing, as a test
  wants, and [staging](#staging) and its index too (`staging/`,
  `staging-index/` in it).
- **A download provider** is asked for a pinned file by its checksum before
  the download cache and the network: `func file(for: Checksum) async throws -> URL?`.
  What it gives is checked against the checksum as any download is
  ([building/what-builds-keep.md § "The download cache"](building/what-builds-keep.md#the-download-cache));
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
  and why, [building/what-builds-keep.md](building/what-builds-keep.md#layers); a hint not followed),
  for a caller's failure reports. wrappa also logs through `os.Logger`,
  subsystem `wrappa`, with the build's id in each message as public text.
- **`layerPruning`** says when the layer cache is pruned
  ([building/what-builds-keep.md](building/what-builds-keep.md#layers)): `.standard`, the policy there;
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
  holds ([building/what-builds-keep.md](building/what-builds-keep.md#layers)). `wrappa --version`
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
  ([cli/lint.md § "What it checks"](cli/lint.md#what-it-checks)).
- **`plan`** is `wrappa plan`, its result the package's plan value, the
  same the JSON form encodes ([building/planning.md](building/planning.md)).
  It holds its stages and steps, the inputs it read, its signals with their data's
  schemas, what it records (the app's id, name, icon, entitlements and
  executable, and its [launch](glossary.md#launch), none for an app with
  `APP --executable`), its space estimate, and its warnings. Problems are
  thrown. Its JSON form (`wrappa-plan/1`,
  [formats/plan.md § "Its schema"](formats/plan.md#its-schema))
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
  ([cli/fmt.md § "The style"](cli/fmt.md#the-style)).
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
  ([§ "The builder's events"](formats/events.md)):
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
  ([cli/build.md § "wrappa build"](cli/build.md)). `.anything` is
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
| `link-out-of-app` | a symlink in the app leads out of it, which signing would refuse ([cli/build.md § "Signing"](cli/build.md#signing)) | the link |
| `special-file` | a special file (a FIFO, a socket, a device) left in a stage's tree, found where the tree is cloned for a stage built `FROM` it, or becomes the app: nothing can copy one, and an app can't hold one | the file, in the tree |
| `signing-failed` | signing a file failed | the file, `codesign`'s message |
| `destination-taken` | the destination holds an app `replacing` refuses, or is a symbolic link | what's there, its bundle id |
| `app-running` | the app to replace is running | its processes |
| `caller-is-sandboxed` | a program would have to run in a sandbox inside the caller's | |
| `tool-failed` | a module's tool failed, or gave back a value its `returns` doesn't take ([Modules' tools](#modules-tools)) | the tool, its error, its last lines |
| `invalid-request` | a call given something it can't take: a store key that breaks the rules, `remove` with a retention not needed or missing ([cli/store.md § "wrappa store"](cli/store.md)), `AppInfo(at:)` given something that isn't an app, a `StagedApp` installed or discarded twice | |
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
  ([§ "An error"](formats/events.md#an-error)).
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
  ([formats/plan.md § "Its schema"](formats/plan.md#its-schema)).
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
  ([modules/wine/prefix.md § "Tools"](modules/wine/prefix.md#tools)).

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

As `wrappa module` ([cli/module.md § "wrappa module"](cli/module.md)): a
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
  (`display`, [formats/plan.md § "Content and spans"](formats/plan.md#content-and-spans)):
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
([extensions/swift-handlers.md § "Writing a handler in Swift"](extensions/swift-handlers.md)).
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
