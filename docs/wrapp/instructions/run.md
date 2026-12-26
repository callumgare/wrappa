# RUN

Runs a shell command, sandboxed, as a Dockerfile's `RUN` does: what it
changes in the app is kept, and a step that exits non-zero fails the build.

```wrapp
RUN [--network=none|default] [--uses=<program>]… [--mount=…]… [--monitor-process=<signal>]… [--fail-when=<signal>]… [--done-when=<signal>]… [--timeout=<duration>] [--<runner option>[=<value>]]… <command>

RUN   # with the same options
  <command>
  …
[WITH
  <ON or MOUNT>
  …]
END
```

```wrapp
RUN chmod +x MacOS/stay-awake.sh
RUN mkdir -p Resources/games && cp -R Resources/bass-cd-1.2 Resources/games/bass
RUN --network=default ./fetch-translations.sh          # a command that needs the network
RUN --mount=type=fetch,url=https://cdn.openttd.org/opengfx-releases/7.1/opengfx-7.1-all.zip,sha256=928fcf34efd0719a3560cbab6821d71ce686b6315e8825360fba87a7a94d7846,target=opengfx.zip \
    unzip -q opengfx.zip -x '__MACOSX/*' -d Resources/baseset
RUN --fail-when=stuck --timeout=2h wine setup.exe      # with the wine module, and a SIGNAL stuck
```

| Option | Does |
| --- | --- |
| `--network=none\|default` | Whether the command may reach the network: `none`, the default, or all of it. |
| `--uses=<program>` | Allows a program the command runs, other than its first word. |
| `--mount=…` | Puts a store, a file of the Mac's, a download or a module's mount in the app for the step. |
| `--monitor-process=<signal>` | Arms a signal with the step's process for as long as it runs. |
| `--fail-when=<signal>` | Ends the process and fails the step when the signal is triggered. |
| `--done-when=<signal>` | Ends the process and lets the step succeed when the signal is triggered. |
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

