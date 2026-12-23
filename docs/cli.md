# The `wrappa` CLI

`wrappa` is the command-line interface to the wrappa Swift package. It checks,
plans, formats and builds [`.wap` files](glossary.md#wap-file)
([wrapp/overview.md](wrapp/overview.md)), and manages what builds keep: the
[stores](glossary.md#store) and the [layer](glossary.md#layer) cache. It parses
arguments, calls the package and prints what comes back: the package is the
product, and everything the CLI does can be done from Swift
([swift-api.md](swift-api.md), which maps each command and flag).

| Command | Does |
| --- | --- |
| [`wrappa lint`](cli/lint.md) | Checks a `.wap` file, planning its [target](glossary.md#target), without building it |
| [`wrappa plan`](cli/plan.md) | Prints what building a [stage](glossary.md#stage) would run |
| [`wrappa build`](cli/build.md) | Builds a stage into an [app](glossary.md#app) |
| [`wrappa fmt`](cli/fmt.md) | Writes `.wap` files in the one style |
| [`wrappa store`](cli/store.md) | Lists and removes stores |
| [`wrappa clean layers`](cli/clean.md) | Removes every layer, or prunes them |
| [`wrappa hash`](cli/hash.md) | Prints a folder's or file's checksum, for `ADD --checksum` |
| [`wrappa module`](cli/module.md) | Runs a module's [tool](glossary.md#tool) |
| [`wrappa lsp`](cli/lsp.md) | A language server for code editors |

A failure prints `error:` and its reason, except where `wrappa build` shows
it in its table ([Failures in the table](cli/build.md#failures-in-the-table)). A problem
in a `.wap` file names its file and line, and every problem its [check id](#check-ids)
(`app.wap:4:1: error[path-not-allowed]: …`). Every command exits with one of:

| Code | Means |
| --- | --- |
| 0 | It succeeded. Warnings don't change it. |
| 1 | It failed: a build or plan that failed, `lint` finding an error (warnings alone exit 0), `fmt --check` finding a file that isn't formatted, a store that couldn't be removed. |
| 2 | The command line was wrong: an unknown command or option, a missing argument, a value that doesn't parse. Nothing was done. |
| 128 + the signal's number | A build was stopped by a signal and cancelled: 130 for Ctrl-C (`SIGINT`), 143 for `SIGTERM`, 129 for `SIGHUP`, as a shell reports a program a signal ended ([Stopping a build](cli/build.md#stopping-a-build)). |

A relative path given on the command line (the `.wap` file, `--out`,
`--input`, `--allow-path`, `--icon`) is from the current directory, as any
command's is, not the `.wap` file's folder or the app. The CLI makes each
absolute before calling the package.

## The version

```text
wrappa --version
```

Prints wrappa's version and its builder's revision, on one line, and exits 0:

```text
$ wrappa --version
wrappa 0.0.0-dev (builder revision bf8cb2632f97617f)
```

- **The version** is the release's (`0.1.0`). A build from source has the
  version of the last release on its branch, or `0.0.0-dev` before the
  first. It's `Wrappa.version` ([swift-api.md § "Configuring"](swift-api.md#configuring)),
  and every plan records it.
- **The builder's revision** is a hash of the package's sources, which every
  layer key holds, so two builds of wrappa with the same version but other
  sources (a source build after a change) restore none of each other's
  layers ([building/what-builds-keep.md](building/what-builds-keep.md#layers)).
  It's `Wrappa.builderRevision`.

## A typical workflow

A `.wap` file is checked, planned, built and opened, in that order. These
commands are run in the folder of the examples gallery's Stay Awake
(`examples/stay-awake/`): an `app.wap` and the shell script it adds.

`wrappa lint` prints nothing when the file has no problems. Here it finds
one: the script is outside the app, and nothing lets the build read it.
`path-not-allowed` is the check that found it
([check-ids.md](check-ids.md#path-not-allowed)).

```text
$ wrappa lint app.wap
app.wap:4:1: error[path-not-allowed]: /Users/you/stay-awake/stay-awake.sh is outside the app, and nothing allows reading it: allow it (--allow-path), pin it with --checksum, or give it as an input
$ wrappa lint app.wap --allow-path stay-awake.sh
$
```

`wrappa plan` prints each statement as it will run, and the disk space the
steps need.

```text
$ wrappa plan app.wap --allow-path stay-awake.sh
APP --name="Stay Awake" --default-id=com.example.stay-awake
ADD /Users/you/stay-awake/stay-awake.sh MacOS/stay-awake.sh
LAUNCH MacOS/stay-awake.sh
needs no space for steps
```

`wrappa build` runs the steps, signs the app and installs it at `--out`.
In a terminal it draws a table of what it runs, each step's time in the
gutter on its left ([Progress](cli/build.md#progress)).

```text
$ wrappa build app.wap --out "Stay Awake.app" --allow-path stay-awake.sh
──────────┬─ Building app.wap
          │
     0.0s │  ADD stay-awake.sh MacOS/stay-awake.sh
          │
     0.1s │  Signed (ad hoc)
     0.0s │  Moved to ~/"stay-awake/Stay Awake.app"
          │
──────────┴─ Built in 0.2s (1 step ran, 0 restored from cache)
$ open "Stay Awake.app"
```

A second build with nothing changed restores its step from the
[layer](glossary.md#layer) cache instead of running it, so its row says
`cached`, muted ([building/what-builds-keep.md](building/what-builds-keep.md#layers)):

```text
$ wrappa build app.wap --out "Stay Awake.app" --allow-path stay-awake.sh
──────────┬─ Building app.wap
          │
   cached │  1 step
          │
     0.1s │  Signed (ad hoc)
     0.0s │  Moved to ~/"stay-awake/Stay Awake.app"
          │
──────────┴─ Built in 0.1s (0 steps ran, 1 restored from cache)
```

## Check ids

Each problem carries the id of the check that found it, for a tool or a
test to match on rather than its message, which may change. An id is
kebab-case, as `WrappaError`'s codes are
([swift-api.md § "Failing"](swift-api.md#failing)), and is stable once a
release has it. Planning reports problems with the same ids, as a plan
fails for the same reasons `lint` does.

The CLI prints each problem with its id in brackets after its level, as
ShellCheck does: where it is, if anywhere, then `error[<id>]:` or
`warning[<id>]:`, then its message.

```text
app.wap:4:1: error[path-not-allowed]: /Users/you/stay-awake/stay-awake.sh is outside the app, and nothing allows reading it: allow it (--allow-path), pin it with --checksum, or give it as an input
app.wap:1:1: warning[unread-input]: --input fullscreen is given, but the target never reads input.fullscreen
error[no-app-id]: the app has no id: give it one with APP --default-id, or the build's app id
```

`lint`, `plan` and `build` print problems so. `build` prints planning's
errors so, and draws no table; it draws planning's warnings in its table,
under their statements, each ending with its id
([Warnings in the table](cli/build.md#warnings-in-the-table)). A failure that isn't a problem in a `.wap` file
mostly has no id. A step's failure is shown in its row's cap
(`╰─ Exited with status 1`), followed by `[<check-id>]` when it has one
([Failures in the table](cli/build.md#failures-in-the-table)). A warning the build
comes across as it runs, such as a `LAYER-HINT` not followed, is shown
under its statement ([Warnings in the table](cli/build.md#warnings-in-the-table)). The language server shows the id beside the problem, linked to
its section on the website
([language-support.md § "The language server"](language-support.md#the-language-server)).
Each id is explained in
[check-ids.md](check-ids.md), with an example of its mistake and its fix
where one `.wap` file can show it.
