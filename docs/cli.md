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
| [`wrappa lint`](#wrappa-lint) | Checks a `.wap` file, planning its [target](glossary.md#target), without building it |
| [`wrappa plan`](#wrappa-plan) | Prints what building a [stage](glossary.md#stage) would run |
| [`wrappa build`](#wrappa-build) | Builds a stage into an [app](glossary.md#app) |
| [`wrappa fmt`](#wrappa-fmt) | Writes `.wap` files in the one style |
| [`wrappa store`](#wrappa-store) | Lists and removes stores |
| [`wrappa clean layers`](#wrappa-clean-layers) | Removes every layer, or prunes them |
| [`wrappa hash`](#wrappa-hash) | Prints a folder's or file's checksum, for `ADD --checksum` |
| [`wrappa module`](#wrappa-module) | Runs a module's [tool](glossary.md#tool) |
| [`wrappa lsp`](#wrappa-lsp) | A language server for code editors |

A failure prints `error:` and its reason, except where `wrappa build` shows
it in its table ([Failures in the table](#failures-in-the-table)). A problem
in a `.wap` file names its file and line, and every problem its [check id](#check-ids)
(`app.wap:4:1: error[path-not-allowed]: …`). Every command exits with one of:

| Code | Means |
| --- | --- |
| 0 | It succeeded. Warnings don't change it. |
| 1 | It failed: a build or plan that failed, `lint` finding an error (warnings alone exit 0), `fmt --check` finding a file that isn't formatted, a store that couldn't be removed. |
| 2 | The command line was wrong: an unknown command or option, a missing argument, a value that doesn't parse. Nothing was done. |
| 128 + the signal's number | A build was stopped by a signal and cancelled: 130 for Ctrl-C (`SIGINT`), 143 for `SIGTERM`, 129 for `SIGHUP`, as a shell reports a program a signal ended ([Stopping a build](#stopping-a-build)). |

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
  layers ([building/layers.md](building/layers.md)).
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
gutter on its left ([Progress](#progress)).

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
`cached`, muted ([building/layers.md](building/layers.md)):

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

## wrappa lint

```text
wrappa lint <file> [--target <stage>] [--input <name>=<value>]… [--allow-path <path>]… [--allow-net-req <url>]…
```

Parses and checks a `.wap` file, given by its path (never a folder), planning its target for either kind of Mac when
it's given the [inputs](glossary.md#input) the target reads, without building it. The options are
[`plan`](#wrappa-plan)'s. Warnings are printed too; they don't fail it.

### What it checks

`wrappa lint` checks a `.wap` file, and the [modules](glossary.md#module) it uses, naming each
problem's line:

- every line parses ([wrapp/syntax.md](wrapp/syntax.md)): an `=`
  has a space on each side (`STATE foo={bar: 4}` is one [word](glossary.md#word), explained
  where a declaration's name has an `=` in it), and a `$` is followed by
  `{` or `$`, outside a raw command (a `RUN`'s, a `START`'s), the message
  suggesting `${…}` or `$$`;
- every [statement](glossary.md#statement) uses a core [instruction](glossary.md#instruction), or a custom, module or code
  instruction in [scope](glossary.md#scope), and is given [options](glossary.md#option) and [arguments](glossary.md#argument) it takes, each [value](glossary.md#value) of
  its [kind](glossary.md#kind) ([wrapp/types.md](wrapp/types.md)). A `STATE` or `CONST`
  given a `--kind` has a value that matches it, and one without has a value
  other than `null`, an empty list or a list whose items differ in kind. A
  `STATE` has a value, a `--kind` or both, and a kind admits `null` only
  where its declaration's value or default is `null`. Every `SET` gives a value of its [state](glossary.md#state)'s kind, declared
  or taken from its value, an object's exactly its [fields](glossary.md#field)
  (`SET window = {widht: 900, …}` is an error)
  ([wrapp/types.md § "A state's or constant's kind"](wrapp/types.md#a-states-or-constants-kind)).
  No `\"` is written in an expression, where a quote is `""`
  ([wrapp/syntax.md § "After `=`"](wrapp/syntax.md#after-)), and no list
  or object is read into a word with anything else in it
  ([wrapp/types.md § "A value in a word"](wrapp/types.md#a-value-in-a-word)).
  Something newer than this
  wrappa (an instruction, an option, an operator) is an error naming it and,
  where wrappa can tell, the version that added it. A `.wap` file's own
  instruction sharing a name a later wrappa gave a core instruction is an
  error saying so, fixed by renaming its own;
- every path is in the app, or one outside it the build may read
  ([isolation.md](isolation.md#paths-outside-the-app)); nothing is written
  outside the app. A `stage://<stage>/<path>` [source](glossary.md#source) is checked against the stage
  it's added from. A path a [custom instruction](glossary.md#custom-instruction) writes, one a `${…}` starts, or
  one with a scheme a module registers (`wine://…`), is checked when the
  build is planned, in the stage that has it, so only in a stage the target
  builds;
- stage names follow Docker's rule, and a custom instruction's name the
  rule for instruction names, and isn't a core instruction's;
- every value read (a `${…}` in a word, or a name in an [expression](glossary.md#expression))
  names something there is ([Values](wrapp/value-expressions.md)), in any branch.
  Every file it names is there, and one outside the app is allowed
  ([isolation.md](isolation.md#paths-outside-the-app)). A [handle](glossary.md#handle) is written
  by its name where one is taken, and a value read with `${…}`
  ([wrapp/syntax.md § "Handles and values"](wrapp/syntax.md#handles-and-values));
- every stage, instruction, [signal](glossary.md#signal), store, [lock](glossary.md#lock) and input named is declared
  where it can be used: above it in the [run order](glossary.md#run-order), in its stage, in a stage
  it's built `FROM`, or at the [top level](glossary.md#top-level). Nothing reads what's declared
  below it, at the top level as in a stage, whether or not a target is
  given, as the same `.wap` file can be built either way
  ([execution-model.md § "The top level and the tree"](execution-model.md#the-top-level-and-the-tree)).
  No top-level statement that takes effect with a target uses a name only
  the top level's `FROM` gives
  ([wrapp/instructions.md § "FROM"](wrapp/instructions/from.md)).
  No stage builds on or copies from itself, and no
  stage declares a name it already has (counting what custom instructions'
  [bodies](glossary.md#body) declare there). No `FOR`, `REPEAT` or `WHILE` body declares anything, and no `FOR`'s name is
  one an outer `CONST` has ([wrapp/instructions.md § "FOR"](wrapp/instructions/for.md)).
  Every [statement](glossary.md#statement) uses an instruction
  its [context](glossary.md#context) takes
  ([wrapp/blocks-and-scope.md § "Contexts"](wrapp/blocks-and-scope.md#contexts)):
  a `PARAM` only first in a `REGISTER INSTRUCTION`, `SIGNAL` or
  `REGISTER COMMAND-RUNNER` [block](glossary.md#block), or at a module's top
  level. A runner's `PARAM`s are only options, and none is one `RUN` or
  `START` has. A module's are of no handle's kind, and none is named `checksum`,
  `format`, `help` or `allow-path`. A `FIELD` is only in a `REGISTER KIND`
  or `SIGNAL` block. Every `RETURN` is the last statement of its body, or of each branch of a final
  `IF`, each returning a handle of the same kind, and that of its
  `--kind`. Every statement of a custom
  instruction gives its [parameters](glossary.md#parameter), and nothing the instruction doesn't declare.
  Every option a `RUN` or `START` doesn't have is declared by the runner
  that runs its command, and every `EDIT`'s options are one [editor](glossary.md#editor)'s, with
  a target or that editor's default
  ([Scope](wrapp/blocks-and-scope.md#scope));
- the top level has at most one `FROM` of its own, above its first step,
  and no other context has one
  ([wrapp/instructions.md § "FROM"](wrapp/instructions/from.md));
- every `STAGE` is at the top level, no `REGISTER` or `USE` is inside an
  `IF`, a loop or a `TRY`, a `FROM` given a value gives a path, every block
  is closed, and no `ELSE IF` follows a `TRY` (an `IF` is written inside its
  `ELSE`);
- every module's name is one it may have, and no two of a file's are the same;
  every `USE` gives the module's params, and nothing it doesn't declare;
  and no two `USE`s of one module give it different values, where they're
  written out ([modules/overview.md § "Its params"](modules/overview.md#its-params));
- every store and `LOCK` shared by `key`, and every store a `RETURN STORE`
  returns, gives `--key`. Every key written out is ASCII letters, digits,
  `.`, `-` and `_`, not starting with `.`. No session store is shared by
  `key`, and no store shared by `key` has a lock shared by `app-bundle-id`.
  Two declarations of one store, in one build, declare it the same way
  ([wrapp/stores.md](wrapp/stores.md));
- every store a [mount](glossary.md#mount) names is declared, and an `APP --icon` names an `.icns`
  that's there, and outside the app one it may read;
- every `APP --store` is on an `APP` that gives `--executable`, and names a
  store declared where the target can see it, never a session store
  ([wrapp/instructions.md § "APP"](wrapp/instructions/app.md));
- every `ADD --mirror` is on an `ADD` that gives `--checksum`, of a download
  ([wrapp/instructions.md § "ADD"](wrapp/instructions/add.md));
- every `rebuild-on-contents-change=false` is on an `ADD` or a mount whose
  source is a store ([building/layers.md](building/layers.md));
- every use of an [executable handler](glossary.md#executable-handler) (a [code instruction](glossary.md#code-instruction), a [path scheme](glossary.md#path-scheme)'s
  path, a command a runner takes, an `EDIT` of a registered [editor](glossary.md#editor), a mount of a [mount type](glossary.md#mount-type)) is one it accepts. A mount's settings and a registered [watchable](glossary.md#watchable)'s watcher's arguments are first checked against its signature. `lint` asks each, in stages it
  can't plan and `IF` branches a [plan](glossary.md#plan) wouldn't take too, with what only a
  plan knows marked unknown. A use the [handler](glossary.md#handler) can't check without planning
  is listed as unchecked, and doesn't fail it
  ([extensions/extension-protocol.md § "The `lint` phase"](extensions/extension-protocol.md#the-lint-phase));
- where it plans, every executable handler's [steps](glossary.md#step), needs, calls and
  downloads pass the checks the same written out would, and what it needs is
  allowed ([extensions/extension-protocol.md § "What it needs"](extensions/extension-protocol.md#what-it-needs));
- every program a step uses (a `RUN`'s first word or `--uses`, an
  executable handler's interpreter or `fs-access` program) is found, an `xcrun` stub's with
  a developer folder, and named bare ([isolation.md § "Programs a step uses"](isolation.md#programs-a-step-uses)).
  A script's interpreter is found too, when it's known before the build
  ([building/layers.md § "A script's interpreter"](building/layers.md#a-scripts-interpreter));
- nothing is used where it can't be, as each context allows
  ([execution-model.md § "What may be computed when"](execution-model.md#what-may-be-computed-when)).
  A `LAUNCH` block reaches nothing
  build-only, and a build nothing launch-only, written there, in a custom
  instruction's block used there, or among an executable handler's steps or
  declared calls. `REPEAT`, `WHILE`, `BREAK` and `TRY` are only where values
  are [known when reached](glossary.md#known-when-reached) (a [launch](glossary.md#launch)), and a `FOR`'s list is known where it's
  reached. A launch mounts nothing of wrappa's own mount types, and
  `EDIT`s no file known when planned (in the app, or the Mac's). `${store.…}` is read only in
  a `LAUNCH` block;
- states and signals are used as
  [wrapp/states-and-signals.md](wrapp/states-and-signals.md) allows.
  An `ON` in a stage or at the top level holds only `TRIGGER`s, and `IF`s
  around them. Every `--monitor-process` names a signal with parameters
  (one with none is always [armed](glossary.md#armed)). Every `--monitor-process`,
  `--ready-when`, `--fail-when` and `--done-when` names a signal whose parameters,
  if it has any, take a [process](glossary.md#process). `TRIGGER` names only a signal whose
  [watcher](glossary.md#watcher) is `MANUAL TRIGGER`, checked in every stage and branch
  where the file declares the signal itself, and where the plan reaches it for a signal
  declared elsewhere (`manual-trigger-only`); a `MANUAL TRIGGER` signal has no
  `PARAM`s, as nothing would arm it. No signal with no parameters declared
  at the top level has a watcher that reads the [tree](glossary.md#tree) (a `FILE` path),
  whether or not a target is given. A [trigger](glossary.md#trigger)'s data is read only in an
  `ON` listening to its signal, and each field read is one its watcher
  gives. No watcher's data is left unreadable (an `ON LOG … MATCHES` with
  named groups). Every `STOP`, `WAIT` and
  `UNMOUNT` names a process or mount alive there, once, and no process is
  started twice. No signal is armed while it's already armed, where the plan
  shows it, the error naming both causes
  ([wrapp/states-and-signals.md § "Arming a signal"](wrapp/states-and-signals.md#arming-a-signal)).
  No launch names a process the build started. Where it plans, no two mounts in
  place at once write one path (`mounts-collide`). No signal and state
  share a name;
- the file given, and each a `USE` imports, is a file, not a folder
  (`not-a-file`), as `plan` and `build` require too;
- the target (the top level, without `--target`) plans, for either kind of
  Mac, with the inputs `lint` is given, and reaches a `LAUNCH` or has an
  `APP --executable`, never both, so a problem only a plan shows fails the
  check, not a build. Without the inputs a target reads, it's checked but not
  planned. A file whose top level builds nothing
  ([The top level](wrapp/blocks-and-scope.md#the-top-level)), given no
  `--target`, is checked but not planned either, as it may be a [module](glossary.md#module), which only a
  `USE` builds; `plan` and `build` fail it (`nothing-to-build`).
  Where it plans, its code instructions, command runners and editors, and
  a launch's mount types, are asked in the `plan` phase, with the states as
  they stand where each use is, so what a handler checks against them fails
  the check as it fails a plan: a Wine `RUN` or `START` with no
  `WINE::INSTALL` before it in the target's stages (`wine-not-installed`),
  or with the prefix not created (`prefix-not-created`), and an
  `EDIT --registry` needing a Wine feature the version lacks
  (`feature-missing`). What they warn of is shown too, such as a build's
  registry edit a launch's layer overrides
  (`registry-edit-owned-at-launch`). A build's `RUN` or `START` whose options read an
  input `lint` isn't given is asked in the `lint` phase instead
  ([extensions/extension-protocol.md § "The `lint` phase"](extensions/extension-protocol.md#the-lint-phase)).

Warnings are shown as well, and they don't stop a build. A warning is
given for:

- a file given or imported whose name doesn't end in `.wap`, which `lint`
  alone warns about, as `plan` and `build` read any file;
- a name in upper case;
- an `INPUT`, `PARAM`, `CONST` or `STATE` nothing reads, and an input given
  with `--input` that the target never reads;
- a line ending in a `\` that's part of a word;
- a `-` between two names without a space on each side, which is part of a
  name rather than subtraction;
- a lower-case `as` ending a `START`'s raw command (`START say Save as draft`
  runs `say Save` as a process named `draft`), in case quotes were meant
  (`START say Save "as" draft`). As `fmt` writes it `AS`, it's seen only in
  a file `fmt` hasn't formatted
  ([wrapp/syntax.md § "A raw command"](wrapp/syntax.md#a-raw-command));
- a store shared by `app-bundle-id`, other than a session store, with no
  `--key` (renaming it would leave its data behind);
- a store's or `LOCK`'s key shared by `key` with no `.`;
- two declarations of one store from different files, unless both give
  `--key`;
- a file importing one module under two names;
- a module's top-level steps and `FROM`, which never run when it's imported;
- a top-level `APP` value or `LAUNCH` above the top level's `FROM` that the
  stage's `APP` or `LAUNCH` replaces;
- a process or mount still alive at its stage's end (at its `START` or
  `MOUNT`);
- a `RUN --mount` while a process is alive;
- an `ON` in a launch that reads a state above the `ON` that sets it, for
  the same signal;
- an executable handler's own warnings.

The uses no handler could check without planning, and those of a code
instruction whose program gave no [signature](glossary.md#signature), are
shown with them
([extensions/executable-handlers.md § "Its signature"](extensions/executable-handlers.md#its-signature)).

### Check ids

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
([Warnings in the table](#warnings-in-the-table)). A failure that isn't a problem in a `.wap` file
mostly has no id. A step's failure is shown in its row's cap
(`╰─ Exited with status 1`), followed by `[<check-id>]` when it has one
([Failures in the table](#failures-in-the-table)). A warning the build
comes across as it runs, such as a `LAYER-HINT` not followed, is shown
under its statement ([Warnings in the table](#warnings-in-the-table)). The language server shows the id beside the problem, linked to
its section on the website
([language-support.md § "The language server"](language-support.md#the-language-server)).
Each id is explained in
[check-ids.md](check-ids.md), with an example of its mistake and its fix
where one `.wap` file can show it.

## wrappa plan

```text
wrappa plan <file> [--target <stage>] [--input <name>=<value>]… [--allow-path <path>]… [--allow-net-req <url>]… [--format plain|json]
```

Prints what building a stage would run, and the disk space it needs at
least ([building/planning.md](building/planning.md)). As text, each
statement the run order reaches is its chunks' `display`: as `wrappa fmt`
lays it out, its comments left out, with each value in place where it's
known. An `IF`'s branch not taken is shown as `(Not taken)`, and a custom or
code instruction's statements are indented under its use, as a module's
are under its `USE`. The `LAUNCH` the target records has its steps as
planned for the launch, the handlers that take part in each under it. An
`INPUT` has the value it was read as under it, as `# is` and its JSON. Any
other body that has no runs (a `SIGNAL`'s, an `ON`'s, a `REGISTER`'s) is
shown as written, and a `PARAM` isn't shown, its value being in place
where it's read. A command runner's is, under the step it runs, with the
value the `RUN` gave it under it as `# is`. Under an execute step are what its work needs, as
`# needs` and their JSON, then its calls. A stage another needs partway
through (`ADD stage://builder/…`) is shown under the step that needs it.
Without a target, the top level's `FROM` is shown after the stage it
names, and a folder a `FROM` names is shown in full. The text doesn't
say where a statement is written. As JSON, it's the plan
([building/planning.md § "The plan as JSON"](building/planning.md#the-plan-as-json)).

| Option | Meaning |
| --- | --- |
| `--target <stage>` | The stage to build. Without it, the file's top level is built, and a file whose top level builds nothing fails ([The top level](wrapp/blocks-and-scope.md#the-top-level)) |
| `--input <name>=<value>` | An input's value, by name. Repeatable, an input given once: giving one twice is a wrong command line (2). |
| `--allow-path <path>` | A folder or file outside the app the build may read: relative or absolute; or `*` for any path, with a warning ([isolation.md § "Allowed paths"](isolation.md#allowed-paths)). Repeatable. |
| `--allow-net-req <url>` | A URL the build may request, with everything beneath it, or a host alone (`example.com`); or `*` for any request, with a warning ([isolation.md § "Allowed requests"](isolation.md#allowed-requests)). Repeatable. |
| `--format plain\|json` | The plan as text (the default), or as one JSON document ([building/planning.md § "The plan as JSON"](building/planning.md#the-plan-as-json)). |

## wrappa build

```text
wrappa build <file> --out <app> [--target <stage>] [--input <name>=<value>]… [--app-id <id>] [--icon <path>] [--sign <identity>] [--cache all|off] [--lock-wait <duration>] [--force] [--allow-path <path>]… [--allow-net-req <url>]… [--reporter auto|pretty|plain|json|none] [-v|-vv]
```

Builds a stage into an app with the runner, then signs it, showing its
progress on stderr as it goes ([Progress](#progress)).

| Option | Meaning |
| --- | --- |
| `--out <app>` | Where the app is written. An app already there is replaced if its bundle id is the one being built; otherwise the build fails before it starts, naming both ids, unless `--force` is given. Anything else there (a file, a folder that isn't an app) fails it too. The app is built in a staging folder beside it, then swapped into place in one step, so a failed build leaves what was there as it was; an app there that's running (any process whose executable is inside it) fails the build at the swap, naming its processes ([swift-api.md § "Installing"](swift-api.md#installing)) |
| `--force` | Replaces whatever is at `--out`, whatever its id |
| `--target`, `--input`, `--allow-path`, `--allow-net-req` | As for [`plan`](#wrappa-plan) |
| `--app-id <id>` | The app's id, over the `.wap` file's `APP --default-id`; never `wrappa` ([wrapp/instructions.md § "APP"](wrapp/instructions/app.md)) |
| `--icon <path>` | The app's icon, an `.icns`, over the `.wap` file's `APP --icon`. A relative path is from the current directory, not the app. It's copied in to the app's `Resources/` as one from outside the app is ([wrapp/instructions.md § "APP"](wrapp/instructions/app.md)), and is allowed by being given, as an input's path is. |
| `--sign <identity>` | Signs the app with this code-signing identity from the person's keychain (`Developer ID Application: …`, or its SHA-1 hash), with the hardened runtime, rather than ad hoc ([Signing](#signing)) |
| `--cache all\|off` | Which layers the build uses: `all` (the default) restores and keeps them; `off` restores none and keeps none ([building/layers.md](building/layers.md)) |
| `--lock-wait <duration>` | How long a step waits for a store's [lock](glossary.md#lock) another build or app holds before failing, as `30s` or `1h30m` ([wrapp/types.md](wrapp/types.md)); 30 minutes by default ([wrapp/stores.md](wrapp/stores.md)) |
| `--reporter <reporter>` | How it shows its progress: `auto` (the default), `pretty`, `plain`, `json` or `none` ([Reporters](#reporters)) |
| `-v`, `--verbose` | Shows more of the build: `-v` every statement it reaches, `-vv` (`--verbose` twice) that and what only debugging needs. `json` and `none` ignore it ([Detail levels](#detail-levels)) |

A build never asks anything: what it needs is given before it starts.

### Progress

`wrappa build` shows its progress on stderr as a table of the
[run order](glossary.md#run-order): each [statement](glossary.md#statement)
the build reaches, in the order it reaches it, written as `wrappa fmt`
writes it, beside a gutter of statuses. What it restored from the
[layer](glossary.md#layer) cache is muted, each step that ran can say why,
and a step's output hangs from it while it runs. `--reporter` chooses how
the table is written, and `-v` how much of the build it shows. The build's
stdout holds nothing.

Here a version of the gallery's Beneath a Steel Sky
(`examples/beneath-a-steel-sky/`) is built: ScummVM in a stage `scummvm`,
and the game in a stage `game` built `FROM` it, with an `IF` choosing the
icon and a `FOR` applying three patches. Only the icon changed since the
last build. This page's examples are drawn for a terminal 140 columns wide,
except where one says otherwise:

```text
$ wrappa build app.wap --target game --input edition=cd --out ~/Games/"Beneath a Steel Sky.app" --allow-path .
──────────┬─ Building app.wap
          │  Target game
          │  Input  edition = "cd"
          │
   cached │  scummvm › 1 step
     3.0s │  game › ADD --checksum=sha256:53209b94…4593 --unpack "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-c…
     0.1s │  game › ADD icon.icns Resources/icon.icns
     0.1s │  game › ADD patches/subtitles.diff Resources/patches/
     1.4s │  game › RUN patch -d Resources/bass-cd-1.2 -p1 -i ../patches/subtitles.diff
     0.1s │  game › ADD patches/music-fix.diff Resources/patches/
     1.4s │  game › RUN patch -d Resources/bass-cd-1.2 -p1 -i ../patches/music-fix.diff
     0.1s │  game › ADD patches/widescreen.diff Resources/patches/
     1.4s │  game › RUN patch -d Resources/bass-cd-1.2 -p1 -i ../patches/widescreen.diff
          │
     2.2s │  Signed (ad hoc)
     0.1s │  Moved to ~/"Games/Beneath a Steel Sky.app"
          │
──────────┴─ Built in 9.9s (8 steps ran, 1 restored from cache)
```

The same build with `-v` shows every statement, each value beneath its
`${…}`, and why the icon's `ADD` ran:

<details>
<summary>The same build with <code>-v</code></summary>

```text
──────────┬─ Building app.wap
          │  Target game
          │  Input  edition = "cd"
          │
          │  INPUT edition --default=cd
          │  INPUT patches --kind=list --of=text --default=["subtitles", "music-fix", "widescreen"]
          │  APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky \
          │      --icon=Resources/icon.icns
          │  STORE saves --key=com.example.beneath-a-steel-sky.saves
          │  LAUNCH
          │    RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 \
          │        --savepath=${store.saves} --auto-detect
          │  END
          │  STAGE scummvm
          │    CONST scummvm-version = "2026.4.0"
          │    CONST scummvm-checksum = "sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598"
   cached │    ADD --checksum=${const.scummvm-checksum} \
          │                   └ "sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598"
          │        --unpack=ScummVM.app \
          │        https://downloads.scummvm.org/frs/scummvm/${const.scummvm-version}/scummvm-${const.scummvm-version}-macosx.dmg \
          │                                                  └ "2026.4.0"                     └ "2026.4.0"
          │        Resources/ScummVM.app
   cached │  END
          │  STAGE game FROM scummvm
     3.0s │    ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \
          │        --unpack \
          │        "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
          │        Resources/
          │    IF ${input.edition} == "floppy"
          │       └ "cd"
          │      (Not taken)
          │    ELSE IF ${input.edition} == "cd"
          │            └ "cd"
     0.1s │      ADD icon.icns Resources/icon.icns
          │          (Changed: icon.icns)
          │    ELSE
          │      (Not taken)
     0.1s │    END
          │    FOR patch IN ${input.patches}
          │                 └ ["subtitles", "music-fix", "widescreen"]
          │      (Loop 1/3, patch = "subtitles")
     0.1s │      ADD patches/${const.patch}.diff Resources/patches/
          │                  └ "subtitles"
     1.4s │      RUN patch -d Resources/bass-cd-1.2 -p1 \
          │          -i ../patches/${const.patch}.diff
          │                        └ "subtitles"
          │      (Loop 2/3, patch = "music-fix")
     0.1s │      ADD patches/${const.patch}.diff Resources/patches/
          │                  └ "music-fix"
     1.4s │      RUN patch -d Resources/bass-cd-1.2 -p1 \
          │          -i ../patches/${const.patch}.diff
          │                        └ "music-fix"
          │      (Loop 3/3, patch = "widescreen")
     0.1s │      ADD patches/${const.patch}.diff Resources/patches/
          │                  └ "widescreen"
     1.4s │      RUN patch -d Resources/bass-cd-1.2 -p1 \
          │          -i ../patches/${const.patch}.diff
          │                        └ "widescreen"
     4.5s │    END (of FOR patch)
     7.6s │  END (of stage game)
          │
     2.2s │  Signed (ad hoc)
     0.1s │  Moved to ~/"Games/Beneath a Steel Sky.app"
          │
──────────┴─ Built in 9.9s (8 steps ran, 1 restored from cache)
```

</details>

The table is drawn from the builder's [events](glossary.md#event) alone
([swift-api.md § "The builder's events"](swift-api.md#the-builders-events)),
so a caller of the Swift API, or a reader of `--reporter json`, can draw the
same table.

#### Reporters

| `--reporter` | Writes |
| --- | --- |
| `auto` (the default) | `pretty` when stderr is a terminal and `TERM` isn't `dumb`; `plain` otherwise, as in a CI log or a file. |
| `pretty` | The table, its running rows redrawn in place as they change: a spinner and the time so far, the last lines a step wrote, a download's progress. Coloured ([Colour in the table](#colour-in-the-table)). |
| `plain` | The same table's rows, each written once and never redrawn, a step's output as it arrives ([The table as a log](#the-table-as-a-log)). Never coloured. |
| `json` | The builder's events, one JSON object a line, each with its `kind` ([swift-api.md § "The builder's events"](swift-api.md#the-builders-events)). |
| `none` | Nothing. |

`json` and `none` ignore `-v`. With either, a failure is printed after the
events, or alone, as `error:` and its reason ([Failures in the table](#failures-in-the-table)).

`pretty` keeps the terminal as it found it:

- **It redraws at most 20 times a second**, each redraw inside synchronized
  output where the terminal has it, so a burst of output is drawn once and
  never seen half drawn.
- **The cursor is hidden while it draws**, and shown again however wrappa
  ends: a build that succeeds, fails or is stopped, and a crash.
- **When the terminal is resized**, the running rows are redrawn at its new
  width; the rows already written are left as they were.
- **Running rows taller than the terminal** are cut to its height, keeping
  the bottom ones.

> **Coming from Docker?** `docker build --progress` chooses how its
> progress is written; `--reporter` does here, `pretty` being Docker's
> `tty`. Its table follows the `.wap` file rather than Docker's numbered
> steps, so it can show what each statement worked out and why a step ran.

#### The table's layout

- **Rows are appended in the run order.** A finished row never changes:
  only the rows of what's running, at the bottom, are redrawn. `pretty` and
  `plain` write the same rows ([The table as a log](#the-table-as-a-log)).
- **Each row has a gutter**: a status column nine characters wide,
  right-aligned ([The status column](#the-status-column)), a space, a muted
  `│`, two spaces, then the row's content.
- **A statement's rows** are those `wrappa fmt` writes for it
  ([The style](#the-style)), its comments and blank lines left out: its
  first line, each line it continues onto, and the values and labels
  wrappa adds beneath them ([Values and labels](#values-and-labels)).
- **A row wider than the terminal**, in `pretty`, has its checksums
  shortened first, except in debug
  ([Checksums in the table](#checksums-in-the-table)); a row still too wide
  is cut with `…`. `plain` never cuts a row.
- **The table starts once the build is planned**, so a build whose planning
  fails draws none ([Failures in the table](#failures-in-the-table)).

#### The header and the footer

The header is the file being built, then what it was given:

- `──────────┬─ Building app.wap`, the file's name bold and a link to it
  ([Links in the table](#links-in-the-table));
- `Target <stage>`, when `--target` is given;
- `Input <name> = <value>`, a row for each [input](glossary.md#input)
  given with `--input`, its value as JSON. A default isn't shown. An input
  the target never reads has its warning on its row:
  `Input  fullscreen = "true"  (Warning: --input fullscreen is given, but the target never reads input.fullscreen [unread-input])`;
- a blank row.

`Target` and `Input` are muted, and padded to one width, so the values
line up.

After the last statement come a blank row, then signing and installing,
each a row of its own in the default colour:

- **Signing**: `Signing (ad hoc)...` while it runs, then `Signed (ad hoc)`
  with its time. With `--sign`, the identity is named in place of
  `ad hoc` ([Signing](#signing)).
- **Installing**: `Moving to <path>...` while it runs, then
  `Moved to <path>` with its time. When `--out` is on another volume, the
  running row says `Moving to <path> (copying to another volume)...`, and
  `Moved to`'s time includes the copy.
- **A path under the home folder** starts `~/`. A path with a space in it
  is quoted, after a leading `~/`, so it pastes into a shell:
  `Moved to ~/"Games/Beneath a Steel Sky.app"`.

The footer is a blank row, then the build's outcome, bold, and its counts,
muted:

| Outcome | Footer |
| --- | --- |
| Built | `──────────┴─ Built in 9.9s (8 steps ran, 1 restored from cache)` |
| Failed | `──────────┴─ Failed after 7.6s (7 steps ran, 1 restored from cache, 1 failed)`, its outcome red |
| Cancelled | `──────────┴─ Cancelled after 5.4s (1 step ran, 1 restored from cache, 1 cancelled)`, its outcome yellow |

The counts are the build's steps, each counted once, by how it ended: one
that ran, one restored from a layer, one that failed, one cancelled. A step
that failed or was cancelled isn't counted as one that ran. `failed` and
`cancelled` are shown only when they aren't 0. Nothing follows the footer:
a failure is said in its row, and a cancellation in the footer.

#### Detail levels

How much of the build the table shows is its
[detail level](glossary.md#detail-level), given by `-v` (`--verbose`),
which may be given twice:

| Level | Given by | Shows |
| --- | --- | --- |
| compact | (the default) | A row for each step |
| full | `-v` | Every statement the run order reaches, as `wrappa fmt` writes it |
| debug | `-vv` | full, with each step's output kept, the notes only debug shows, and the slowest steps |

**compact** is a row for each step, `<stage> › <statement>`, the stage's
name and `›` muted. `START`, `STOP`, `WAIT`, `MOUNT` and `UNMOUNT` aren't
steps, so they have no row, though a started process's output and its end
are drawn at every level
([A started process's output](#a-started-processs-output)), and one that
fails, such as a `WAIT` whose process failed, is drawn as a failed step is.
The default build's steps have no stage name before them. The statement is
on one row, each `${…}` replaced by its value, its checksums shortened ([Checksums in the table](#checksums-in-the-table)), and
`pretty` cuts the row at the terminal's width with `…`. A stage's steps
restored from a layer are one row, `cached │ scummvm › 1 step`. A statement
worked out while planning isn't shown, nor are labels, except a warning:
it's a row where its statement is reached in the run order, saying where
the statement is written
([Warnings in the table](#warnings-in-the-table)). A step that fails is
shown as full shows it, unindented, its first row keeping its
`<stage> ›` ([Failures in the table](#failures-in-the-table)).

**full** is every statement the run order reaches, as `wrappa fmt` writes
it (comments and blank lines left out), with the top level's statements a
target reaches. Each [block](glossary.md#block)'s
[body](glossary.md#body) is indented as `fmt` indents it, and its `ELSE`
and `END` lines are rows of their own
([Blocks in the table](#blocks-in-the-table)). So is a definition's body,
such as a `LAUNCH`'s, though the build doesn't run it.

**debug** is full, and:

- each step's output is kept, muted, after the step succeeds
  ([A step's output](#a-steps-output));
- the notes only debug shows ([Notes in debug](#notes-in-debug));
- a checksum is never shortened;
- after `Moved to`, with a blank row before and after it, a section headed
  `Slowest steps`: the three slowest steps, each with its time in the
  gutter and its short form after it. A step's short form is its keyword
  and the first word that isn't an option, with the value of each `FOR`
  name it's under: `RUN patch (patch = "widescreen")`. An `ADD` of a URL
  is `ADD` and the URL's last path component: `ADD bass-cd-1.2.zip`.

```text
     2.2s │  Signed (ad hoc)
     0.1s │  Moved to ~/"Games/Beneath a Steel Sky.app"
          │
          │  Slowest steps
     6.0s │    ADD bass-cd-1.2.zip
     5.0s │    ADD scummvm-2026.4.0-macosx.dmg
     1.4s │    RUN patch (patch = "subtitles")
          │
──────────┴─ Built in 17.9s (9 steps ran, 0 restored from cache)
```

#### The status column

| Status | For |
| --- | --- |
| `cached`, muted | A step restored from a layer, and a block whose every step was |
| A spinner and the time so far, yellow (`⠹ 12.3s`) | What's running: a step, signing, installing |
| The time it took (`1.4s`, `1m 2s`, `1h 2m`) | A step that ran, a block with a step that ran, signing and installing |
| `failed`, bold red | A step that failed |
| `cancelled`, yellow | The step running when the build was cancelled |

A statement worked out while planning has none. A block's status is on its
`END`, and its time includes keeping its layers, and restoring those found
partway through it (a stage's own layer is restored before it). A step's
time is its run alone ([Layers in the table](#layers-in-the-table)). A time
under a minute has one decimal (`0.0s` to `59.9s`); then it's minutes and
seconds (`1m 2s`), and from an hour, hours and minutes (`1h 2m`). A block
whose step failed or was cancelled has no `END` row, so no status
([Blocks in the table](#blocks-in-the-table)).

#### What's muted

- **A step is muted when it's restored from a layer.**
- **Any other statement is muted** when an earlier build reached it in the
  same planned form, after the same statements worked out while planning,
  and every step before it in its chain was restored. Its chain is its
  stage, and the stages that stage is built `FROM`.
- **An `END` or `ELSE`** is muted as its block's first line is.
- **Values and labels** keep their italics when muted. A status's time is
  never muted.

So in a second build with nothing changed, every statement's row is muted, and a change mutes
nothing after the step it makes run.

#### Values and labels

- **Each `${…}`'s value is beneath it** in full and debug, as JSON, after a
  `└` under its `$`: `└ "cd"`. A row's values take as few rows as fit, the
  rightmost placed first. A value that would run into the one to its right
  goes on the next row, with a `│` under its `$` on the rows between.
- **What wrappa adds is in parentheses**, capitalised, and in italic faint
  cyan: `(Not taken)`, `(Loop 1/3, patch = "subtitles")`, `(Changed: icon.icns)`.
  A value beneath its `${…}` is in the same colour.
- **A label about a statement** (`(Changed: …)`, a warning) is indented as
  the statement's continued lines are. One that stands for a body
  (`(Not taken)`, `(Loop …)`) is indented as the body is.
- **In `pretty`, a value wider than the terminal** is cut with `…`, as a
  row is ([The table's layout](#the-tables-layout)).

#### Blocks in the table

- **A branch not taken** keeps its `IF`, `ELSE IF` or `ELSE` row, its body
  replaced by `(Not taken)`. An `ELSE IF`'s condition shows its values only
  when it was worked out, so not after the branch that was taken.
- **A `FOR`'s rounds** are each headed `(Loop <n>/<of>, <name> = <value>)`.
- **An `END` names its block** when it's 10 or more rows below the block's
  first row, counting every row drawn between (values, labels, output kept):
  `END (of stage game)`, `END (of IF)`, `END (of FOR patch)`,
  `END (of LAUNCH)`. A stage is named `stage` and its name, a `FOR` by its
  keyword and name, and any other block by its keyword.
- **A block whose step failed or was cancelled has no `END` row**: the
  build stops at the step, and the footer follows.
- **A definition's body** (a `LAUNCH`'s, a `SIGNAL`'s, a `REGISTER`'s, an
  `ON`'s) is drawn in full and debug under it, though the build doesn't run
  it: its rows have no status and no values beneath them.

#### A step's output

A step's output, and anything else that hangs from its statement (a
download's progress, a wait, a failure's or a cancellation's note), hangs
from it on a rule two columns in, `│ <line>`, capped with `╰─`. The rule is
drawn only when something hangs from the statement. While it does, the
statement's continued lines move onto the rule:

```text
   ⠹ 0.9s │      RUN patch -d Resources/bass-cd-1.2 -p1 \
          │        │ -i ../patches/${const.patch}.diff
          │        │               └ "subtitles"
          │        │ patching file sky.dnr
          │        ╰─
```

- **While a step runs**, the last 6 lines it wrote are shown, muted, headed
  `… <n> earlier lines` when there are more.
- **When it succeeds**, its output is removed, leaving its row and its
  time. debug keeps it, muted.
- **When it fails**, its last 200 lines stay, in the default colour, headed
  `… <n> earlier lines` when there were more. The cap says what went wrong,
  in red ([Failures in the table](#failures-in-the-table)).
- **A cap's message starts with a capital letter**: `╰─ Exited with status 1`,
  `╰─ Couldn't download: …`, `╰─ Cancelled`.
- **Lines the builder dropped**, when the table fell behind a step or a
  started process writing faster than it could be drawn
  ([swift-api.md § "Building"](swift-api.md#building)), are one line where
  they would have been, in wrappa's italic faint cyan:
  `│ (3184 lines dropped)`.

**A step's output is cleaned before it's drawn**, so each line it wrote is
one row:

- escape sequences are removed;
- a line rewritten with `\r` (a progress bar) is drawn as its last part;
- bytes that aren't UTF-8 are replaced with U+FFFD (`�`);
- tabs are expanded;
- in `pretty`, a line wider than the terminal is cut with `…`, never
  wrapped.

#### Triggers in the table

A [signal](glossary.md#signal)'s [trigger](glossary.md#trigger) is a line
in the output of the step it happens during, in time order with the step's
output: `├ <signal> signal triggered (<field> = <value>, …)`, or
`├ <signal> signal triggered` with no data. The whole line is in wrappa's
italic faint cyan, the signal's name bold too; muted, the name is bold and
italic.

```text
   ⠹ 2.4s │    RUN --monitor-process=copying ./install-music.sh
          │      │ Installing the HD music pack
          │      ├ copying signal triggered ×52 (done = 364, total = 1024)
          │      ╰─
```

- **Triggers of one signal with no output between them are one line**,
  updated in place: `×<n>` after `triggered` counts them from the second,
  and its data is the latest trigger's.
- **They count among the last 6 lines**, and go with the output when the
  step succeeds. debug keeps them, muted.
- **A `TRIGGER` statement's trigger** is a group of its own under it, its
  `├` line capped with `╰─`, and it stays. compact doesn't show `TRIGGER`
  statements.
- **A trigger an `ON` caused** (the `TRIGGER` in its body) is drawn as any
  other, in the output of the run it happened during.
- **A trigger replayed** from a restored step's layer, or one that happens
  with no statement running, is shown in debug only.

#### A started process's output

A [process](glossary.md#process) a `START` began writes its output apart
from the running step's, which would seem to say the step wrote it. Once
the `START`'s row has finished, the process has a live group of its own
above the running step while it lives: a row with its name and its
command, `server › ./server.sh`, a spinner and its time, and its last 6
lines, its triggers among them. Its name is the one `START … AS` gives it,
or, without one, its command's first word.

When it ends (by itself, at its `STOP` or `WAIT`, or at its stage's or the
build's end), a finished
row takes its place, saying how it ended, from its `process-ended` event
([swift-api.md § "The builder's events"](swift-api.md#the-builders-events)):
`2m 4s │ server › ./server.sh (Stopped)`, `(Exited)`, or, `failed`,
`(Exited with status 1)` or `(Ended by SIGKILL)`. Its lines go when it ended as it should, and stay
when it didn't. debug keeps them, muted.

#### Why a step ran

A step that ran says why, as a label under it, from when it starts, in full
and debug. The label is on the first step of its chain that ran, past any
that ran with nothing changed and keep no layer, such as an `ADD` from the
download cache: a step after it ran because it did.

| Label | When |
| --- | --- |
| `(Changed: icon.icns)`, `(Changed: const.scummvm-version, "2026.4.0" → "2026.5.0")`, `(Changed: its text, "RUN make" → "RUN make install")` | What it reads differs from the last build's, a row for each input that differs, named as [building/layers.md](building/layers.md) names it |
| `(New: no earlier build had a step here)` | No earlier build had this step after the step before it |
| `(Unchanged, but its layer was pruned)` | Nothing changed, but the layer it would restore is gone |
| `(Built FROM scummvm, which changed)` | It's the first step of its stage that ran, because the stage it's built `FROM` changed |
| `(Built FROM <folder>, which changed)` | It's the first step of its stage that ran, because the folder its stage is built `FROM` changed |
| `(Runs on every build: it writes a session store)`, `(Runs on every build: what it downloads is only known when built)` | It can never be restored |

No step says why with `--cache off`, or in a build with nothing to compare
to.

#### Warnings in the table

A warning is shown under its statement, in italic yellow, ending with its
[check id](#check-ids), linked to its section of
[check-ids.md](check-ids.md) where the table is coloured:
`(Warning: nothing reads const.scummvm-arch [unused-declaration])`. A
warning the build comes across as it runs is shown so too, with no id, as
no check found it. In compact, which doesn't show the statement, the warning is a row
where the statement is reached in the run order, saying where it's written:
`(Warning: app.wap:20: nothing reads const.scummvm-arch [unused-declaration])`.

#### Waits and downloads

While a step waits for a [lock](glossary.md#lock), a note hangs from it
saying who holds it, from what the lock's holder recorded
([wrapp/stores.md § "How a lock is held"](wrapp/stores.md#how-a-lock-is-held)):

- **A build holds it** (`kind` `build`): `(wrappa build, pid <pid>)`, as in
  `Waiting for another build to finish downloading this (wrappa build, pid 4121)`,
  or, for a store, `Waiting for another build (wrappa build, pid 4121) to close store saves`.
- **An app holds it** (`kind` `app`): the app by its `name`, or its `app`
  id when the record has no name, then its pid:
  `Waiting for Beneath a Steel Sky (pid 3870) to close store saves`.

Once the lock is taken, the wait is said under the step in full and debug:
`(Waited 2.5s for another build's download of it)`. A wait given up says
why in the cap ([Failures in the table](#failures-in-the-table)).

While a step downloads, its progress hangs from it:
`Downloading 25.9 MB of 41.6 MB`.

#### Layers in the table

While a layer is kept after a step, or restored, a note hangs from its
statement: `Keeping a layer...` under the step, `Restoring a layer...`
under the stage's row. A layer kept once a process has ended or a mount
been removed, rather than as its step ended, hangs from the row of the
statement that ended it (its `STOP`, `WAIT` or `UNMOUNT`). It's gone when done; debug keeps it as
`(Kept a layer of 1.2 GB in 9.0s)` or `(Restored a layer in 0.4s)`. A
step's time is its run alone. A block's time, on its `END`, includes its
layers'.

#### Notes in debug

debug alone shows, under the step they're about:

- `(From the download cache)`, for a download the cache already had;
- `(Nothing to restore: no earlier build)`, on a stage's first step that
  ran with no reason ([Why a step ran](#why-a-step-ran)) when the cache is
  on and no step before it in its chain was restored;
- `(Downloaded 118.4 MB in 2.0s, unpacked in 3.0s)`, or
  `(Downloaded 118.4 MB)` when nothing's unpacked;
- the layers' notes ([Layers in the table](#layers-in-the-table)).

#### Custom instructions and modules in the table

In full and debug, a use of a [custom instruction](glossary.md#custom-instruction)
or a [code instruction](glossary.md#code-instruction) is a row, with its
body's statements indented under it as a block's are, with no `END`:

- **A custom instruction's statements** are headed `(From <file>:<line>)`,
  where its `REGISTER INSTRUCTION` is written, linked to the file.
- **A code instruction's statements**, which no file holds, are headed by
  its program, unlinked: `(From handlers/verify)`.
- **A [module](glossary.md#module)'s stage** is a `STAGE` row naming it as
  the run order does, its file linked. A [core module](glossary.md#core-module)'s
  file is linked to its page on wrappa's website.

#### Checksums in the table

A checksum is `<kind>:<hex>`, 32 or more hexadecimal digits, with no letter
or digit on either side. It's shortened to its first 8 digits and last 4:
`sha256:5614527f…4598`.

- in compact, always, except in a step that fails, drawn as full draws it;
- in full, only on a row, or in a value, that wouldn't otherwise fit the
  terminal;
- in debug, never;
- in a failure's cap, never.

#### Links in the table

Wherever the table is coloured, these are links (OSC 8), which a terminal
that has them opens with a click:

- the file's name in the header, to the file;
- each place the table names, `app.wap:<line>` (a warning's in compact, a
  custom instruction's `(From <file>:<line>)`), to that line;
- the app's path, in `Moved to`.

#### Colour in the table

`pretty` is coloured, except when `NO_COLOR` is set (and not empty) or
`TERM` is `dumb`. `plain` and `json` never are.

- **A statement** is coloured by its parts as a code editor colours it
  ([language-support.md § "What's highlighted"](language-support.md#whats-highlighted)),
  and dim when muted.
- **Values, labels and notes**, what wrappa adds, are in italic faint cyan.
- **A warning** is in italic yellow, and a failure's cap in red.
- **A running step's output** is muted; a failed step's is in the default
  colour.
- **The gutter's rule** and the header's and footer's rules are muted. The
  statuses' colours are in [The status column](#the-status-column), and
  the footer's in [The header and the footer](#the-header-and-the-footer).

#### ASCII

When the locale's character set isn't UTF-8, the table is drawn in ASCII:
`|` for `│`, `--` for `╰─`, `^` for `└`, `+` for `├` and the rules' corners,
`-` for `─`, `>` for `›`, `...` for `…`, `x` for `×`, and a spinner of
`|/-\`. There's no option for it. Here, in a terminal 80 columns wide:

```text
----------+- Building app.wap
          |  Target game
          |  Input  edition = "cd"
          |
   cached |  scummvm > 1 step
     3.0s |  game > ADD --checksum=sha256:53209b94...4593 --unpack "https://d...
     0.1s |  game > ADD icon.icns Resources/icon.icns
     0.1s |  game > ADD patches/subtitles.diff Resources/patches/
     1.4s |  game > RUN patch -d Resources/bass-cd-1.2 -p1 -i ../patches/subt...
     0.1s |  game > ADD patches/music-fix.diff Resources/patches/
     1.4s |  game > RUN patch -d Resources/bass-cd-1.2 -p1 -i ../patches/musi...
     0.1s |  game > ADD patches/widescreen.diff Resources/patches/
   failed |  game > RUN patch -d Resources/bass-cd-1.2 -p1 \
          |    | -i ../patches/${const.patch}.diff
          |    |               ^ "widescreen"
          |    | patching file sky.dnr
          |    | Hunk #1 FAILED at 214.
          |    | 1 out of 1 hunk FAILED -- saving rejects to file sky.dnr.rej
          |    -- Exited with status 1
          |
----------+- Failed after 7.6s (7 steps ran, 1 restored from cache, 1 failed)
```

#### Failures in the table

**A failure is said where it happened, and nothing is printed after the
footer.**

- **A step that fails** is shown in full at any detail level, except in
  `plain` once it has written a line ([The table as a log](#the-table-as-a-log)):
  its rows, why it ran, and its output, capped with what went wrong, in red and never
  shortened: `╰─ Exited with status 1`,
  `╰─ Couldn't download: the connection was lost after 25.9 MB`. A failure
  that has a [check id](#check-ids) has it after the message,
  `[<check-id>]`, linked to its section of [check-ids.md](check-ids.md)
  where the table is coloured. Most step failures have none.
- **Signing or installing that fails** says so in its row's cap.
- **Planning's errors** are printed as `wrappa lint` prints them
  ([Check ids](#check-ids)), and no table is drawn. Its warnings are drawn
  in the table ([Warnings in the table](#warnings-in-the-table)).
- **With `--reporter none` or `json`**, which draw no table, a failure is
  printed as `error:` and its reason, as any command's is, after the
  events, then the last lines the step wrote, if it wrote any, each after
  `  | `.
- **A failure no row holds** is a row of its own after the statements,
  `failed`, in red and never shortened, with its check id; a row for each
  problem when it's problems. It's one found after planning but before the
  first step, such as `--out` holding another app or an app with no id, or one
  on a block rather than a step, such as a link out of the app that a
  `LAYER-HINT`'s step made:
  `   failed │  The app has no id: give it one with APP --default-id, or the build's app id [no-app-id]`.

```text
   failed │  game › RUN patch -d Resources/bass-cd-1.2 -p1 \
          │    │ -i ../patches/${const.patch}.diff
          │    │               └ "widescreen"
          │    │ patching file sky.dnr
          │    │ Hunk #1 FAILED at 214.
          │    │ 1 out of 1 hunk FAILED -- saving rejects to file sky.dnr.rej
          │    ╰─ Exited with status 1
          │
──────────┴─ Failed after 7.6s (7 steps ran, 1 restored from cache, 1 failed)
```

#### The table as a log

`plain` writes the rows `pretty` would, in the same order, but never
redraws one, so a CI log or a file holds the table as it was built:

- **A step's rows are written when it ends**, with its status, or at its
  first line of output, with no status, its time then on its cap:
  `1.4s │ ╰─`. A step that fails after writing a line keeps the rows
  written then, so in compact it stays one row, not drawn as full draws it.
  A block's first row is written when it's reached, its body after it.
- **A step's output and triggers are written as they arrive**, and never
  removed, so a CI log shows a step that hangs. Only a run of one signal's
  triggers is held back, and written once it ends.
- **A wait for a lock** is written once when it starts
  (`Waiting for …`), and its `(Waited …)` when it ends, at every detail
  level, compact too, as it explains a pause in a log.
- **A started process's lines** are written as they come, each after its
  name, and its finished row when it ends:
  `          │  server │ Listening on port 8123`.
- **Nothing is redrawn**: there's no spinner, and a download's progress
  isn't written.
- **No row is cut** to a width.

```text
──────────┬─ Building app.wap
          │  Target game
          │  Input  edition = "cd"
          │
   cached │  scummvm › 1 step
     3.0s │  game › ADD --checksum=sha256:53209b94…4593 --unpack "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" Resources/
     0.1s │  game › ADD icon.icns Resources/icon.icns
     0.1s │  game › ADD patches/subtitles.diff Resources/patches/
          │  game › RUN patch -d Resources/bass-cd-1.2 -p1 -i ../patches/subtitles.diff
          │    │ patching file sky.dnr
          │    │ patching file sky.cpt
     1.4s │    ╰─
     0.1s │  game › ADD patches/music-fix.diff Resources/patches/
          │  game › RUN patch -d Resources/bass-cd-1.2 -p1 -i ../patches/music-fix.diff
          │    │ patching file sky.dnr
          │    │ patching file sky.cpt
     1.4s │    ╰─
     0.1s │  game › ADD patches/widescreen.diff Resources/patches/
          │  game › RUN patch -d Resources/bass-cd-1.2 -p1 -i ../patches/widescreen.diff
          │    │ patching file sky.dnr
          │    │ patching file sky.cpt
     1.4s │    ╰─
          │
     2.2s │  Signed (ad hoc)
     0.1s │  Moved to ~/"Games/Beneath a Steel Sky.app"
          │
──────────┴─ Built in 9.9s (8 steps ran, 1 restored from cache)
```

### Stopping a build

Ctrl-C (`SIGINT`), `SIGTERM` or `SIGHUP` during `wrappa build` cancels the
build rather than ending the CLI at once, as the build's processes live in
sessions of their own and would be left running
([wrapp/processes-and-mounts.md](wrapp/processes-and-mounts.md)). The
build is cancelled as [swift-api.md § "Building"](swift-api.md#building)
cancels one: what it started is stopped as `STOP` does, its mounts removed,
its session stores and staging removed and its locks released, and what was
at `--out` is left as it was. The table ends with the running step's row
`cancelled`, capped `╰─ Cancelled`, then the footer
`Cancelled after <time>`, and nothing after it. The CLI exits with 128 plus
the signal's number: 130 for Ctrl-C. With `--reporter json`, the events end
with the `cancelled` outcomes of the running step, each block open around
it, and the build. With `json` or `none`, which draw no footer,
`error: cancelled` follows. A build stopped while it's planned, before the
table starts, prints `error: cancelled` alone with `pretty` and `plain` too.

```text
   cached │  scummvm › 1 step
     3.0s │  game › ADD --checksum=sha256:53209b94…4593 --unpack "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-c…
cancelled │  game › ADD icon.icns Resources/icon.icns
          │    ╰─ Cancelled
          │
──────────┴─ Cancelled after 5.4s (1 step ran, 1 restored from cache, 1 cancelled)
```

A second signal while it's cleaning up ends the CLI at once, with 128 plus
that signal's number. It says, on a line of its own where the running rows
were, that its mounts and session folders may be left behind. What the build
started is still stopped, and the disk images it attached detached, as when
the CLI is killed
([wrapp/processes-and-mounts.md § "A `RUN`'s processes"](wrapp/processes-and-mounts.md#a-runs-processes));
its locks are let go of as the CLI ends.

### Signing

The build's last step signs the app, as macOS runs nothing on Apple silicon
that isn't signed, and the build has changed what it copied in (the
[launcher](glossary.md#launcher), `Info.plist`, the tree, the launch it recorded).

- **By default it's signed ad hoc**, with `/usr/bin/codesign`, which macOS
  has without Xcode. The app runs on the Mac that built it; another Mac's
  Gatekeeper refuses it as from an unidentified developer until the person
  allows it.
- **With `--sign <identity>`** (or the [Swift API](swift-api.md)'s), it's signed with that
  identity and the hardened runtime, and with a secure timestamp
  (`--timestamp`, which asks Apple's server, so it needs the network), for
  an app to share. Notarising it is left to whoever shares it: until it's
  notarised, another Mac's Gatekeeper refuses it as it does one signed ad
  hoc.
- **Either way, with the entitlements the `.wap` file's `APP`s add up to**
  (`APP --entitlement`), and none it doesn't name
  ([wrapp/instructions.md § "APP"](wrapp/instructions/app.md)).
  They're the app's own programs': the app, its executable, and what's in
  its tree. A library is given none, as codesign puts entitlements in a
  program only: what a library loads with is its program's. A bundle wrappa adds itself, such as the
  [rosetta module](modules/rosetta.md)'s helper (one whose bundle
  identifier starts `cafe.cals.wrappa.`), is signed with none, and what's
  in it too, as it's no part of what the `.wap` file asked for; with
  `--sign`, still with the hardened runtime.
- **A symlink that leads out of the app fails the build**, as signing
  would refuse it at the end (a Wine prefix's `dosdevices/z:`, pointing at
  `/`, is one). It's checked wherever a layer could be kept: after a step
  with nothing alive or in place (inside a `LAYER-HINT` too, as where
  layers are kept never changes what a build makes), and at the `STOP`, `WAIT` or `UNMOUNT`
  that ends the last of what was
  ([wrapp/processes-and-mounts.md § "Layers"](wrapp/processes-and-mounts.md#layers)).
  So a link that's gone by then passes, as a mount's is: one a process
  makes for as long as it runs, such as a [Wine session](glossary.md#wine-session)'s links to its
  drives, removed when Wine's server stops. One that's still there fails
  the build, naming the link and the steps since the last check. A link
  inside the app is fine.
- **Finder information and resource forks are removed first**
  (`com.apple.FinderInfo` and `com.apple.ResourceFork`, on any file or
  folder in the app), as codesign refuses them in a bundle it seals: a disk
  image `hdiutil` makes, such as a Wine prefix's, has Finder information.
- **Everything executable in it is signed, from the inside out**: each
  program and library in the tree, each executable handler copied in
  ([extensions/executable-handlers.md § "In a launch"](extensions/executable-handlers.md#in-a-launch)),
  the app's executable (wrappa's launcher, or `APP --executable`'s), and
  then the app, which seals the tree, `launch.json` and
  `Info.plist`. A file in the tree that's already signed is signed again
  with the app's identity. The exception is an ad hoc build: there, one
  whose signature still matches its contents is left as it is when it
  already has what it would be given. That's a program signed ad hoc with
  exactly the entitlements it would be given (none, when it would be given
  none), or a library signed by anyone. Any signer will do because a
  library is given none, and an ad hoc app's programs, with no hardened runtime, load a library whoever
  signed it (Wine's, signed with wine-mac-builds' Developer ID). Signing
  rewrites a file, so it would stop sharing its blocks with the APFS
  clones of it in other apps and layers (Wine's programs and libraries,
  hundreds of megabytes in each app). A `--sign` build signs it again.
  That's read from the file's own Mach-O signature (its code directory's
  flags and its entitlements), every architecture of a universal file
  alike; one the linker alone signed counts as not signed, as it can carry
  no entitlements. Whether its signature still matches is checked with the
  Security framework, in-process: one changed since it was signed (patched
  by a `RUN` or an `EDIT`) is signed again, as macOS would refuse it. The
  app's executable and the app are always signed.
- **Signing that fails fails the build**, naming the file.

## wrappa fmt

```text
wrappa fmt <file or folder>… [--check] [--allow-path <path>]…
```

Writes `.wap` files in the one style, in place, a folder searched, with the
folders inside it, for files ending in `.wap` (a
module's, [modules/overview.md](modules/overview.md)), hidden files and
folders left out. A file that doesn't parse isn't formatted: its problems are
printed as `lint` prints them, and fmt fails (1) once it has done the other
files. A line it can't place is printed as a `note:`, which doesn't fail it.

| Option | Meaning |
| --- | --- |
| `--check` | Changes nothing, names each file that isn't formatted (a line each, on standard output), and fails if any isn't |
| `--allow-path <path>` | A folder or file `fmt` may read to find a signature: a code instruction's program, or a module a file uses, outside the paths it's given. As for [`plan`](#wrappa-plan). Repeatable. |

### The style

`wrappa fmt` writes `.wap` files in one style, in place, and `wrappa fmt --check`
fails on one that isn't:

- instructions in upper case, their [keyword](glossary.md#keyword) alone (`ELSE IF` as two words),
  and a signature's connecting words with them (`FROM`, `IN`, `MATCHES`,
  `STATE CHANGE`),
  a custom one's included where it's used. Its name is in lower case where
  `REGISTER INSTRUCTION` defines it. `AS` and the operators
  (`AND`, `OR`, `NOT`, `IN`, `HAS`) are in upper case too, inside a `${…}`
  as anywhere, and `true`, `false` and `null` are as JSON writes them
  ([wrapp/syntax.md § "Case"](wrapp/syntax.md#case)). So an `as`
  ending a `START`'s raw command is written `AS`, showing what wrappa reads:
  `START say Save as draft` becomes `START say Save AS draft`
  ([wrapp/syntax.md § "A raw command"](wrapp/syntax.md#a-raw-command)).
  An expression is wherever one is written: after `=`, the rest of an `IF`'s
  line, a `${…}` (in a raw command too) and an option's bracketed value. A
  word that isn't one keeps its case (`--name=True` may be text), and so do
  quoted text, an object's key (`{in: 1}`) and a name (`const.in`). A
  watcher's keyword is an instruction's, so it's upper case too, with the
  connecting words of wrappa's own watchables (`ON LOG … MATCHES …`);
- two spaces of indent for each block's body (`STAGE`, `REGISTER`,
  `SIGNAL`, `IF`, `ELSE`, `FOR`, `WHILE`, `REPEAT`, `TRY`, `LAYER-HINT`,
  `LAUNCH`, `ON`), whether a line opens one being read from its signature
  ([wrapp/syntax.md § "What a signature tells the parser"](wrapp/syntax.md#what-a-signature-tells-the-parser)).
  Where a code instruction's program gave none, `fmt` keeps the file's
  indentation for it, and says so. Such a line (a module's instruction too,
  until modules are read) keeps its spacing as well, as its words may be a
  raw command, and only its keyword is written in upper case;
- every stage above the top level's `FROM`, or, with none, above the first
  top-level step, in the order they were written, so the top-level steps
  come last. Everything else at the top level
  keeps its order. As where a stage is written never changes what it does,
  this never changes what anything reads
  ([The top level](wrapp/blocks-and-scope.md#the-top-level)). A step
  here is a statement that runs a process or changes the tree (`ADD`, `RUN`, `EDIT`,
  `START`, `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`), one of a custom or module's
  instruction, which may, or an `IF`, `FOR` or `LAYER-HINT` holding one.
  The comment lines leading into the step or `FROM` (with no blank line
  between) stay with it, the stages going above them;
- a line continued with `\` indented four spaces past its statement, and
  a comment line between its continued lines with them. A line continuing an
  expression whose bracket is open keeps the indent it had past the line it
  continues (a tab counting as two spaces);
- one space between a line's words, and within an expression outside
  quoted text. Spacing is kept as written within a raw command, which is
  the shell's (except the blanks ending it, which the shell never gets),
  within a `${…}`, and within an option's bracketed value. There's one
  space before a comment after a line too;
- one blank line between stages, before the comments that lead into a
  `STAGE` and after its `END`, never two blank lines in a row, and none at
  the start or end of the file or of a body. The file ends with one line
  break, and each line with `\n`;
- comments kept where they are, with their text unchanged, and a comment
  after a statement kept the distance from it it had. A comment line is
  indented as the lines of the body it's in are, and the comment lines
  leading into a `STAGE` (with no blank line between) move with it.

It reads a file into a syntax tree that loses nothing (comments, blank lines
and continued lines included) and writes it back from that; planning reads the
parser's tree instead and ignores all of it.

## wrappa store

```text
wrappa store list [--format plain|json]
wrappa store remove <key> (--app <id> | --all-apps | --shared) [--retention keep|cache]
```

`list` shows the kept and cache stores on the Mac, each by its
[store key](glossary.md#store-key) (`com.example.beneath-a-steel-sky.saves`,
`cafe.cals.wrappa.wine.prefix-data`, `com.example.platform.sign-in.alice`),
with its retention, whether it's shared by an app (which) or by key, its
size, and whether its lock is held. It finds the stores shared by an app
through the index of apps with stores, never by looking through every
app's folders ([wrapp/stores.md § "Where each lives"](wrapp/stores.md#where-each-lives)).
`--format json` prints them as one JSON document, every field always
present:

```json
{ "format": "wrappa-stores/1",
  "stores": [ { "key": "com.example.beneath-a-steel-sky.saves", "retention": "keep", "shared-by": "app-bundle-id",
                "app": "com.example.beneath-a-steel-sky", "size": 52428800, "path": "/Users/me/Library/Application Support/com.example.beneath-a-steel-sky/stores/com.example.beneath-a-steel-sky.saves",
                "lock": { "held": true, "holder": { "pid": 4182, "kind": "app", "app": "com.example.beneath-a-steel-sky", "since": "…" } } } ] }
```

`--format plain`, the default, prints a line for each store: its key,
retention, whose it is, size and lock
(`com.example.beneath-a-steel-sky.saves  keep  app com.example.beneath-a-steel-sky  12 KB  free`).

`app` is `null` for a store shared by key; `size` is in bytes, the
store's whole folder (`contents/` and `store.json`); `lock` is
`null` for a store without one, and `holder` is `null` when it isn't held,
otherwise as the lock's file records it.

`remove` removes one, as
[wrapp/stores.md § "How a lock is held"](wrapp/stores.md#how-a-lock-is-held)
says:

- **Whose is required**: `--app <id>`, one app's store shared by its app;
  `--all-apps`, that key's store for every app in the index; or
  `--shared`, the store shared by key.
- **`--retention`** is needed only when a kept store and a cache store
  have the same key: given otherwise, or missing then, the command line is
  wrong (exit 2).
- **A store whose lock is held is left alone**, naming the holder (`error:`
  on stderr, exit 1); it doesn't wait. A store without `--exclusive` has no lock, so it's removed
  even while something uses it.
- **A key is case-insensitive**, as in a `.wap` file.

## wrappa clean layers

```text
wrappa clean layers [--prune]
```

Removes every layer ([building/layers.md](building/layers.md)), or, with
`--prune`, only those the pruning policy would: unused for 30 days, then
the least recently used beyond 40 GB. Neither touches a layer a build is
using. Removing every layer also clears what's kept beside them: the hash
cache, the [interpreter record](building/layers.md#a-scripts-interpreter),
the [record of the step after each key](building/layers.md#the-record-of-the-step-after-each-key),
the [record of run keys](building/layers.md#the-record-of-run-keys), and
every layer lock's file no build holds. It leaves
stores and the download cache alone.

## wrappa hash

```text
wrappa hash <path>
```

Prints the checksum `ADD --checksum` takes for a path
([wrapp/instructions.md § "ADD"](wrapp/instructions/add.md)), ready to
paste: `sha256:<hash>`, of a file's bytes or a folder's NAR serialisation.
A symlink in a folder is hashed as a symlink, not followed; the path given,
if it's a symlink itself, is followed, as an `ADD`'s source is resolved. It reads only the path it's given, and exits non-zero if it can't
read all of it.

## wrappa module

```text
wrappa module <module> [--allow-path <path>]… [--<param>=<value>]… <tool> [<arguments and options>…] [--format text|json]
wrappa module <module> [--allow-path <path>]… <tool> --help
wrappa module <module> [--allow-path <path>]…
```

Runs a module's [tool](glossary.md#tool), a command it offers outside any
build
([extensions/extension-points.md § "REGISTER TOOL"](extensions/extension-points.md#register-tool)):

```text
wrappa module wine audit ~/Applications/Notepad++.app
wrappa module wine shadows ~/Applications/Notepad++.app --remove=4c13…
wrappa module ./modules/platform.wap --account=alice sign-out
```

- **`<module>` is named as `USE` names one**: a core module by its name
  (`wine`), any other by its path (with `./`, `../` or `/`). A bare name
  that isn't a core module this wrappa has fails as `USE` fails,
  `unknown-module`, saying a file is written `./…` when it looks like one
  (`m.wap`). A module's
  file named here is read as the `.wap` file given to `wrappa lint` is, and
  a handler it registers as `USE` reads one, allowed or pinned by its
  `--checksum`. Its top level is run, without a tree, to find its tools.
- **`--allow-path <path>`**, before the tool's name, allows a folder or
  file the module and its handlers may be read from, as for
  [`plan`](#wrappa-plan), so a tool registered without `--checksum` can
  run. Repeatable.
- **The module's params come before the tool's name**, given as `USE`
  gives them ([modules/overview.md § "Its params"](modules/overview.md#its-params)),
  so they're never mistaken for the tool's options. Running a tool needs
  every param without a default; listing the tools and a tool's `--help`
  need none, as which tools a module has never depends on a value.
- **What follows the tool is parsed by its signature**: its arguments and
  options, written as a statement's are, refused with exit code 2 if
  they don't match, before the tool runs. `--help` prints them, and
  `wrappa module <module>` lists the module's tools.
  - **An option is `--<name>=<value>`**, and one of kind `bool` may be
    given bare, `--<name>`, for `true`, as a statement's may
    ([wrapp/types.md § "Booleans given bare"](wrapp/types.md#booleans-given-bare)).
  - **A value, an argument's or an option's, is read by its kind** as
    `--input` reads one ([INPUT](wrapp/instructions/input.md)): text as
    written, anything else as its kind reads it (`--port=8123` a number,
    `--fonts=["arial"]` a list). One of a path's format
    (`host-relative-path`, `any-path`) is made absolute from the current
    directory, as every path on the command line is, and so is one in a
    list or an object.
- **It prints the value the tool returns**, as text, or as JSON with
  `--format json`. As text, a string is printed as it is, and any other
  value as JSON indented by two spaces. A tool that fails exits 1,
  printing its error.
- **It runs unsandboxed**, as a launch does
  ([isolation.md § "Tools"](isolation.md#tools)).
- **`--format`**, `--help` and `--allow-path` are wrappa's, so a tool
  can't declare any of them, nor a module a param of their names.

## wrappa lsp

```text
wrappa lsp [--syntax-only]
```

A language server for [Wrapp](glossary.md#wrapp): it speaks the Language
Server Protocol on its standard input and output, for a code editor to
start ([language-support.md § "The language server"](language-support.md#the-language-server)).
It colours a `.wap` file (semantic tokens), shows its problems (diagnostics)
and formats it, and runs until the editor tells it to exit.

| Option | Meaning |
| --- | --- |
| `--syntax-only` | Colours and the syntax's problems only: no full check and no formatting, which may read modules and ask code instructions' programs, so nothing a `.wap` file names is run ([language-support.md § "In a folder not trusted"](language-support.md#in-a-folder-not-trusted)) |

It exits 0 when the editor sends `exit` after `shutdown`, and 1 when its
input ends, or `exit` comes, without one.