A `WITH` attaches mounts to the command, and reacts to what it does while it
runs ([syntax.md § "`WITH`: what's attached to a statement"](../syntax.md#with-whats-attached-to-a-statement)):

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
> is written in the `.wap` file, and Docker's `host` isn't taken.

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
  A process that should outlive it is [`START`](start.md)ed.
- **`--monitor-process=<signal>`**, as many as needed, arms a signal with
  parameters for as long as the step runs, giving it one argument, the
  process the step runs, of kind `process`. Its parameters must take that:
  a first of kind `process`, and any after it with defaults. Otherwise the
  plan, and `lint`, fail. A signal with no parameters is always armed, so
  giving it one is an error `lint` explains
  ([states-and-signals.md § "Arming a signal"](../states-and-signals.md#arming-a-signal)).
- **`--fail-when=<signal>`** and **`--done-when=<signal>`**, each as many
  as needed, and **`--timeout=<duration>`** end the process early: the
  first two when the signal is triggered, failing the step or letting it
  succeed, the last after that long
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

<details>
<summary>Mounts: <code>--mount</code>'s types and settings</summary>

- **`--mount=…`**, as many as needed, puts something in the tree for the
  step: a [`MOUNT`](mount.md) before it and an [`UNMOUNT`](unmount.md) after it,
  written in one.
  - **It's placed before the shell starts and removed after**, whatever
    happens, so the command reaches it at its `target` (`opengfx.zip`
    above). A process started beside the step can reach a `bind` or `fetch`
    mount while it's in place, as it can a `MOUNT`'s, and lint warns of a
    `RUN --mount` while one is alive.
  - **Its target is a path in the app**, and one that already exists is an
    error, so a mount never hides a file: it fails the step
    (`step-failed`), naming the target, as only the tree shows it. The one exception is a module's
    mount type that replaces its target (a link to a store in place of a
    folder): wrappa sets what's there aside while the mount is in place,
    and puts it back when it's removed, whatever happens
    ([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](../../extensions/extension-points.md#register-mount-type)).
  - **It's a word, or an object**: `type=…,<setting>=<value>,…` split at
    commas, or, when the value starts with `{`, an
    [expression](../../glossary.md#expression), an object with a field for
    each setting ([syntax.md § "Options"](../syntax.md#options)). The object is
    for a setting the word can't hold, one with a comma in it, or a list: a
    setting given more than once in the word is a list in the object, and
    one given bare (`snapshot`) is `true`.

    ```wrapp
    RUN --mount={type: "bind", source: "assets/setup, v2.iss", target: "setup.iss"} \
        wine 'C:\setup.exe' /s
    ```
  - **`type=store,source=<store>,target=<path>`**: a cache or session store,
    never a kept one, which a build doesn't reach, with `snapshot` for a
    clone of what it holds rather than the store itself
    ([Mounting a store](../stores.md#mounting-a-store)).
  - **`rebuild-on-contents-change=false`**, on a mount whose source is a
    store (`store`, a `bind` of a `store://` path, or a module's mount
    type), keys the step on the store without what it holds, so it isn't
    run again when only the store's contents change (a sign-in whose tokens
    are refreshed). wrappa reads it before a mount type sees its settings,
    so no mount type has a setting of that name
    ([What a build may reach](../stores.md#what-a-build-may-reach)).
    On a `bind` of anything else, or a `fetch`, it's an error
    (`rebuild-without-store`).
  - **`type=bind,source=<path>,target=<path>`**: a file or folder of the
    Mac's, cloned in. It may be one the build may read
    ([isolation.md § "Paths outside the app"](../../isolation.md#paths-outside-the-app));
    a relative one is in the `.wap` file's folder, and one that isn't there
    fails the plan (`file-missing`). It may be another stage's
    (`stage://<stage>/<path>`), or a cache or session store's
    (`store://<store>/<path>`), with the store's lock held while the clone
    is in place, as for a mount of the store
    ([paths.md § "`store://`"](../paths.md#store)). It may also be a path
    scheme's that resolves to one of these.
  - **`type=<module>::<name>,…`**: a module's
    [mount type](../../glossary.md#mount-type), with settings of its own
    (`type=wine::drive,letter=d,source=${input.disc-1}`), registered with
    [`REGISTER MOUNT-TYPE`](../../extensions/extension-points.md#register-mount-type).
  - **`type=fetch,url=<url>,sha256=<hash>,target=<path>`**: a download (a
    URL, or a path in a scheme that downloads) by its
    hash, through the
    [download cache](../../building/what-builds-keep.md#the-download-cache), cloned in.
    `unpack=true` unpacks all of it, as a lone `ADD --unpack` would, and
    `unpack=<path in archive>` just that file or folder, put at the target, as
    `ADD --unpack=<path in archive>` does. `mirror=<url>`, given as many
    times as needed (`mirror=https://a.example/x.zip,mirror=https://b.example/x.zip`),
    is another URL for the same file, tried in order after `url=` as
    [`ADD --mirror`](add.md)'s are; as the mount always has its `sha256=`,
    it needs nothing more.

  > **Familiar with Docker?** Unlike Docker's `RUN --mount`, the target is a
  > path in the app, relative, and mustn't exist, where Docker's is an
  > absolute path that a mount may cover. `bind` is a writable clone, so what
  > the step changes there is thrown away rather than written to the source,
  > and it needs no `rw`. The types are wrappa's. `store` is close to Docker's `cache`,
  > but it's named, declared and can outlive the app; `fetch` is wrappa's
  > own; Docker's `secret`, `ssh` and `tmpfs` aren't taken. Docker reads
  > `--mount` as CSV, so a quoted field may hold a comma; wrappa's quotes
  > only join a word, so a mount that needs one is written as an object.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`unexpected-with`](../../check-ids.md#unexpected-with) | A `WITH` after a command written on the statement's own line. |
| [`unknown-option`](../../check-ids.md#unknown-option) | An option neither `RUN` nor the command runner that runs its command takes, or a setting a mount's type doesn't have. |
| [`missing-option`](../../check-ids.md#missing-option) | A mount is given without a setting its type needs. |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | A mount's type isn't one registered where it is, or a setting's value isn't of its kind. |
| [`not-a-process-signal`](../../check-ids.md#not-a-process-signal) | A `--monitor-process`, `--fail-when` or `--done-when` signal's parameters don't take the step's process. |
| [`rebuild-without-store`](../../check-ids.md#rebuild-without-store) | `rebuild-on-contents-change=false` is on a mount whose source isn't a store. |
| [`kept-store-in-build`](../../check-ids.md#kept-store-in-build) | A build's step mounts a kept store. |
| [`mount-type-not-at-launch`](../../check-ids.md#mount-type-not-at-launch) | A launch mounts one of wrappa's own types. |
| [`run-mount-while-alive`](../../check-ids.md#run-mount-while-alive) | A warning: a `RUN --mount` while a process is alive. |
| [`value-not-quotable`](../../check-ids.md#value-not-quotable) | A list inside the shell's quotes, text inside its `((…))`, or an object, is read into the command. |
| [`runner-on-later-line`](../../check-ids.md#runner-on-later-line) | A line after the first of a command written as a block is one a command runner would take. |
| [`program-not-found`](../../check-ids.md#program-not-found) | The command's first word, a `--uses` or a script's interpreter isn't found. |
| [`developer-tool-by-path`](../../check-ids.md#developer-tool-by-path) | One of Apple's `xcrun` stubs is named by its path (`/usr/bin/git`). |
| [`file-missing`](../../check-ids.md#file-missing) | A `bind` mount's `source=` on the Mac isn't there. |
| [`mounts-collide`](../../check-ids.md#mounts-collide) | Two mounts in place at once write the same path, or one inside the other. |

</details>
