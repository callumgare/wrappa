# Fixtures

Spec-first test cases: what the spec says a boundary of wrappa does, written
before the code, as data. One folder per case, under the area it tests:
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

An expected JSON file states only what its case is about, and is compared as a
subset of the output (`JSONSubset`): other keys are ignored, arrays match by
element and length, `null` means present and null, and `{"$absent": true}`
means the key mustn't be there. `$CASE_DIR` (the case's folder) and `$HOME`
(its `mac.home`) are replaced before comparing.

`_runner/` holds the runner's own cases.

## `build/`

A `Wrappfile` and what it reads, and a `case.json` with a `request` as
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
  (`{"code": "step-failed"}`). `"message-contains": ["…"]` lists texts its
  message, or one of its problems', must hold: what the spec says a failure
  names. `plan/`'s `error.json` takes it too. A `download-failed` error has
  `failures`, each URL tried and why (`[{"url": "$SERVER/a.txt"}]`).

### Events

A case may also have `events.json`, checked against the build's events as
`wrappa build --events json` prints them (a list of objects, each with its
`kind`), whether the build succeeds or fails. It's a list of expectations,
each checked against the whole list of events on its own:

- `{"$inOrder": [ … ]}`: each element matches an event as a subset, in
  that order, with any others between them.
- `{"$inOrder": [ … ], "$only": <pattern>}`: the events matching
  `<pattern>` (as a subset) are exactly those listed, in that order: none
  more, none fewer.

```json
[{"$inOrder": [{"kind": "step-finished", "step": {"number": 1}}, {"kind": "trigger", "signal": "phase"}]},
 {"$inOrder": [{"kind": "trigger", "data": {"name": "a"}}], "$only": {"kind": "trigger"}}]
```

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
  origin, is replaced in the Wrappfile, `case.json` and the expected files.
- `request`'s `allow-net-reqs`, as `--allow-net-req` gives them.
- `requests.json`: every request the server got, in order, as
  `[{"method": "GET", "path": "/x"}]`.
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

- `$HELPER`, written in its Wrappfile or `case.json` (an allowed path, the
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
  to wait for (`until [ -e a.ready ]; do sleep 0.05; done`) rather than for a
  while.
- `$RUN`, replaced wherever `$HELPER` is by an id of the run's own. A tag
  is written `--tag=<name>-$RUN` (and so in `not-running` and any expected
  file the tag ends up in), so it's this run's alone: another checkout
  testing at the same time never finds, or kills, its processes.
- `request`'s `search-path`, the folders programs are looked up on
  (`Configuration.searchPath`). Without one, a case is given macOS's own
  (`/usr/bin`, `/bin`, `/usr/sbin`, `/sbin`), so it plans the same whatever
  the test's `PATH` holds. A `plan/` or `lint/` case takes it too.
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
    `wrappa.layers.removeAll()`), `copy` (`{"<path>": "<case file>"}`: the
    case's file copied over the path, such as `{"Wrappfile":
    "Wrappfile-2"}`), `write` (`{"<path>": "<text>"}`, its folders made, a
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
  - **built from the case's `Wrappfile`**, as a `build/` case's is (its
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
  (`{"NAME": "value"}`). It's killed, and the case failed, after 60 s.
  `--headless` runs the launch with no `NSApplication`: no Dock icon, and
  no window ever appears, so every launch that ends by itself ends before
  any window. `--record-ui` appends one JSON object a line for each thing
  the launcher's UI is asked to do (implementation-notes.md § "Running the
  launcher headless"):
  - `{"kind": "loading-shown"}`: the loading window;
  - `{"kind": "error-shown", "message": "<what it says>", "log": "<the
    launch's log>"}`: the error window, dismissed at once;
  - `{"kind": "finished", "exit-status": <n>}`: the launcher about to exit.
- **Placeholders**, replaced in the `Wrappfile`, `launch.json` and every
  JSON file of the case's (a copy of it, `$CASE_DIR`): `$WORK`, `$HOME`
  (`$WORK/home`), `$TMPDIR` (`$WORK/tmp`, no `/` at its end), `$HELPER`
  and `$RUN` (as under "Processes", above: a tag is `--tag=<name>-$RUN`),
  `$MAC_ARCH` (this Mac's own architecture, `hw.optional.arm64`, not the
  test process's) and `$MAC_MACOS` (`<major>.<minor>`). In `result.json`
  only, once the launcher has run: `$APP` (the app), `$APP_ID` (its bundle
  id) and `$LOG` (the launch's log: the newest log in
  `$HOME/Library/Logs/wrappa/$APP_ID/` that `prepare` didn't write).
- **`case.json`'s keys**:
  - `prepare`: `write` (`{"<path>": "<text>"}`, its folders made) then
    `age` (`{"<path>": <seconds>}`, its modification time that long ago),
    done before the launch; a path is from `$WORK` unless absolute;
  - `quit`: `{"signal": "TERM", "when-file": "$HOME/ready"}`, the signal
    (`TERM`, `INT`, `HUP` or `KILL`) sent to the launcher once the file
    exists (a helper's `--ready`, or a script's `touch`), failing the case
    if it doesn't within 30 s;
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

A `Wrappfile` (and any modules), a `case.json` with a `request` as `plan/`'s,
and `diagnostics.json`, what `wrappa lint` reports:

```json
{"errors": [{"check": "wrong-context", "at": {"line": 3}}],
 "warnings": [{"check": "backslash-ends-word", "at": {"line": 2}}]}
```

Compared as a subset, so arrays are exact: every error is listed, in line
order, as the report orders them. `warnings` left out isn't compared.

## `fmt/`

An `input.wrappfile` and the `expected.wrappfile` `wrappa fmt` writes from it,
compared exactly. Formatting `expected.wrappfile` must leave it as it is, and
neither may give a note.
