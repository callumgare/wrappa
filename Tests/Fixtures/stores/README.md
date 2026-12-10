# `stores/`

What a build, or `wrappa store`, leaves on disk: stores' folders, their lock
links and files, `store.json`, the index of apps. Every case runs with test
`Roots` (a fresh temporary home, temporary folder and shared downloads
folder), so nothing reaches the real `~/Library`. In this area `$HOME` is
that temporary home (cases give `mac` without `home`) and `$TMPDIR` its
temporary folder; `$CASE_DIR` and `$HELPER` are as elsewhere.

A case's `case.json` has either a `request`, as `build/`'s (plus
`"lock-wait": "<duration>"`, `BuildRequest.lockWait`), and the case builds
the app into a temporary folder; or a `command`, `{"store": [<args>…]}`,
which runs `wrappa store <args>…` against the same roots.

Before the command:

- **`before.json`** `"files"`: paths to make, each
  `{"contents": "<text>"}` (parents made), `{"link": "<target>"}` (a
  symlink, written as given) or `{"folder": true}`.
- **`before.json`** `"hold-locks"`: for each
  `{"file", "kind", "app", "for"?, "until"?}`, the runner starts
  `$HELPER --tag=<case name> hold-lock <file> --kind=<kind> --app=<app> [--for=<duration>] [--until=<file>]`
  and waits for its first stdout line, `held`. The helper opens `<file>`
  (following links), takes `flock(LOCK_EX)`, writes the holder
  `{"pid": <its own pid>, "kind", "app", "since": <now, ISO 8601>}` over the
  file's contents, prints `held`, then holds the lock until `--for` has
  passed or the `--until` file exists (it then closes the file and exits) or
  it's killed. `"until": "lock-waiting"` lets go when the build reports its
  first `lock-waiting` event (the runner then makes the file), so a case about
  waiting sees the wait however loaded the Mac is. Without `for` or `until`
  it's held until the runner stops it, after the checks below.

After the command, while the hold-locks still hold:

- **`stores.json`**: an object keyed by path (`*` matches any run of
  characters within one path component, dotfiles included), each:
  - `{"$absent": true}`: nothing there (no match, for a glob);
  - `{"file": {}}`, `{"file": {"contents": "<text>"}}` or
    `{"file": {"json": <subset>}}`: a file, its text exactly, or its text
    parsed as JSON and compared as a subset;
  - `{"store": {"contents": …, "lock": …, "store-json": …}}`: a store's
    folder, each key optional. `contents` maps a path from `contents/` to
    `{"contents": "<text>"}`, `{}` or `{"$absent": true}`. `lock` is `null`
    (no `lock` entry in the folder) or `{"link": "<readlink text, exactly>",
    "relative": <bool>, "resolves-to": "<path>"}`. `store-json` is
    `store.json` parsed, as a subset. A store with `store-json` is also read
    back with `WrappaRuntime`: `StoreLocation` from its recorded app, key,
    retention and sharing must give this folder, and `checkDeclaration()`
    must pass.
- **`app.json`**, **`error.json`**: as `build/`'s.
- **`events.json`**: a list of events, each a subset of one of the build's
  events (`wrappa-events/1`), found in this order in the stream; events
  between them are ignored.
- **`output.json`**: the command's stdout, parsed as JSON, as a subset.
- **`result.json`**: `{"exit": <code>, "output-contains": ["…"]?, "within": "<duration>"?}`:
  its exit status, texts its stdout and stderr together must hold, and how
  long it may take at most.

Locking between processes, the holder read by a refused taker, and a remove
racing a make are unit tests in `WrappaRuntimeTests`, not cases here.
