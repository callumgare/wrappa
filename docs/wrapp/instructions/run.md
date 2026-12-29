# RUN

Runs a shell command, sandboxed, as a Dockerfile's `RUN` does: what it
changes in the app is kept, and a step that exits non-zero fails the build.
With [`--detach`](#run---detach) it starts a process that runs beside the
statements after it.

```wrapp
RUN [--network=none|default] [--uses=<program>]… [--timeout=<duration>] [--<runner option>[=<value>]]… <command>

RUN   # with the same options
  <command>
  …
[WITH
  <ON or MOUNT>
  …]
END

RUN --detach <command> [AS <name>]   # with the same options

RUN --detach AS <name>   # with the same options, and a WITH as above
  <command>
  …
END
```

```wrapp
RUN chmod +x MacOS/stay-awake.sh
RUN mkdir -p Resources/games && cp -R Resources/bass-cd-1.2 Resources/games/bass
RUN --network=default ./fetch-translations.sh          # a command that needs the network
RUN --timeout=2h wine setup.exe                        # with the wine module
RUN --detach ./serve.sh AS server                      # runs beside the steps below
```

| Option | Does |
| --- | --- |
| `--detach` | Runs the command beside the statements after it, until its [`STOP`](stop.md) or [`WAIT`](wait.md) ([`RUN --detach`](#run---detach)). |
| `--network=none\|default` | Whether the command may reach the network: `none`, the default, or all of it. |
| `--uses=<program>` | Allows a program the command runs, other than its first word. |
| `--timeout=<duration>` | Ends the process and fails the step after that long (`30m`). |
| `--<runner option>` | An option of the command runner that runs the command, such as the wine module's. |

Several commands can be written as a block, which stops at the first that
fails:

```wrapp
RUN
  mkdir -p Resources/games
  cp -R Resources/bass-cd-1.2 Resources/games/bass
END
```

A `WITH` puts a store, a file of the Mac's, a download or a module's mount in
the app for the command ([MOUNT](mount.md)), and reacts to what the command does
while it runs ([syntax.md § "`WITH`: what's attached to a statement"](../syntax.md#with-whats-attached-to-a-statement)):

```wrapp
RUN
  ./install-data.sh
WITH
  MOUNT fetch --url=https://cdn.openttd.org/opengfx-releases/7.1/opengfx-7.1-all.zip \
      --sha256=928fcf34efd0719a3560cbab6821d71ce686b6315e8825360fba87a7a94d7846 --target=opengfx.zip
  ON OUTPUT CONTAINS "Installation complete" THEN STOP
  ON QUIET --for=10m THEN FAIL "The installer stopped making progress"
END
```

**Good to know**

- **These are a build's rules.** In a `LAUNCH` block a `RUN` isn't sandboxed:
  it runs as the person who opened the app, with the launcher's environment,
  and reaches the network and their files
  ([LAUNCH § "The block form"](launch.md#the-block-form)).
- **A `RUN` has no network unless it's given `--network=default`.** A
  download is better made by `ADD --checksum` or a `fetch` mount, which
  wrappa caches.
- It starts in the app's `Contents/`, so a relative path is in the app.
- It reads the app, macOS's own files and what the build may read, and
  writes only the app, its mounts and a temporary folder.
- Its environment is only `PATH`, `HOME`, `TMPDIR` and `LANG`, nothing of
  yours. A command sets more with `env` or `export`.
- A `$` starts a `.wap` file's value, so a shell variable in braces is
  written `$${HOME}`. `$HOME` works as it is.
- A layer is kept after it, unless a process is alive or a mount in place,
  keyed on its command as planned, not on what it downloaded.

> **Familiar with Docker?** It's the shell form, `/bin/sh -c "<command>"`.
> Unlike Docker's, `--network=none` is the default, so what a build reaches
> is written in the `.wap` file, and Docker's `host` isn't taken. `--detach` is
> `docker run --detach`'s, which Docker's `RUN` has no form of. Docker's
> `RUN --mount` is a [`MOUNT`](mount.md) in the `RUN`'s `WITH`.

<details>
<summary>Full rules: the shell, the sandbox, programs, environment, processes and ending early</summary>

**`RUN` runs its command with a shell**, as a Dockerfile's shell-form
`RUN` does: `/bin/sh -c "<command>"`. The command is everything after
`RUN`'s options, handed to the shell as written once `${…}` values are
read in, each quoted so the shell gets exactly the value, and continued lines
joined, so the shell does the word splitting, quoting, pipes and `&&`. A `#`
in the command is the shell's: a comment is only a line of its own, as in a
Dockerfile ([syntax.md § "A raw command"](../syntax.md#a-raw-command)). It's raw: the line grammar reads
no further into it ([syntax.md](../syntax.md)).

- **Written as a block**, its command is the lines to its `END`, run by one
  `/bin/sh -e -c "<lines>"`, so the first that fails ends the step
  ([syntax.md § "A command as a block"](../syntax.md#a-command-as-a-block)).
- **The step starts in the tree's `Contents/`**, so a relative path is in the
  app, as everywhere in a `.wap` file ([syntax.md](../syntax.md)), and an absolute path
  is the Mac's. Nothing in the command is rewritten.
- **A sandbox (`sandbox-exec`) keeps it to the build**: it may read and write
  the app, its mounts and its temporary folder. It may read and run the Mac's
  own system files, what the build may read outside the app, and the programs
  it uses. It may reach the network only with `--network=default`. It may
  reach nothing else, not the person's files
  ([isolation.md § "RUN's sandbox"](../../isolation.md#runs-sandbox)).
- **`--network=none|default`** says whether the command may reach the
  network, as Docker's `RUN --network` does. `none`, the default, refuses
  every request; `default` allows the whole network, as the sandbox can't
  allow one host and refuse another
  ([isolation.md § "Programs' own requests"](../../isolation.md#programs-own-requests)).
  A download the step needs is better pinned, with a `fetch` mount or an
  `ADD`, which wrappa makes and needs no `--network`.

  A `RUN` never shares more of the Mac than `default` gives.
- **A command runner may rewrite its command, or run it itself**, when
  one is registered that takes it
  ([extensions/extension-points.md § "REGISTER COMMAND-RUNNER"](../../extensions/extension-points.md#register-command-runner)).
- **An option `RUN` doesn't have is the command runner's**, for the runner
  that runs the command itself, which must declare it: `RUN
  --display-mode=640x480 wine setup.exe`. One no such runner declares fails
  the plan, and `lint`
  ([extensions/extension-points.md § "Its options"](../../extensions/extension-points.md#its-options)).
  Its options come before the command, each a single word
  (`--<name>` or `--<name>=<value>`), as `RUN`'s own are.
- **The program its command starts is allowed**, when its first word is a
  path or a name on the search path (after any rewrite): the program, a
  script's interpreter, their installations and the libraries they load
  ([isolation.md § "Programs a step uses"](../../isolation.md#programs-a-step-uses)).
  `RUN node build.js` runs Homebrew's `node` with no folder allowed.
- **`--uses=<program>`**, as many as needed, allows another the same way: a
  path, or a name on the search path. It's for a program the first word
  isn't: `RUN --uses=node cd tools && node build.js`.
- **Its environment** is a `PATH` of macOS's folders, the folders of the
  search path that are allowed, and those of the programs it uses
  ([isolation.md § "The search path"](../../isolation.md#the-search-path)).
  Its `HOME` and `TMPDIR` are a temporary folder of its own (removed after
  the step), and it has `LANG=en_US.UTF-8`, and nothing of the builder's own.
- **A command sets its own environment variables**, as any shell command can:
  start it with `env`, or `export` them first.

  ```wrapp
  RUN env GAME_DIR=Resources/game LANG=C ./install.sh
  RUN export GAME_DIR=Resources/game && ./install.sh && ./patch.sh
  ```

- **`$` is the `.wap` file's first.** `${…}` reads a `.wap` file value, so a shell
  variable in braces is written `$${HOME}`; `$HOME` (no braces) and `$$` are
  left for the shell as they are, `$$` becoming `$`.
- **A value is quoted for the shell**: `${input.disc}` is one argument even
  when it holds a space, and a list is one argument for each item
  ([syntax.md § "A raw command"](../syntax.md#a-raw-command)).
- **A non-zero exit fails the step**, as for any step.
- **Its processes are its own**: in a build, nothing it starts outlives the
  step, and in a launch the step waits for all of it to end
  ([processes-and-mounts.md § "A `RUN`'s processes"](../processes-and-mounts.md#a-runs-processes)).
  A process that should outlive the statement is a [`RUN --detach`](#run---detach)'s.
- **`--timeout=<duration>`** ends the process and fails the step once it has
  run that long. An `ON` in its `WITH` can end it on something that happens,
  failing the step or letting it succeed
  ([processes-and-mounts.md § "Ending a process early"](../processes-and-mounts.md#ending-a-process-early)).
  A timeout's failure isn't the command's own: in a launch, a `TRY`'s
  `ELSE` reads `${error.exit-code}` as `null`, and outside a `TRY` the
  launcher exits 1
  ([app-runtime.md § "When a launch ends"](../../app-runtime.md#when-a-launch-ends)).
- **A layer is kept after it**, unless a process is alive or a mount in place
  ([processes-and-mounts.md § "Layers"](../processes-and-mounts.md#layers)),
  keyed on its command as planned
  ([The layer cache](../../building/what-builds-keep.md#layers)). Like Docker's, a `RUN` that
  downloads is cached on its text, not on what it downloaded.

</details>

## `RUN --detach`

Starts a process that runs beside the statements after it, until its
[`STOP`](stop.md) or [`WAIT`](wait.md)
([processes-and-mounts.md](../processes-and-mounts.md)).

```wrapp
RUN --detach caffeinate -i AS awake        # keeps the Mac awake…
RUN ./install-data.sh                      # …while this long step runs
STOP awake

USE wine                                   # its command runner runs `wine C:\…`
RUN --detach wineserver --foreground --persistent AS wineserver
RUN wine C:\setup\setup.exe /s             # both installers share one Wine server
RUN wine C:\setup\patch.exe /s
STOP wineserver
```

Its options and its block are any `RUN`'s. Its `WITH` reacts to what the
process does while it's alive, and mounts what the process needs for as long as
it runs
([syntax.md § "`WITH`: what's attached to a statement"](../syntax.md#with-whats-attached-to-a-statement)):

```wrapp
STORE tiles --retention=cache --key=tile-server
RUN --detach --timeout=1h AS server
  ./serve.sh --port=8080 --cache=tiles
WITH
  MOUNT store --source=tiles --target=tiles
  ON OUTPUT CONTAINS "Listening" THEN READY          # what follows waits for this
  ON EXIT THEN FAIL "The server ended by itself"
END
```

**Good to know**

- **Without `AS <name>`, the process can't be stopped or waited for.** It lasts
  until its stage's end.
- **Only with `--detach` does `AS <name>` name anything.** The command then
  ends at the statement's last unquoted `AS <name>`, in any case:
  `RUN --detach say Save as draft` runs `say Save` as a process named `draft`.
  Quote the word to keep it (`"as"`)
  ([syntax.md § "A raw command"](../syntax.md#a-raw-command)).
- Written as a block, its `AS <name>` goes on the first line, after the options
  ([syntax.md § "A command as a block"](../syntax.md#a-command-as-a-block)).
- It isn't a step and keeps no layer, though what the process writes lands in
  the tree.

<details>
<summary>Full rules: readiness, failing, time limits, mounts, naming and layers</summary>

- **It starts the process and moves on once it's ready**, so the next statement
  runs beside it. The process is run as any `RUN`'s command is: with a shell,
  its sandbox and environment built from its own options and the mounts in
  place as it starts, a command runner asked about it.
- **With a [`READY`](ready.md) in its `WITH`**, it waits for the first. A
  process that ends before it's ready fails the statement, unless its own
  `STOP` ended it. Without one, a command runner that runs the command says
  when it's ready, and otherwise it's ready once started.
- **A process that ends by itself once it's ready doesn't fail the build or
  launch at that moment**, whatever its exit status. Its `WAIT` fails as it did
  ([processes-and-mounts.md § "What ends them"](../processes-and-mounts.md#what-ends-them)).
- **A `FAIL` in its `WITH`** ends the process and fails the build, or the
  launch, whatever step is running then
  ([processes-and-mounts.md § "Ending a process early"](../processes-and-mounts.md#ending-a-process-early)).
- **`--timeout=<duration>`** counts from the process's start. A process still
  running after that long is ended, and fails the build or the launch as a
  `FAIL` in its `WITH` does. While the statement still waits for it to be
  ready, it's the statement that fails, which in a launch a `TRY` around it can
  catch.
- **A `MOUNT` in its `WITH`** is placed before the process starts, and removed
  once its `STOP`, its `WAIT` or its stage's end has seen to it. A process that
  ends sooner, by itself or by a `STOP` in its `WITH`, leaves its mounts in
  place until then, so what the steps beside it see never depends on when it
  ended. Those steps can reach a `bind` or `fetch` mount of its. One that can't
  be removed fails the `STOP` or the `WAIT`, as it would an
  [`UNMOUNT`](unmount.md).
- **`AS <name>` names it**, a handle with inherited scope, written bare
  where a process is named (`STOP wineserver`) and read as
  `${process.<name>.…}`: its program and its output as files. It's never a
  mount's name. Where the command ends, and `lint`'s warning of a
  lower-case `as`, are [syntax.md § "A raw command"](../syntax.md#a-raw-command)'s.
- **Without `AS`**, the process can't be named, so it can't be stopped or
  waited for: it lasts until its stage's end.
- **It isn't a step**: it changes nothing in the tree itself, and keeps no
  layer. What the process writes lands in the tree as it runs. Its command,
  options and mounts are in the key of every step while it's alive
  ([processes-and-mounts.md § "Layers"](../processes-and-mounts.md#layers)).
- **A process is started once**: a name that's started again, in a target,
  fails the plan.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`unexpected-with`](../../check-ids.md#unexpected-with) | A `WITH` after a command written on the statement's own line. |
| [`unknown-option`](../../check-ids.md#unknown-option) | An option neither `RUN` nor the command runner that runs its command takes. |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | An option's value isn't of its kind, such as a `--timeout` that's no duration, or `--detach` is given one. |
| [`started-twice`](../../check-ids.md#started-twice) | With `--detach`, a name a process was started with already, in the stage or in what it inherits. |
| [`alive-at-stage-end`](../../check-ids.md#alive-at-stage-end) | A warning: with `--detach`, a named process still alive at its stage's end. |
| [`lowercase-as`](../../check-ids.md#lowercase-as) | A warning: with `--detach`, a lower-case `as` ending the command. |
| [`run-mount-while-alive`](../../check-ids.md#run-mount-while-alive) | A warning: a `MOUNT` in its `WITH` while a process is alive. |
| [`value-not-quotable`](../../check-ids.md#value-not-quotable) | A list inside the shell's quotes, text inside its `((…))`, or an object, is read into the command. |
| [`runner-on-later-line`](../../check-ids.md#runner-on-later-line) | A line after the first of a command written as a block is one a command runner would take. |
| [`program-not-found`](../../check-ids.md#program-not-found) | The command's first word, a `--uses` or a script's interpreter isn't found. |
| [`developer-tool-by-path`](../../check-ids.md#developer-tool-by-path) | One of Apple's `xcrun` stubs is named by its path (`/usr/bin/git`). |

</details>
