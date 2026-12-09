# Plan: M1, the walking skeleton

Date: 2026-12-09. Status: implemented and reviewed 2026-12-09 (autonomous run; see
`.local/autonomous-run-log.md`).
Milestone M1 of [the implementation strategy](2026-12-04-implementation-strategy.md).

## Goal

A Wrappfile using `APP`, `ADD` (a local file), `RUN` and `LAUNCH` (one
program) at the top level is planned, built, signed and installed into an
`.app` whose launcher starts the program, through the library's API and
`wrappa plan` / `wrappa build`. Every layer exists, thin: syntax, binding,
planning, the plan as JSON, building, signing, the launcher as a resource.

```dockerfile
APP --default-id=com.example.hello --name=Hello
ADD hello.sh MacOS/hello
RUN chmod 755 MacOS/hello
LAUNCH MacOS/hello --greeting=hi
```

## In and out

| In M1 | Later |
| --- | --- |
| The parser, generic over every line shape: words, quoting, `${…}` kept as pieces, options, `=` and its expression kept as text, `AS`, raw commands, comments, continuations, bodies by signature, `END` | `fmt` (M2a); expressions parsed (M2b) |
| Signatures for `APP`, `ADD`, `RUN`, `LAUNCH` (one-program form), each complete, so lint and the parser know every option | Every other instruction's (M2a) |
| The default build: the top level as one stage from an empty tree | `STAGE`, `FROM`, `--target` (M2c) |
| `ADD` of a local file or folder: allowed by `--allow-path` or pinned by `--checksum` (a file's bytes), `--chmod`, `COPY`'s destination rule | URLs, `stage://`, `--unpack`, `--mirror`, a folder's NAR checksum (M3) |
| `RUN` under a generated deny-default profile: the tree, its temporary folder, the Mac's system files; `--network` | Programs a step uses, the search path, `--uses`, mounts, containment, signals (M3) |
| `APP --default-id`, `--name`, `--icon` (in the app), `--entitlement`; the request's app id and icon | `--icon` from outside the app, `--icon-checksum`, `--executable`, `--store` (M3/M4) |
| `LAUNCH <program> [<argument>…]`, a path in the app or an absolute one | The block form (M2d plans it, M4 runs it) |
| `Info.plist` written fresh, the default icon, ad hoc signing inside out, install to a new destination | Merging into an existing `Info.plist`, `--sign`, staging and replacing (M3) |
| The launcher: reads `launch.json`, starts the program in `Contents/`, forwards SIGTERM/SIGINT/SIGHUP, exits with the program's status | Windows, logs, Dock, stores (M4) |
| Events: `build-started`, `build-finished`, `stage-started`, `stage-finished`, `step-started`, `step-finished`, `output`, `signing-started`, `signing-finished`, `installed` | The rest (M3) |
| A value in a word: a `${…}` is a plan error ("values come with M2b") | Values (M2b) |

Anything parsed but not yet supported fails the plan with a problem saying
which milestone brings it, never silently.

## The instruction model

Per implementation-notes.md § "Code instructions" (agreed; Callum chose it
from M1 on, 2026-12-09):

- **A new target, `WrappaExtensionKit`**, holds `WrappaInstruction`,
  `StepContext`, `@Option`, `@Argument`, `Use`, the signature and its schema
  (the JSON form, types.md § "The JSON form"), and `JSONValue`. It depends on
  nothing. It becomes a public product in M5, with the JSON transport.
- **A new target, `WrappaCoreInstructions`**, holds wrappa's own instructions
  that do work, written against `StepContext`: `ADD`, `RUN` and `APP` in M1
  (`APP` is a record, but written as one so its options and checks live in
  one place). It depends on `WrappaExtensionKit` only, so the launcher can
  link it.
- **A signature is derived from the declarations** (`@Option`, `@Argument`,
  `usableIn`), by reflecting over the instruction's properties, so it can't
  drift from what the instruction takes. A raw command is an `@Argument` of
  the raw kind. Its JSON is the protocol's `signature` answer
  (extension-protocol.md § "Signatures").
- **One `body`, run in two phases**: when planned, `StepContext` records the
  needs (`fsAccess`) and the work's label, and skips `work`; when built, it
  checks the needs again and runs `work`. The plan's step for a core
  instruction is its node, as planned (planning.md § "Its schema").
- **The planner reads signatures through one lookup**, which in M1 holds the
  core instructions' and the language's keywords as data (`END` only, for
  now). The parser asks the lookup whether a line opens a body and whether
  its rest is words, an expression or raw.

## The targets

```text
WrappaSyntax            parser, syntax tree                     (no deps)
WrappaExtensionKit      WrappaInstruction, StepContext, schema, JSONValue   (no deps)
WrappaCoreInstructions  ADD, RUN, APP                            → WrappaExtensionKit
WrappaPlanner           binding, planning, Plan (Codable)        → WrappaSyntax, WrappaExtensionKit, WrappaCoreInstructions
WrappaRuntime           (unchanged in M1)
WrappaExecutor          running a step: sandbox profile, processes   → WrappaRuntime, WrappaExtensionKit, WrappaCoreInstructions
WrappaLauncherRevision  the generated LauncherRevision            (no deps)
Wrappa                  the API: Wrappa, BuildRequest, plan, build, signing, installing; the launcher resource
wrappa-launcher         → WrappaExecutor, WrappaRuntime, WrappaLauncherRevision
```

The boundary test keeps `WrappaSyntax` and `WrappaPlanner` out of the
launcher; `WrappaCoreInstructions` and `WrappaExtensionKit` are allowed in
it (core modules' instruction code, per implementation-notes.md).

## The public API in M1

As swift-api.md has it, the parts M1 needs:

- `Wrappa(configuration:)`, with `searchPath` and `caches` (`.standard`,
  `.isolated(at:)`); `launcherResources: URL?` to say where the launcher
  resource bundle is, when the default search can't find it.
- `BuildRequest(wrappfile:)` with `target` (must be `nil` in M1), `inputs`
  (must be empty), `access` (`paths`, `requests`), `app` (`id`, `icon`),
  `signing` (`.adHoc`), `destination` (`.init(url, replacing:)`; M1 accepts
  only a destination with nothing there).
- `wrappa.plan(_:) async throws -> Plan`, `plan.json() -> Data`,
  `plan.text`.
- `wrappa.build(_:onEvent:) async throws -> BuiltApp` (the app's URL).
- `WrappaError` with `code` (`problems`, `step-failed`, `signing-failed`,
  `destination-taken`), `summary`, and `problems`, each a `Problem` with a
  `message`, a `check` id and a `SourceLocation` (`file`, `line`, `column`).
- `Plan.Mac` (`arch`, `macos`, `home`) is given to planning by the library
  from the real Mac; tests give it (strategy plan § "Spec-first fixtures").

## The launcher as a resource

As implementation-notes.md § "The package's layers" says (the spike):

- `Sources/Wrappa/Resources/wrappa-launcher`, universal, mode 755, checked
  in, declared `.copy`.
- `Scripts/rebuild-launcher` writes `LauncherRevision.value` (a hash of the
  launcher's sources, its dependencies' and `Package.swift`) into
  `Sources/WrappaLauncherRevision/LauncherRevision.swift`, builds the
  launcher universal in release, and installs it with `install -m 755`.
- `wrappa-launcher --revision` prints its revision.
- The library finds `wrappa_Wrappa.bundle` beside the binary its own code is
  in (found with `dladdr`), then beside the main executable, then in the
  main bundle's resources, then the configuration's path; missing, a typed
  error. Never `Bundle.module`.
- Two tests: the sources' hash equals the recorded revision; the bundled
  binary reports the library's revision.

## Fixtures

Written in a separate pass, from the spec, before the code that passes
them. Areas:

### `plan/`

`Wrappfile` (and any files it adds), `case.json` with a `request`, and
`plan.json`, compared as a subset of `wrappa plan --format json`'s output.

```json
{ "cites": ["docs/building/planning.md § \"Its schema\""],
  "about": "…",
  "mac": {"arch": "arm64", "macos": "15.4", "home": "/Users/someone"},
  "request": {"app-id": null, "allow-paths": ["$CASE_DIR"], "inputs": {}} }
```

A case that fails planning has `error.json` instead of `plan.json`:
`{"code": "problems", "problems": [{"check": "<id>", "at": {"line": 3}}]}`.

### `build/`

As `plan/`, with `app.json` describing the built app, compared as a subset:

```json
{ "files": {"MacOS/hello": {"mode": "755"}, "Resources/wrappa/launch.json": {}},
  "info-plist": {"CFBundleIdentifier": "com.example.hello", "CFBundleName": "Hello"},
  "launch-json": {"format": "wrappa-plan/1", "launch": {"program": {"path": "MacOS/hello"}}},
  "run": {"exit-status": 0, "marker": "hello.txt", "marker-contents": "hi\n"} }
```

`files` are paths from `Contents/`. `run`, when given, runs the app's
launcher directly with `HOME` set to a temporary folder (passed to the
program as its environment), and checks the program wrote `marker` in
`$HOME` with those contents. A case that fails has `error.json`, its
`code` the `WrappaError`'s (`problems`, `step-failed`, …).

### Check ids M1 introduces

Ids are kebab-case (strategy plan § "Lint diagnostics"). M1's, each a
problem planning or building reports, added to cli.md § "What it checks"
where it's a lint check:

| Id | When |
| --- | --- |
| `unknown-instruction` | a keyword no signature has |
| `unknown-option` | an option the instruction doesn't take |
| `wrong-argument-count` | too few or too many arguments |
| `wrong-kind` | a value that isn't the slot's kind |
| `unclosed-body` | a body left open at the end of the file |
| `unexpected-end` | an `END` with no body open |
| `bad-dollar` | a `$` not followed by `{` or `$`, outside a raw command |
| `path-not-allowed` | a path outside the app that nothing allows |
| `no-app-id` | neither the request nor `APP --default-id` gives an id |
| `no-launch` | the target reaches no `LAUNCH` (and has no `APP --executable`) |
| `not-yet-supported` | parsed, but its milestone hasn't come |

## Tests

- The fixtures above, run by `WrappaTests` (plan, build) and the CLI's
  tests (the same cases through `wrappa`).
- Unit tests for the parser (each rule of syntax.md M1 covers), signature
  derivation and its JSON, the sandbox profile, the destination rule of
  `ADD`.
- The launcher: launch.json read, program started in `Contents/` with its
  arguments, exit status passed on, a format of an unknown major refused.
- The launcher links only `/System` and `/usr/lib`.
- The two launcher revision tests.

## Decided without Callum

Recorded in `.local/autonomous-run-log.md` as well.

- **`WrappaExtensionKit` and `WrappaCoreInstructions` are targets from M1**,
  so core instructions are written against the kit from the start; the kit
  is a product in M5.
- **`APP` is written as a `WrappaInstruction`**, as implementation-notes.md
  lists it, though it records rather than works.
- **`at.file` is the Wrappfile's path relative to the folder of the
  Wrappfile the build was given** (`Wrappfile`, `modules/steam.wrappfile`),
  a clarification added to planning.md § "Its schema" (one of the gaps the
  review found).
- **`wrappa` in the plan is wrappa's version** (`0.0.0-dev` until a
  release), not the launcher's revision, which is `app.executable.launcher`.
- **`space` is `{"volumes": [], "unknown": [<every step>]}` until M3**,
  which estimates it: nothing is counted yet, so every step is unknown,
  which is a true lower bound.
- **The launcher exits with the program's status**, which the spec doesn't
  say; a clarification added to app-runtime.md § "Launching".
- **A missing app id fails the build, not the plan**, as instructions.md
  § "APP" says ("the build fails"); `wrappa plan` shows `app.id: null`.
  The fixture pass had put that case under `plan/`; it moved to `build/`.
- **The app's executable is `MacOS/wrappa-launcher`**, whatever the app's
  name, so an app's launcher is found the same way in every app.
- **Everything executable directly in `MacOS/` is signed**, scripts
  included, as codesign counts whatever is there as code and refuses to
  seal an app with an unsigned one; Mach-O files anywhere in the tree too.
- **wrappa's own `Info.plist` keys** are `WrappaLauncherRevision` and
  `WrappaPlanFormat`, beside `CFBundleIdentifier`, `CFBundleName`,
  `CFBundleExecutable`, `CFBundleIconFile`/`CFBundleIconName`,
  `CFBundlePackageType`, `CFBundleInfoDictionaryVersion` and
  `LSMinimumSystemVersion` (15.0).
- **The CLI's module is `WrappaCLI`**, its product still `wrappa`: a module
  named `wrappa` can't sit beside `Wrappa` on a case-insensitive disk.
- **The `Wrappa` module re-exports `JSONValue` and the planner's types**,
  not the whole kit, whose `@Option`/`@Argument` would clash with a
  caller's argument parser.
- **Parser clarifications** (added to syntax.md): a comment line inside a
  continuation is skipped; `\` then a comment doesn't continue; `${…}` is
  on one line; an `AS` name is letters, digits, `-`, `_`, `.` and `::`.
- **Check ids added** to cli.md: `missing-option`, `repeated-option`,
  `unclosed-quote`, `unclosed-bracket`, `words-after-end`,
  `unexpected-as`, `file-missing`, `refused`.
- **SwiftLint's size limits raised a little**, and `at`/`of`/`to`/`id`
  allowed as names, as the spec names fields so.

## After review

Two reviews (the parser; everything else) found, and these were fixed:

- **Writes leaving the app through a link**: `ADD` and the builder's own
  writes followed links a step made, so a `RUN ln -s /tmp Resources`
  then `ADD` wrote, and could delete, outside the app. Every write now
  goes through `AppTree`, which resolves real paths and refuses one
  outside the app.
- **A link leading out of the app** now fails the build before signing
  (`link-out-of-app`, a new `WrappaError` code, cli.md § "Signing").
- **`APP --icon` from outside the app** is read only if allowed.
- **`ADD` onto a folder** puts the file in it, as `COPY` does; a folder is
  never replaced. `--chmod` sets a folder's mode after its contents.
- **Nested bundles** are signed as bundles, inside out, so the app
  verifies with `codesign --verify --deep --strict`; a Java class file is
  no longer taken for a universal binary.
- **A `RUN` leaving a process behind** no longer hangs the build: its
  output is read for ten seconds after the command exits (containment, in
  M3, stops it). Cancelling the build stops the step's program.
- **The sandbox** now refuses `/usr/local` and lets a `RUN` read the
  allowed paths, as isolation.md says.
- **The parser**: a `${…}` straight after a `\` in a raw command is an
  error (`escaped-value`), an escaped blank isn't a blank, closing lines
  are checked against every open body, an unclosed bracket stops at the
  next keyword line, `LAUNCH`'s arguments are words, and more
  (`words-after-closing`, `missing-until`).
- **Smaller**: `--allow-path=*` warns; the CLI exits 1 (not 2) for flags
  that come in M3; `--events plain` names a step as Docker does, with
  its text; `program-missing` carries the path; staging is removed even
  when a step left folders read-only.

Left, and recorded for later:

- **The CLI's tests run four end-to-end cases**, not every fixture: the
  fixtures run through the library, which the CLI only calls.
- **Signing re-signs files already signed ad hoc** with the same
  entitlements, which cli.md § "Signing" says to leave alone for APFS
  clones' sake: M3, with layers.
- **The public API differs from swift-api.md in places**: `searchPath` is
  `[String]` and unused, `BuildRequest` isn't `Codable`, `Plan` isn't
  `Decodable`. M3 aligns them.
- **WrappaExtensionKit's shape differs from executable-handlers.md's
  sketch**: options name themselves (`@Option(name:)`), `tree()` is a
  method, `runProgram` stands for `step.run`. The kit isn't public until
  M5, which settles its API and the spec's sketch together.
