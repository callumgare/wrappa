# Fixtures

Test cases for a boundary of wrappa, as data: what the docs say it does,
where they state it, written with the code (or before it, for a new public
format or a redesign). One folder per case, under the area it tests:
`Tests/Fixtures/<area>/<case>/`.

Each case has a `case.json`:

```json
{
  "cites": ["docs/building/planning.md § \"The plan as JSON\""],
  "about": "A sentence saying what the case shows.",
  "mac": {"arch": "arm64", "macos": "15.4", "home": "/Users/someone"}
}
```

- `cites` lists the requirements the case tests. It's empty only for a case
  testing something the docs don't state.
- `mac` gives the Mac a case is planned for, so the case passes on any Mac.
- Any other key is one its area's runner reads, as below; `FixtureFormatTests`
  lists them by area and fails a case with another, so a misspelt key can't
  turn a check off unseen. A runner that learns a key adds it there.

An expected JSON file states only what its case is about, and is compared as a
subset of the output (`JSONSubset`): other keys are ignored, arrays match by
element and length, `null` means present and null, `{"$absent": true}`
means the key mustn't be there, `{"$not": null}` that it's there and not
`null`, and `{"$includes": [ … ]}` that an array has an element matching
each, in that order, with any others between them (a plan's `statements`,
whose ids the case doesn't list all of). `$CASE_DIR` (the case's folder) and `$HOME`
(its `mac.home`) are replaced before comparing.

`_runner/` holds the runner's own cases.

`WRAPPA_TEST_FIXTURES`, a comma-separated list of name prefixes, runs only
the cases whose names start with one, in every area
(`WRAPPA_TEST_FIXTURES=code-launch- swift test --filter LaunchFixtureTests`),
for working on a few cases at a time.

## `build/`

An `app.wap` and what it reads, and a `case.json` with a `request` as
`plan/`'s. The case builds the app, then checks it against what's there:

- `app.json`: the built app as a JSON subset: `files` (each with its
  `mode`, a file's `contents` as text, a symlink's `link`, its target),
  `info-plist`, `launch-json`, `codesign-verify`, and `run`, which runs the
  app's launcher.
- `expected-files/<path from Contents>`: a file the app must hold, compared
  byte for byte.
- `expected-plists/<path from Contents>`: a property list the app must hold,
  compared by its format (XML or binary, as the expected file is) and its
  typed contents: an integer never equals a real, nor a boolean `1`.
- `error.json`: instead, the build must fail with this error, as a subset
  (`{"code": "step-failed"}`). A `step-failed` one also has
  `message-contains`, as any failing step would meet the code alone (`FixtureFormatTests` checks). `"message-contains": ["…"]` lists texts its
  message, or one of its problems', must hold: what the spec says a failure
  names; `"message-lacks"`, texts none of them may hold. `plan/`'s `error.json` takes it too. A `download-failed` error has
  `failures`, each URL tried and why (`[{"url": "$SERVER/a.txt"}]`). A
  failed step's error has its place, as the builder's events give it: `at`
  (`{"line": 4}`), and `statement` and `run`, the ids the plan gives the
  statement and its run; each is absent for a failure that's no statement's
  (signing, installing: `{"$absent": true}`).

### Events

A case may also have `events.json`, checked against the build's events as
`wrappa build --reporter json` prints them (a list of objects, each with its
`kind`), whether the build succeeds or fails. It's a list of expectations,
each checked against the whole list of events on its own:

- `{"$inOrder": [ … ]}`: each element matches an event as a subset, in
  that order, with any others between them.
- `{"$inOrder": [ … ], "$only": <pattern>}`: the events matching
  `<pattern>` (as a subset) are exactly those listed, in that order: none
  more, none fewer.

```json
[{"$inOrder": [{"kind": "statement-ended", "run": 2, "outcome": "ran"}, {"kind": "signal-triggered", "signal": "phase"}]},
 {"$inOrder": [{"kind": "signal-triggered", "data": {"name": "a"}}], "$only": {"kind": "signal-triggered"}}]
```

Every event of a case's build is also checked against
[`wrappa-events-1.schema.json`](../../docs/building/wrappa-events-1.schema.json),
strict (no field the schema doesn't list, but in a plan), whether or not the
case has an `events.json` (a `stores/` case's build too).

`case.json`'s `cancel-at`, an event as a subset (`{"kind":
"layer-keeping-started", "run": 4}`), cancels the build from its own event
handler at the first event it matches, so the builder sees it before it goes
on; the build must then end in `CancellationError`. A `builds` entry takes it
too, for that build alone.

`request`'s `signing`: `"ad-hoc"` or `{"identity": "<name>"}`, as
`BuildRequest.signing` takes it.

### Downloads and archives

A case that downloads or unpacks may also have (a `plan/` or `lint/` case
takes the first three too):

- `make-archives.sh`: run with `/bin/sh` in a copy of the case, with
  `PATH=/usr/bin:/bin:/usr/sbin`, before the case is planned, to make its
  archives with macOS's tools. A case with one, or with a `server`, runs in
  that copy, so `$CASE_DIR` is the copy.
- `case.json`'s `server`: a local HTTP server (no test reaches the internet)
  serving the case's `server/<percent-decoded path>`, with `Range`, and
  `routes`: `{"/x": [{"status": 503, "retry-after": 0}, {"file": "server/x"}]}`,
  each request to a path taking the next response in its list, the last
  repeating. A response has `status` (200), `retry-after`, `file` (from the
  case's folder), `body` (text) and `location`. `$SERVER`, the server's
  origin, is replaced in the `.wap` file, `case.json` and the expected files,
  and so is `$LOCALHOST_SERVER`, the same server as another origin
  (`http://localhost:<port>`), for a redirect that leaves the first.
- `request`'s `allow-net-reqs`, as `--allow-net-req` gives them.
- `requests.json`: every request the server got, in order, as
  `[{"method": "GET", "path": "/x", "headers": {"authorization": "…"}}]`,
  `headers` by their names lower-cased; each request's object, its
  `headers` included, is compared as a subset, so a case names only the
  headers it's about (`{"$absent": true}` for one that mustn't be sent).
- `case.json`'s `download-cache` (a hash's hex to a file of the case's), put
  in the isolated download cache before the build, and `download-providers`,
  the same, given by a caller's download provider.
- `download-cache.json`: the download cache's files after the build, by
  name, as a subset (`{"<hex>": {}}`, or `{"$absent": true}`).
- `case.json`'s `after`: `absent`, paths that mustn't be there, and
  `no-image-attached`, a disk image of the case's that mustn't be left
  attached. `build/unpack-dmg` is skipped: disk images couldn't be attached
  reliably on the Mac it was written on (diskarbitration stalls), so it's
  for checking by hand.

### Processes

A case that starts processes may also have:

- `$HELPER`, written in its `.wap` file or `case.json` (an allowed path, the
  source of an `ADD`), the path of `wrappa-test-helper`, which `swift test`
  builds beside the test bundles (`Tests/WrappaTestHelper/main.c`). A case
  that writes it runs in a copy of itself, as one with a `server` does. It
  runs `[--tag=<tag>] [--on-term=<file>] [--on-quit=<file>] [--ready=<file>] <command>`: `sleep <duration>`,
  `lines <count> <interval> <file>` (appends `line 1`, `line 2`, … one each
  interval, then exits 0; a count of 0 never ends), `exit <status>`,
  `daemonize <command> …` (a double fork with `setsid`, every file closed,
  then the command), `child <command> …` (the command in a child it waits
  for, exiting with its status), `session-child <command> …` (the same, the
  child leaving the session first), `clear-env <command> …` (the helper
  again, its `--tag` and `--ready` kept, with an empty environment, in this
  process's place), and
  `hold-lock <file> --kind=<kind> --app=<app> [--for=<duration>] [--until=<file>]` (takes a
  store's lock as wrappa does, writes the holder, prints `held`, and holds
  it until `--for` passes, an `--until` file exists, or it's killed:
  [`stores/`](stores/README.md)).
  `--tag` puts a name in its arguments to find it by; `--on-term` makes `SIGTERM` append the tag and a line break to a file,
  then exit 143; `--ready` creates a file once that's in place, for a step
  to wait for rather than for a while. The file holds the process's id and a
  line break (a daemon's own, with `daemonize`), so a handler's work can say
  which program it started. Each of its processes exits 142 fifteen minutes
  after it started its command, whatever it's doing (`--lifetime=<seconds>`
  sets another time).
- A step that waits for a file gives up after 12,000 tries, ten minutes or
  more: `for i in $(seq 12000); do [ -e a.ready ] && break; sleep 0.05; done`,
  never an `until` loop, which runs on for ever under launchd if the test
  process dies
  ([docs/implementation-notes.md § "What a test run leaves running"](../../docs/implementation-notes.md#what-a-test-run-leaves-running)).
- `$RUN`, replaced wherever `$HELPER` is by an id of the run's own. A tag
  is written `--tag=<name>-$RUN` (and so in `not-running` and any expected
  file the tag ends up in), so it's this run's alone: another checkout
  testing at the same time never finds, or kills, its processes.
- `request`'s `search-path`, the folders programs are looked up on
  (`Configuration.searchPath`). Without one, a case is given macOS's own
  (`/usr/bin`, `/bin`, `/usr/sbin`, `/sbin`), so it plans the same whatever
  the test's `PATH` holds. A `plan/` or `lint/` case takes it too.
- `case.json`'s `outside`, `{"<NAME>": "<tag>"}`: for each, the test helper
  is started by the test itself (`--tag=<tag> sleep 300`), outside anything
  wrappa starts, before the case runs, and its pid put wherever `$<NAME>` is
  written in the case's copy, so a handler can name a process that isn't
  its own. It's killed once the case has run. A `build/` case takes it.
- `case.json`'s `after`'s `running`: tags a process must still be running
  with once the case has run, as one the case started outside wrappa, which
  nothing wrappa does may end. A `launch/` case kills it once it's checked.
- `case.json`'s `after`'s `not-running`: tags no process may be running
  with once the case has run, built or not. Any found is killed, so no test
  leaves one behind.

### Builds in sequence

A case that needs more than one build (a layer kept by one and restored by
the next: the `layer-` cases) has `case.json`'s `builds`, a list, each
entry building the case again, in order.

- **Every build shares one set of caches**, `.isolated(at:)` in the test's
  temporary folder (the layer cache and the download cache), and test
  `Roots`, as [`stores/`](stores/README.md)'s cases have: `$HOME` and
  `$TMPDIR` are the temporary home's and temporary folder's, so a case
  gives `mac` without `home`. The case runs in a copy of itself, as one
  with a `server` does, and the server, if any, serves every build.
- **Each entry may have**:
  - `before`, done before that build, in this order: `layers`
    (`"prune"`: `wrappa.layers.prune(.standard)`; `"remove-all"`:
    `wrappa.layers.removeAll()`; `"unrestorable"`: each layer's `tree/`
    removed, its record kept, so restoring it fails, and the interpreter
    record removed, so a script's interpreter is found only as the build
    reaches its step; `"pruned"`: every layer removed, as pruning removes
    one, what's recorded of earlier builds kept), `copy` (`{"<path>": "<case file>"}`: the
    case's file copied over the path, such as `{"app.wap":
    "app-step-two-changed.wap"}`, a name saying what changed), `write` (`{"<path>": "<text>"}`, its folders made, a
    file already there keeping its mode, and its modification time moved
    on as `touch` moves it, so a fingerprint sees the change however quickly
    the builds follow each other), and `touch` (`["<path>"]`: the
    modification time moved 10 seconds later, the contents left as they
    are). A relative path is in `$CASE_DIR`; placeholders are replaced.
  - `request`, keys that replace the case's `request`'s for that build
    only: `inputs`, `target`, `search-path`, `allow-paths`, and `cache`
    (`"all"` or `"off"`, `BuildRequest.cache`).
  - `do`: `"build"`, the default, or `"plan"`, which plans the case
    instead, as a `plan/` case does.
- **Build *n*, counted from 1, is checked against `build-<n>/`**:
  `events.json`, `app.json`, `error.json`, `expected-files/`,
  `expected-plists/` and `requests.json` (the requests made during that
  build alone), as above; `plan.json`, for a plan; and `log.json`, the
  entries given to `Configuration.log` during that build, each as
  `{"level", "category", "message"}`, checked as `events.json` is. A file
  that isn't there isn't checked. Each build installs into an app of its
  own, `Out/Built-<n>.app`. `after` is checked once the last has run.
- **`{"$matches": "<regex>"}`**, anywhere in an expected JSON file (of any
  area), matches a string the regex finds a match in, such as a layer key
  in hex: `{"key": {"$matches": "^[0-9a-f]+$"}}`.

### Installing

A case about where the app goes, and what it is once it's there (the
`install-` cases), may also have these. **M3g teaches the runner this
format**; until then the cases that use it are pending.

- **`$WORK`**, replaced in `case.json` and the expected files, is the
  test's temporary folder. The app is installed in `$WORK/Out/`, and the
  caches are `$WORK/caches/` (`.isolated(at:)`), which holds staging and
  the staging index too (`staging/`, `staging-index/`), so nothing reaches
  the real `~/Library/Caches`, `~/Applications` or `/Applications`.
- **`case.json`'s `destination`**: `{"path": "Out/Drift.app", "replacing":
  "same-bundle-id", "existing": "old/Drift.app", "running":
  "Contents/SharedSupport/wineserver"}`, every key optional.
  - `path` is from `$WORK` (`Out/Built.app` without one).
  - `replacing` is `BuildRequest.Destination.replacing`:
    `same-bundle-id` (the default), `anything` or `never`.
  - `existing`, a file or folder of the case's, is copied to `path`
    before the build, as what's already there.
  - `running`, a path in it, is where the test helper
    (`wrappa-test-helper`) is copied and started from
    (`<path> --tag=<case name>-<run id> sleep 300`, the run id unique to the
    test run, so two checkouts testing at once never kill each other's) before the build, so a process
    is running from inside the app. It's killed once the case has run,
    whatever happened.
- **`case.json`'s `prepare`**, done before the `Wrappa` is made (whose
  `init` removes abandoned staging): `copy` (`{"<path>": "<case file or
  folder>"}`) and `write` (`{"<path>": "<text>"}`), its folders made, each
  path absolute once placeholders are replaced. A staging folder a crash
  left is planted this way, with its index entry. `age` (`{"<path>":
  <seconds>}`) then sets a file's or folder's modification time that many
  seconds ago (`0` for now, as a copy keeps the case's), as wrappa leaves
  alone what's too new to be abandoned.
- **`case.json`'s `staged`**: the build is started with `startBuild(_:)`
  and no destination, and its result, a staged app, is given these, in
  order:
  - `{"install": "<path from $WORK>", "replacing": "…"}`:
    `install(at:replacing:)`;
  - `{"discard": true}`: `discard()`;
  - `{"place": {"<path from $WORK>": "<case file or folder>"}}`: copied
    there, replacing what's there, as an app put at a destination after the
    build;
  - `{"start-running": "<path from $WORK>"}`: the test helper copied there
    and started, as `destination`'s `running` is; `{"stop-running": true}`
    kills it and waits for it to end;
  - `{"new-wrappa": true}`: another `Wrappa` made over the same caches;
  - `{"check": {…}}`: checked then, as `after`'s `listing` and `contents`.

  An `install` or `discard` may have `error`, as `error.json` states one:
  that call must fail so. Without it, the call must succeed. `app.json`,
  `expected-files/` and `expected-plists/` are checked against the app the
  last `install` put in place.
- **`after`'s `listing`**: `{"<path>": ["<name>", …]}`, the names a folder
  holds, hidden ones included, sorted, and none more (a folder that isn't
  there holds none). `{"$WORK/Out": ["Built.app"]}` says no staging was
  left beside the app. **`after`'s `contents`**: `{"<path>": "<text>"}`, a
  file that must hold exactly this, as an app that was there and must be
  left as it was.
- **`request`'s `icon`**: `BuildRequest.app.icon`, as `--icon` gives it.
- **`app.json`** may also have:
  - `info-plist-format`: `"xml"` or `"binary"`, the format of the app's
    `Info.plist`;
  - `app-info`: what `AppInfo(at:)` reads from the app, as
    `{"id", "name", "entitlements": [<sorted>], "executable": {"launcher":
    "<revision>"} | {"program": "MacOS/…"}, "plan-format"}`, the plan's
    `app` names them ([planning.md § "Its schema"](../../docs/building/planning.md#its-schema)),
    `null` for what it doesn't have;
  - `signatures`: `{"<path from Contents/, or . for the app>": {"ad-hoc",
    "identifier", "entitlements": [<sorted keys>], "runtime"}}`, each
    signature as `codesign --display` reads it (`runtime`: the hardened
    runtime flag).

## `launch/`

Opening an app: the case's app is made, its launcher is run headless, as
a test runs it, and what it showed, wrote and left is compared with the
case's `result.json`. Every case runs in a test folder of its own,
**`$WORK`** (its real path, `/private/var/…`), and never reaches the real
home, `~/Library` or `/Applications`: after each case the runner checks
that the real home has no `Library/Logs/wrappa/<app id>` or
`Library/Application Support/<app id>`.

- **The app**, `$WORK/Out/Built.app`, is either:
  - **built from the case's `app.wap`**, as a `build/` case's is (its
    `request` and `mac`, which gives no `home`), with the test's home and
    temporary folder as its roots; or
  - **written by hand**, from the case's `launch.json` (copied to
    `Contents/Resources/wrappa/launch.json`, as it is, so it may be another
    format or not JSON at all), its `app/` folder (copied as `Contents/`,
    modes kept) and an `Info.plist` whose `CFBundleIdentifier` is
    `case.json`'s `app-id` (`com.example.launch` without one).

  Either way, `Contents/MacOS/wrappa-launcher` is then the **debug-built**
  launcher, which `swift test` builds beside the test helper, so working on
  the launcher needs no universal rebuild (`LauncherResourceTests` keep
  checking the bundled one).
- **The run**: `Contents/MacOS/wrappa-launcher --headless
  --record-ui=<file>`, with only `HOME` (`$WORK/home`), `TMPDIR`
  (`$WORK/tmp/`) and `PATH=/usr/bin:/bin:/usr/sbin:/sbin` in its
  environment, as launchd gives an app, plus `case.json`'s `environment`
  (`{"NAME": "value"}`). It's killed, and the case failed, 120 s after it
  records `started`: the time macOS takes to check a new launcher before
  it runs isn't counted, nor in `quit`'s wait for its file.
  As many launchers run at once as the Mac has cores; the other cases wait
  their turn (without holding a thread), so a loaded Mac isn't asked to run
  every case at once.
  `--headless` runs the launch with no `NSApplication`: no Dock icon, and
  no window. `--record-ui` appends one JSON object a line for each thing
  the launcher's UI is asked to do (implementation-notes.md § "Running the
  launcher headless"):
  - `{"kind": "started"}`: first, as the launcher's `main` begins;
  - `{"kind": "error-shown", "message": "<what it says>", "log": "<the
    launch's log>"}`: the error window, dismissed at once;
  - `{"kind": "finished", "exit-status": <n>}`: the launcher about to exit.
- **Placeholders**, replaced in the `app.wap`, `launch.json` and every
  JSON file of the case's (a copy of it, `$CASE_DIR`): `$WORK`, `$HOME`
  (`$WORK/home`), `$TMPDIR` (`$WORK/tmp`, no `/` at its end), `$HELPER`
  and `$RUN` (as under "Processes", above: a tag is `--tag=<name>-$RUN`),
  `$MAC_ARCH` (this Mac's own architecture, `hw.optional.arm64`, not the
  test process's) and `$MAC_MACOS` (`<major>.<minor>`). In `result.json`
  only, once the launcher has run: `$APP` (the app), `$APP_ID` (its bundle
  id) and `$LOG` (the launch's log: the newest log in
  `$HOME/Library/Logs/wrappa/$APP_ID/` that `prepare` didn't write).
- **A case's handlers**: `case.json`'s `rules-script` places rules scripts
  in the case's copy, as under "Handlers in a `.wap` file", below, its
  placeholders replaced; and `$HANDLER` is the test handler's path. Once
  it has run, no process may be left running from `$WORK` (its app's
  handlers included); any found is killed.
- **Its server**: `case.json`'s `server`, as a `build/` case's (under
  "Downloads and archives"), serving the case's folder, `$SERVER` replaced
  as the other placeholders are, and `requests.json`, every request it got.
- **The Mac's download cache** is `$WORK/shared-downloads/`: the runner
  gives every launch `WRAPPA_TEST_SHARED_DOWNLOADS`, which a debug launcher
  reads in place of `/Library/Caches/wrappa/downloads`,
  so a launch never reaches the real one. A case expecting a file there
  (`files`' `$WORK/shared-downloads/<hex>`) also fails if that file reached
  the real one.
- **A handler's `hello`** has the tests' three minutes at launch too: the
  runner gives every launch `WRAPPA_TEST_HELLO_LIMIT` (`testHelloTimeLimit`).
- **`case.json`'s keys**:
  - `prepare`: `write` (`{"<path>": "<text>"}`, its folders made) then
    `age` (`{"<path>": <seconds>}`, its modification time that long ago),
    done before the launch; a path is from `$WORK` unless absolute;
  - `quit`: `{"signal": "TERM", "when-file": "$HOME/ready"}`, the signal
    (`TERM`, `INT`, `HUP` or `KILL`) sent to the launcher once the file
    exists (a helper's `--ready`, or a script's `touch`), failing the case
    if it doesn't within 60 s (a backstop: a case waits for a file, never
    for a while);
  - `quit-grace`: seconds, given as `WRAPPA_TEST_QUIT_GRACE`, which a
    debug launcher reads in place of a quit's ten seconds before SIGKILL;
  - `after`: `not-running` tags, as `build/`'s (any found killed), and
    `absent` paths. Whatever has `$RUN` in its arguments is killed once the
    case has run, whatever happened.
- **`result.json`**, every key optional:
  - `exit-status`: the launcher's (`"signal <n>"` if a signal ended it);
  - `ui`: the recorded lines, checked as `events.json` is (`$inOrder`,
    `$only`); `{"$inOrder": [], "$only": {"kind": "error-shown"}}` says no
    error window was shown;
  - `log`: the launch's log, a string a line (empty ones left out), checked
    the same way, `{"$matches": "^\\[wrappa\\] "}` matching the launcher's
    own;
  - `files`: `{"<path>": …}`, each absolute, as a subset of `{"type":
    "file", "contents": "<text>"}`, `{"type": "folder", "entries": [<names,
    sorted, hidden ones included>]}` or `{"type": "link", "link":
    "<target>"}`; `{"$absent": true}` for one that mustn't be there.

The test helper (`$HELPER`, under "Processes") has two things for these
cases: `--on-quit=<file>` makes SIGTERM, SIGINT and SIGHUP each append
`<tag> TERM` (`INT`, `HUP`) and a line break to the file, then exit 128 + n;
and with `daemonize`, `--ready`'s file is made by the daemon, once it has
left its session.

## `handlers/`

Executable handlers and the protocol
([extension-protocol.md](../../docs/extensions/extension-protocol.md)), as
recorded exchanges: what wrappa sends, what a scripted handler answers, and
what wrappa concludes. [`handlers/README.md`](handlers/README.md) maps the
cases. **M5a teaches the runner this format**; until then its cases are
pending.

### The handlers

- **`wrappa-test-handler`** (`Tests/WrappaTestHandler/`, Swift, test-only,
  never a product), which `swift test` builds beside the test helper:
  - **its replay mode** plays a transcript, below. A case's `case.json`
    `replay`, `{"bin/handler": "transcript.jsonl"}`, has the runner copy
    the program to that path in the case's copy, and the transcript beside
    it as `bin/handler.replay.jsonl`, which the program plays when it's
    started with no arguments (`wrappa-test-handler replay <transcript>`
    plays one given). So a registered path is the program itself, as no
    `REGISTER` passes arguments.
  - **its rules mode** answers each request by rules, whatever came before
    it: a case's `case.json` `rules`, `{"bin/fonts": "rules.json"}`, places
    the program at that path in the case's copy, the rules beside it as
    `bin/fonts.rules.json` (`wrappa-test-handler rules <file>` reads one
    given). Under "Handlers in a `.wap` file", below.
  - **its kit mode** (no transcript or rules beside it) serves the kit types
    in `Tests/WrappaTestHandlerTypes/` (instructions in `KitTypes.swift`, the other extension points in `KitProviders.swift`) as one
    `WrappaHandlerProgram`.
  - `$HANDLER`, in a `.wap` file, a `.wap` or a `.json` file of the
    case's, is replaced by its path, as `$HELPER` is; a case that writes it
    runs in a copy of itself, and its `allow-paths` must cover it. A
    `.wap` file registering `$HANDLER` registers its kit mode.
- **`/bin/sh` scripts** in a case's folder, using nothing but the shell, so
  a handler is shown to work on a Mac without Xcode's tools. No case's
  handler is run by `python3`, `swift` or anything else the developer
  tools bring.

### Transcripts

A transcript is JSON lines, each one object, played in order by the replay
handler:

- `{"→": <pattern>}`: wrappa must send a message matching the pattern, as a
  subset (the rules above: `$absent`, `$matches`, and `{"$any": true}`,
  anything present). `{"$capture": "<k>"}` matches anything present and
  keeps it; `{"$ref": "<k>"}` matches what was kept. With `"or-end": true`,
  wrappa may close its end here instead, which ends the replay as done (a
  process wrappa had no more for).
- `{"←": <message>}`: sent as one line, each `{"$ref": "<k>"}` replaced by
  what was kept (the id wrappa gave a request).
- `{"←raw": "<text>"}`: sent as written, then a line break: a line that
  isn't JSON.
- `{"stdout": "<text>"}`, `{"stderr": "<text>"}`: a line written there.
- `{"→end": true}`: wrappa must close its end of descriptor 3 here.
- `{"none-within": <seconds>}`: wrappa must send nothing for that long.
  The one wait a transcript has, to show something isn't sent, never to
  wait for something to happen.
- `{"hang": true}`: nothing more is read or sent until the process is
  ended (a signal at its default ends it), or until wrappa, its parent, is
  gone, when it exits 1.
- `{"exit": <status>}`: exits at once.

Once the last `→` (or `→end`) line has matched, before what follows it is
played, the replay writes `replay: done` to standard error. When wrappa
sends something else, it writes `replay: mismatch at line <n>: <why>`,
answers that message (a request, or `hello`) with an `error` naming the
mismatch, and exits 3. Once the transcript is played, it waits for wrappa
to close its end, and any message before that is a mismatch.

### Watching (`"do": "watch"`)

M5f's: wrappa's side of a watch, below the build, a `handlers/` case
whose handler is read and run as under "Asking a handler" (`register`,
`replay`, `request`, `handler-time-limit`). `case.json`'s own keys:

- **`watch`**: the `watch` request's properties (`provider`, `phase`,
  `name`, `arguments`, `context`, and `process` if any), sent once, as a
  build arming a signal would send it (`$CASE_DIR` replaced).
- **`fields`**: the signal's fields' schema, each trigger's `data` is
  checked against; **`needs`**, the watchable's signature's.
- **`unwatch-after-triggers`**: the signal is disarmed, `unwatch` sent,
  once this many triggers were answered `ok`; without it, once a trigger
  fails.

Checked once the watch has ended and its process too: **`watch-result.json`**,
`{"triggers": [<each trigger's data that triggered the signal, in
order>], "error": null | <the watch's failure, as answers.json's error,
with message-contains>}`; `log.json`; the replay; no process left.

### Asking a handler (`"do": "ask"`)

wrappa's side of the transport, below the planner: the case's handler is
read as a `REGISTER` line reads it, and asked what a plan would ask it, in
the planning sandbox, through what the planner asks through (so signatures
are cached as a plan's are). Every case runs in a copy of itself, as one
with a `server` does (`$CASE_DIR` is the copy), in `mac` (given without
`home`). `case.json`'s keys:

- **`register`**: `{"path": "<from the case's folder>", "checksum":
  "sha256:…"}`, a `REGISTER`'s path and `--checksum`, the case's folder the
  registering file's.
- **`replay`**, above; **`request`**'s `allow-paths`, `allow-net-reqs` and
  `search-path`, as `plan/`'s; **`server`**, as under "Downloads and
  archives" (`$SERVER` is replaced in the case's `.json` files, so a script
  reads its URL from one).
- **`asks`**: a list, each sent in order once the last is answered:
  `{"send": {"provider", "action", "phase", "name"?, …the action's
  properties}}`, with `before`, done first: `{"copy": {"<path>": "<case
  file>"}}` (the case's file copied over the path, its modification time
  moved on as `touch` moves it), and `{"handler-gone": true}` (wait until
  no process runs from the case's copy, so a handler that exits between
  requests has exited before the next is sent, rather than racing it).
  `"new-wrappa": true` asks through another `Wrappa`, with the same
  configuration. **`asks-at-once`**: `true` sends them all at once instead.
- **`handler-time-limit`**: seconds, given to the `Wrappa` in place of the
  time limits on the asking actions, as a debug build's
  `WRAPPA_TEST_HANDLER_TIMEOUT` gives them (implementation-notes.md § "Code
  instructions"). `hello` keeps the tests' own limit, three minutes
  (`testHelloTimeLimit`), not wrappa's one: a full run starts so many new
  programs at once, more with two runs on one Mac, that a handler can take
  over a minute to start.
  **`hello-time-limit`**: seconds, `hello`'s limit, for a case about it
  (`hello-time-limit`).
- **`beside`**: `{"<name>": "<text>"}`, files written in the folder that
  holds the case's copy, which is outside what the build may read.
- **`after`**'s `absent`, paths that mustn't be there.

Checked once every ask is answered and wrappa has ended its handlers' processes
(as a finished plan does):

- **`answers.json`**, a list, one entry an ask: `{"response": <the
  handler's response message, as a subset>}`, or `{"error": …}`, the ask's
  failure as `error.json` states one (`{"code": "problems", "problems":
  [{"check": "handler-failed"}]}`), with `message-contains` and
  `message-lacks`, texts its message (or a problem's) must and mustn't hold.
- **`log.json`**: the entries given to `Configuration.log`, each
  `{"level", "category", "message"}`, checked as `events.json` is. A
  handler's standard output and error while it's asked are each a line in
  the `handlers` category.
- **`requests.json`**: every request the case's server got.
- **The replay**: for a case with `replay`, the `handlers` log must hold
  `replay: done` and no `replay: mismatch`.
- **No process is left**: none whose arguments hold the case's copy's path
  may be running. Any found is killed, and the case fails.

### Kit cases (`"do": "kit"`, `kit-*`)

`WrappaExtensionKit`'s side: `exchange.jsonl`, lines as a transcript's,
where the test driver plays wrappa: it sends each `→` line (`{"$ref":
"<k>"}` replaced; `{"→raw": "<text>"}` sends text as written; `{"→end":
true}` closes its end) and matches each `←` line the handler sends, as a
subset, `{"$capture": "<k>"}` keeping a value. `$WORK`, a folder of the
test's holding empty `tree/` and `temp/`, is replaced in it.

- **`transports`**: `["program", "in-process"]` unless it says otherwise.
  As a **program**, the exchange is played with `wrappa-test-handler` in
  kit mode, started as wrappa starts a handler (descriptor 3, unsandboxed:
  `HandlerDriver`). **In-process**, it's played with the kit's
  `HandlerServer` serving the same types directly, the driver answering the
  handler's own requests, `hello` given to its handshake: the same lines
  must match either way (implementation-notes.md § "Code instructions":
  both transports, one answer).
- **`exit-status`**: as a program, once the exchange is played, it must
  exit with this (`"0"`, or `"signal <n>"`).

## Handlers in a `.wap` file

A `plan/`, `lint/`, `fmt/`, `build/` or `launch/` case whose `.wap` file
registers an executable handler (M5b's and M5c's `code-*` cases): a code
instruction's program, asked by the planner as it would be by a person's
build, and in a build or a launch sent its work. One with `$HANDLER`,
`replay`, `rules` or `rules-script` runs in a copy of itself (as one with a
`server` does), so `$CASE_DIR` is the copy; one whose handler is a script of
its own is used where it is (a `build/` case with `builds` is copied
anyway). Its handler is one of:

- **the test handler's kit mode**, registered as `$HANDLER`
  (`REGISTER INSTRUCTION install-fonts $HANDLER`), its `allow-paths`
  holding `$HANDLER`: the kit's `INSTALL-FONTS` answering as the kit does;
- **its rules mode**, at a path `case.json`'s `rules` names, its answers
  scripted per request;
- **a rules script**, at a path `case.json`'s `rules-script` names
  (`{"bin/fonts": "rules.json"}`): a file whose first line is `#!` and the
  test handler's path, the rules after it, `$CASE_DIR` (and in a `launch/`
  case every placeholder) replaced, mode 755. The kernel runs it with the
  test handler as its interpreter, which answers by the rules in it. So the
  rules are the handler's own file, which it may read in any sandbox (an
  execute step's allows its implementation and its interpreter, not a file
  beside it), and the one file a build copies into an app for a launch, as
  for any script ([executable-handlers.md § "In a launch"](../../docs/extensions/executable-handlers.md#in-a-launch));
- **a `/bin/sh` script** of the case's (`tools/<name>`), which answers by
  the request's action, as the `handlers/` scripts do.

A rules file is a JSON list, each rule `{"when": <pattern>, "answer":
<the response's own properties>, "stderr"?: "<line>", "times"?: <n>,
"do"?: [<step>…]}`. A
request is answered by the first rule whose `when` it matches as a subset
(`$any`, `$absent`, `$matches`), `type` and `id` added to `answer`, each
`${NAME}` in its strings replaced by a variable the rule's work has (under
"A rule's work", below: the request's own `REQUEST_<NAME>`, and each `as`),
so an answer can name what only the request knows (`{"path":
"${REQUEST_TEMP}/patch.zip"}`, an execute step's `{"cab":
"${REQUEST_SOURCE}"}`), any other `${…}` left as written; and the
program writes `rules: <program> rule <n>` (counted from 1) to standard
error; one no rule matches is answered with an `error`, after `rules:
<program> no rule for <request>`. `hello` is answered with
`wrappa-extension/1`. As each request is answered on its own, a case holds
however wrappa shares processes between requests
([extension-protocol.md § "Processes"](../../docs/extensions/extension-protocol.md#processes)),
and a `when` is how a case checks what wrappa sent: a request that doesn't
match fails the plan with the `error`. `context.folder` is matched with
`$matches` on the copy's name (`"/<case>/?$"`), as the copy's path isn't
known when the case is written.

### A rule's work

A rule's `do` is what it does before it answers, in order, as an execute
step's work does (`Tests/WrappaTestHandler/RulesWork.swift`), each step one
of:

- `{"request": {…}, "expect"?: <pattern>, "as"?: "<NAME>"}`: one of the
  handler's own requests (`call`, `download`, `trigger`, `started`,
  `ready`, `belongs-to`, …; `type` and an `id` added), filled in as an
  answer is, its response matched against `expect` as a subset. With
  `as`, the response's `path` (or the whole response, as JSON) is given to
  the scripts after it as the variable `NAME`. `{"$number": "${NAME}"}`,
  in a request or an answer, is the number a variable holds:
  `{"action": "started", "path": "$HELPER", "pid": {"$number": "${SERVER}"}}`.
- `{"send": {…}}`: one of the handler's own requests, sent as `request`'s
  is, but not waited for: the work goes on, and may answer with it
  unanswered; a response that comes later is logged and ignored.
- `{"sh": "<script>", "as"?: "<NAME>"}`: run with `/bin/sh -c`, its output
  and error the handler's standard error, which must exit 0; with `as`, its
  output is kept as the variable `NAME` instead, a line break at its end
  taken off (a process it started in the background, with its own output
  sent elsewhere: `"$HELPER" --ready="$TEMP/s.ready" sleep 300 >/dev/null
  2>&1 & for i in $(seq 12000); do [ -s "$TEMP/s.ready" ] && break; sleep 0.05; done; cat
  "$TEMP/s.ready"`). It's given `TREE`, `TEMP` and
  `INPUT` (the request's, `INPUT` as JSON), `INPUT_<NAME>` for each of the
  input's top-level text properties (`file` as `INPUT_FILE`),
  `REQUEST_<NAME>` for each of the request's own top-level text and
  whole-number properties (`REQUEST_PATH`, `REQUEST_TEMP`, `REQUEST_SOURCE`,
  a `stop`'s `REQUEST_PID`), `SCRIPT_PATH` (the
  rules script's own path) and each `as`. A script that
  shows something is refused (a read its sandbox doesn't allow) tests it
  itself: `if cat … 2>/dev/null; then exit 1; fi`.
- `{"await": <pattern>}` (M5f's): waits for wrappa's next request to this
  process, which must match the pattern as a subset (filled in as a
  request is, so `{"action": "unwatch", "watch": "${REQUEST_ID}"}` names
  the request being worked on), answers it by the rules, as any request
  is (a rule for it counts), then goes on with the work: how a `watch`
  rule waits for its `unwatch` before answering, as the protocol has a
  watch answer only after its unwatch is answered.
- `{"stderr": "<line>"}`; `{"hang": true}`: nothing more until wrappa closes
  its end, or a signal ends it; `{"exit": <status>}`: exits, the request
  unanswered.

A step that fails stops the work, writes `rules: <program> rule <n> failed:
<why>` to standard error, and answers the request with an `error`.

A `plan/`, `lint/` or `build/` case's `case.json` may give
**`handler-time-limit`**, seconds, as a `handlers/` case does: its handlers'
time limits, the asking actions' and a `stop`'s minute, are shortened to it
(`hello` keeps its minute), so a case can show what happens when one passes without
waiting a minute. M5f's: an `unwatch`'s minute is shortened to it too
(`build/watchable-build-unwatch-never-answered`).

M5f's watch cases (`build/watchable-*`, `launch/watchable-*`) count a
`watch` rule's `times` from the `handlers` log, where a watch's standard
error goes in a build (at launch, the launch's log), as it isn't a step's
work.

### What's checked

Checked once the case has run, and the `Wrappa`'s handlers are ended:

- the case's expected file (`plan.json`, `error.json`, `diagnostics.json`,
  `expected.wap`), as the area says;
- **`log.json`**, if there is one: the entries given to
  `Configuration.log`, as `handlers/` checks them (a handler's standard
  error is a line each in the `handlers` category);
- for a replay, `replay: done` and no `replay: mismatch`; for rules, no
  `no rule for`, and each rule with `times` matched exactly that many times
  across every process and every build of a sequence, from the log, or for
  a request a step's work answers, from the build's `output` events, where
  a handler's standard error goes while it works (`"times": 1` on a
  `signature` rule says it was asked once, `"times": 0` that it never
  was). A `launch/` case's rules aren't counted;
- **no process is left** running from the case's copy, for a case run in one
  (any found is killed).

## Core modules (`core-*`)

M6b's: a core module's machinery, tested with **`testcore`**, a core module
only tests have (docs/implementation-notes.md § "Testing core modules"),
its `.wap` file `Tests/CoreModules/testcore/testcore.wap`, its
handlers `Tests/WrappaTestcoreHandlers/`, all registered at `./Handlers/`.
A `lint/`, `plan/`, `build/` or `launch/` case's `app.wap` imports it
with `USE testcore`.

- **`request`'s `core-modules`**: the core modules the caller gives
  (`Configuration.coreModules`), by name; `["testcore"]` without one, so
  `"core-modules": []` is a caller that gives none.
- **A `launch/` case's app** runs the debug-built launcher, whose table
  has `testcore`, as a release launcher's doesn't.
- **What `testcore` registers**, each through its namespace where it has
  one, and what the cases' expected files are written from:
  - **`STAMP`** (build and launch): `--text` (text, `stamped` by default),
    `--call` (bool) and one argument, `file` (a path in the app). It
    declares the program `echo` and the signal `stamped` (`file`, text);
    its work, "stamp <file>", writes `<text>` and a line break to the
    file in the tree (its folders made), triggers `stamped` with the
    file, then runs `/bin/echo stamped <file>`, whose output is the
    step's (at launch, the log's). With `--call`, it then calls
    `RUN echo called <file>`.
  - **`PEEK`** (build only): `--declare` and `--directly` (bools), and two
    arguments, `source` (a path of the Mac's) and `file` (a path in the
    app). It declares the program `cp`, and with `--declare` reading
    `source`. Its work, "peek <source>", runs `/bin/cp <source> <file>`
    in the tree, failing with `cp exited <status>` when it doesn't exit
    0; with `--directly` it instead asks its step for `source` in its
    work and copies it itself.
  - **`FETCH`** (build only): `--checksum` (text) and two arguments, `url`
    and `file` (a path in the app). It declares a download of `url`
    (pinned by `--checksum`, if given); its work, "fetch <url>", copies
    the file downloaded to `file` in the tree.
  - **a command runner**, `--match=^tc\s`: `tc <program> <argument>…` is its
    own, one execute step, "tc <program>", declaring the program. For a
    `RUN`, it runs the program, its output the step's, failing when it
    doesn't exit 0. As a process (a `START`), it declares `ready` and the
    stop input `{"signal": "TERM"}`, starts the program, sends `started`
    and `ready`, and waits for the program to end; its `stop` sends it
    `SIGTERM` and answers once it has ended.
  - **the path scheme `tc`**: `tc://app/<path>` used in the app is
    `Resources/<path>`; `tc://files/<name>` read from is its own to
    download, a file `<name>` holding `tc <name>` and a line break.
  - **an editor**, `--option=shout`: `EDIT --shout <file>` is one step,
    "shout <file>", upper-casing the file in the tree.
  - **the mount type `scratch`** (build and launch): the setting `target`
    (a path in the app); its place step, "make scratch <target>", makes the
    folder with a file `scratch` in it holding `scratch` and a line break;
    its remove step, "remove scratch <target>", removes it.
  - **the watchable `TICKS`**: one argument, `count` (an integer), and the
    field `tick` (an integer); watching, it triggers `{"tick": 1}` up to
    `{"tick": <count>}`, then waits to be unwatched.
  - **the watchable `REACHES`**: one argument, `program` (text), the field
    `program` (text), and the needs `{"fs-access": [{"program": "true"}]}`;
    watching, it asks its held context for the program (served in-process;
    a program asks nothing), triggers `{"program": <program>}`, then waits
    to be unwatched.
  - **the tool `echo`**: `--shout` (bool) and one argument, `word` (text);
    returns the word, in upper case with `--shout`.
  - **the tool `fail`**: no arguments; fails, "testcore's fail tool
    failed, as it always does".
- **`handlers/core-both-ways-*`** (`"do": "core"`): an `exchange.jsonl`,
  as a kit case's, played with `testcore`'s handlers as a program
  (`wrappa-testcore-handler`, started as a handler is) and in-process, as
  the builder serves a core module's: each request sent through a
  `CoreHandlerSession` (its held context, unsandboxed, its environment one
  a program's handler would have, which its work's programs mustn't get),
  the handler's own requests answered from the exchange, and its `hello`
  lines left out, as in-process has none; each response read under the
  exchange's id. The same lines must match either way
  (docs/implementation-notes.md § "Code instructions": "Tests run each
  core instruction both ways"). `$WORK` is replaced as in a kit case.
  `case.json`'s `module` names another core module whose handlers to play
  (`"rosetta"`: `wrappa-rosetta-handler` and `Rosetta`'s), testcore
  without one.

### The rosetta module (`rosetta-*`)

M6c's: the core module wrappa ships, `Modules/rosetta/`
(docs/modules/rosetta.md). Its cases give `"core-modules": ["rosetta"]`.
Whether the Mac has Rosetta, and what macOS does when its helper is
opened, are stood in for by **`WRAPPA_TEST_ROSETTA`**, read by a debug
build's rosetta handlers only (docs/implementation-notes.md § "Testing
core modules"):

- `present`: Apple silicon with Rosetta: the check passes;
- `missing`: Apple silicon without Rosetta: the check fails, and opening
  the helper succeeds without anything being opened;
- `declined`: as `missing`, but opening the helper fails, as when the
  person declines macOS's offer;
- `installs-after=<n>`: as `missing`, until the check has failed `<n>`
  times, then it passes;
- `intel`: an Intel Mac: nothing is checked.

Without it, a debug build checks the real Mac and opens the real helper,
so no case leaves it out where the check could fail. It's given:

- **to a build**, as `request`'s `core-environment` (`{"NAME": "value"}`),
  which the case's `Configuration` adds to the environment a core module's
  work is given at build (debug builds only);
- **to a launch**, as `case.json`'s `environment`, which the debug
  launcher passes to a core module's work as the launch's environment.

What a core module says a launch waits for goes to the launch's `log`,
which a `launch/` case checks there (docs/app-runtime.md § "The error
window" - what a launch waits for is written to the log).

### The wine module (`wine-*`)

M6e's: the wine core module at build, `Modules/wine/`
(docs/modules/wine.md). Its cases give `"core-modules": ["wine",
"rosetta"]`, as the module uses rosetta.

- **`lint/` and `plan/` cases** use the module's own table of versions,
  so they name real build ids (`wine::macfixes-11.23-build4`) and its
  real URLs and checksums; a plan downloads nothing.
- **`build/` cases** (`wine-build-fake-*`) run a **fake Wine**: the
  case's `server/` holds `wine-fake-1.0-build1-macos-x86_64.tar.xz`, a
  Wine-shaped folder whose `bin/wine` and `bin/wineserver` are shell
  scripts. Each logs what it was asked, a line per call and an
  environment line after each `wine` (`WINEPREFIX`, made relative to
  `Contents/`, `USER`, `WINEDEBUG`, `WINEMAC_ACTIVATION_POLICY`,
  `WINEMSYNC`, `DYLD_LIBRARY_PATH`), to `SharedSupport/wine-calls.log`.
  `wine wineboot` makes a prefix's skeleton, with links out of it as
  Wine's own does (`z:` to `/`, the profile's folders to `$HOME`); `wine
  start /wait /unix <path>` runs nothing, but a program named
  `*nodisplay-once.exe` prints Wine's no-display error the first time,
  `*nodisplay.exe` every time, and `*fails.exe` exits 3; `*runs.exe
  <name> <arguments>` runs `SharedSupport/wine/lib/fake/<name>` with the
  arguments to its end, and `*spawns.exe` leaves it running. A case puts
  a copy of the test helper there (`ADD $HELPER
  SharedSupport/wine/lib/fake/services.exe`), so it stands in for one of
  Wine's programs: run from Wine's folder, as the runner finds them, and
  named by its first argument (`services.exe`, a system program, or
  `game.exe`, not one). `wineserver --foreground` writes its socket where
  Wine's server does, and removes it on `-k`, or, when the prefix holds
  `.fake-server-lifetime`, after that many seconds by itself, logging
  `wineserver exited by itself`. `wine regedit /S 'C:\windows\temp\<file>'`
  appends the file, made UTF-8 from UTF-16 and its line breaks `\n`, to
  `SharedSupport/regedit.log`, so a case checks each regedit file's
  contents, in the order they were run (M6f's review).
- Their `core-environment` gives the module's test hooks
  (docs/implementation-notes.md § "Testing core modules"):
  `WRAPPA_TEST_WINE_VERSIONS`, a table of versions with the fake's,
  `$SERVER` its URL; `WRAPPA_TEST_WINE_IMAGES=folder`, packing a prefix
  into a folder (`wine-prefix.dmg.folder`) instead of a disk image;
  `WRAPPA_TEST_ROSETTA=present`; and, in a case about it,
  `WRAPPA_TEST_WINE_WAIT`, the leftover wait's limit in seconds.
- M6f's cases add **`WRAPPA_TEST_WINE_DOWNLOADS`**, the module's pins
  (`winetricks`, `cabextract`, `dxmt`, `dxvk`) in place of its own, each
  `{"url": "$SERVER/…", "sha256": …}`, served from the case's `server/`:
  a fake `cabextract` archive (its `bin/cabextract` a script printing
  `cabextract fake 1.12`), DXMT's and DXVK's laid out as theirs are with
  text for DLLs, and a fake `winetricks` script (`WINE::WINETRICKS
  --script=$SERVER/winetricks`) that logs what it's given and found to
  `wine-calls.log`, downloads with `curl` into its cache by a relative
  path, runs `wine start`, and waits with `$WINESERVER -w`; the verb
  `refused` asks for a URL nothing allows instead. A case's `check`, a
  script put in Wine's `lib/fake` and run as `*runs.exe check …`, logs
  what the prefix holds while a step's mounts are placed:
  `link:<path>` a link's target, `file:<path>` a file's text,
  `write:<path>` writes `written` there, and `reg:<file>` copies one of
  the registry's files beside the prefix as `during-<file>`, and, in a
  case whose `check` has it, `sed:<file>:<script>` edits one of the
  prefix's files with `sed`, as Wine saving a program's change would. A Mac's
  drive names `/Volumes/wrappa-fixture-drift`, which isn't there: only
  its link is checked.
- M6g's **`launch/` cases** (`wine-launch-*`) build an app with the fake
  Wine and open it headless, so the module's launch is followed with no
  Wine and no disk image: the app's `launch` environment has the same
  hooks, and Wine's session is placed under the case's `$HOME`
  (`Library/Caches/wrappa/wine/<id>/`), its `prefix` a folder, as
  `FolderImaging` lays it, with `.prefix.folder-imaging.json` beside it
  while it's attached, so a case checks the session was closed by that
  file's absence. Their `check` (made by the case's `app.wap` with
  `ADD $CASE_DIR/check …`, so the build is given `allow-paths:
  ["$CASE_DIR"]`) logs to `check.log` beside the prefix, and also has
  `grep:<file>:<text>`, how many of a prefix file's lines hold the text,
  `future-log:<path>:<line>`, which writes the line to a file dated an
  hour ahead (a game's log written since its program started), and
  `ready:<path>`, which touches the file and sleeps, for a case that
  quits the app while a program runs.

Real Wine is never run by a fixture: `RealWineTests` does, when
`WRAPPA_TEST_WINE_ARCHIVE` names a Wine archive, in a Screen Slots login
only. It gives the module `WRAPPA_TEST_WINE_GRAPHICS=null` (Wine's null
display driver, seeded into the prefix's `user.reg` before `wineboot`, so
no program opens a window) and `WRAPPA_TEST_WINE_IMAGES=folder`, and its
launch test gives the debug launcher the same.

## `own-launcher/`

M6h's: one case, `fake-wine`, an app built with `APP --executable` and the
fake Wine (as `launch/`'s `wine-launch-*` cases build theirs, placeholders
and `server/` the same), which `OwnLauncherTests` then opens as a caller's
own launcher would (docs/modules/wine.md § "A caller's own launcher"):
through `WrappaRuntime`, `RosettaKit` and `WineKit` alone, never
`WrappaLaunch`. It finds the module's stores by name and locks
`prefix-data`, opens Wine's session on `FolderImaging`'s folder, starts the
fake `wineserver --foreground`, leaves `overlay.exe` running
(`*spawns.exe`), runs `game.exe` (`*runs.exe`, the test helper's `lines`
to `/dev/stdout`) streaming its output and finding it by exe name, shuts
Wine down naming `overlay.exe` a leftover (so the grace period isn't
waited out), and closes the session. The area is no `launch/` case, as no
launcher of wrappa's runs it.

## `wine/`

M6d's: what the wine module's library, `WineKit`, does with no Wine
(docs/modules/wine.md), run by `WineKitTests` with no wrappa target in
between. A case's `case.json` has `do`, saying which kind it is, and
`$WORK` is replaced in it and its expected files by a temporary folder of
the test's own, in which `request`'s `files` (paths, a folder's ending in
`/`) are made empty before the case runs.

A `.reg` file is compared **by keys and values, not formatting**: each
file is read (Wine's `WINE REGISTRY Version 2` or `REGEDIT4`), and its
keys, each with its values, compared as sets, keys and value names
without case, a value's data by its type and contents, a deletion
(`[-key]`, `"name"=-`) as one. A file the case doesn't list isn't
compared.

- **`registry-edit`**: `before/` holds the prefix's `.reg` files
  (`system.reg`, `user.reg`, `userdef.reg`, those the case needs), and
  `request`'s `edits` lists what `EDIT` gives, in order:
  `{"registry": "<key>\\<name>=<data>"}`, `{"registry-remove": "…"}`,
  `{"registry-import": "<a file of the case's>"}`. `after/` holds the
  files as they must be, or `error.json`, with `message-contains`, the
  failure.
- **`registry-layers`**: `before/` the prefix's files, and `request`'s
  `layers`, in the order placed, each `{"file": "<a .reg of the
  case's>", "owns": [<key>, {"key": …, "value": …}], "include-32-bit":
  false}` (`true` when left out). The layers are composed: `composed/`
  holds the prefix's files after, and `record.json`, if there, what came
  from where as a subset: `{"from": [{"key": …, "value": …, "layer":
  "<file>"}]}`, one for each owned value written (`"value": null` for a
  key's default). Then, with `wine-wrote/` (the files as Wine left them),
  they're split: `split/` holds each layer's file after.
- **`pack-registry`**: `before/` the prefix's files, `request`'s `home`
  (the home folder of the Mac that packs), and `after/` the files once
  packing's clean-up has run.
- **`record-write`**: `request`'s `record` (`version`, `has`, `drives`)
  and `image` (the text of the image file to hash); `wine-prefix.json`
  is the record written, as a subset, and `shadow.txt`, if there, the
  shadow's name and a line break.
- **`record-read`**: `wine-prefix.json` is read, with `request`'s
  `unpack-with` (the version laid in, for `--unpack`) if given;
  `read.json` is what was read, as a subset, or `error.json` the failure.
- **`environment`**: `request` gives `at` (`build` or `launch`),
  `contents` (the app's `Contents`, at build the tree), `prefix`, `has`
  (the version's features), and optionally `gstreamer-store`,
  `inherited` (the environment otherwise passed on), `variables` and
  `plugins` (a caller's own), and `accessory` (a caller's program kept
  as an accessory, M6h). `environment.json` is the environment a
  Wine process gets, as a subset (`{"$absent": true}` for a variable it
  mustn't have).
- **`command`**: `request`'s `command` (a `RUN`'s raw command), `contents`
  and `prefix`; `reading.json` is how it's read, as a subset:
  `{"claimed": true, "program": "<path>", "arguments": […]}`, or
  `{"claimed": false}` for a command that isn't Wine's; or `error.json`.

The rest of `WineKit` (shutting Wine down against a fake `wineserver`,
drives and links on disk, a session's state, the folder stand-in for disk
images, and opt-in real disk images with `WRAPPA_TEST_DISK_IMAGES=1`) is
tested by unit tests in `Tests/WineKitTests/`
(docs/implementation-notes.md § "Testing Wine").

## `hash/`

A `tree.json` describing a tree of files, made at test time (git can't hold
empty folders, modes or times), `case.json`'s `path`, in it, to hash, and
`expected.txt`, exactly what `wrappa hash` prints (`sha256:<hex>`):

```json
{"entries": [{"path": "bin/tool", "type": "file", "contents": "…", "executable": true},
             {"path": "to-a", "type": "link", "target": "a.txt"},
             {"path": "empty", "type": "folder", "mode": "0700"}]}
```

Entries are made in order, their folders as needed; a file is 644, or 755
when `executable`, `mode` (octal text) overriding either; `mtime` and
`xattrs` are set too. `nix-hash-path`, if given, is what `nix-hash` hashes
for the cross-check, where Nix is installed.

## `lint/`

An `app.wap` (and any modules), a `case.json` with a `request` as `plan/`'s,
and `diagnostics.json`, what `wrappa lint` reports:

```json
{"errors": [{"check": "wrong-context", "at": {"line": 3}}],
 "warnings": [{"check": "backslash-ends-word", "at": {"line": 2}}]}
```

Compared as a subset, so arrays are exact: every error is listed, in line
order, as the report orders them. A list left out is empty: `errors`,
`warnings`, and `unchecked`, the uses lint couldn't check
(`LintReport.unchecked`), each `{"keyword", "reason", "at"}`. A case whose `.wap` file registers a handler is
under "Handlers in a `.wap` file", above.

## `fmt/`

An `input.wap` and the `expected.wap` `wrappa fmt` writes from it,
compared exactly. Formatting `expected.wap` must leave it as it is, and
neither may give a note, unless the case has `notes.json`: the notes both
give, as a subset (`[{"check": "signature-unknown", "at": {"line": 4}}]`).

A case with a `request` (its `allow-paths`, as `--allow-path` gives them)
runs in a copy of itself, its handlers placed as under "Handlers in a
`.wap` file", above, and is formatted as the file at its path in the copy
(`format(_:file:access:)` given the full path as `file`), so a relative
path in it, a module's or a program's, is read from the copy.
