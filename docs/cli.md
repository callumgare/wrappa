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

A failure prints `error:` and its reason. A problem in a `.wap` file names its
file and line, and every problem its [check id](#check-ids)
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

`wrappa plan` prints each statement as it will run, with where it was
written, and the disk space the steps need.

```text
$ wrappa plan app.wap --allow-path stay-awake.sh
APP --name="Stay Awake" --default-id=com.example.stay-awake    # app.wap:2
ADD /Users/you/stay-awake/stay-awake.sh MacOS/stay-awake.sh    # app.wap:4
LAUNCH MacOS/stay-awake.sh    # app.wap:5
needs no space for steps
```

`wrappa build` runs the steps, signs the app and installs it at `--out`.
In a terminal its progress is redrawn in place; `--progress=plain` prints
it a line at a time, as in a log.
`#1` is the build's first step; `#-` marks a statement that isn't a step
([Progress](#progress)).

```text
$ wrappa build app.wap --out "Stay Awake.app" --allow-path stay-awake.sh --progress=plain
build started
stage (top level) started
#- [-/1] APP --name="Stay Awake" --default-id=com.example.stay-awake
#1 [1/1] ADD stay-awake.sh MacOS/stay-awake.sh
#1 ran 0.0s
#- [-/1] LAUNCH MacOS/stay-awake.sh
stage (top level) built
signing (ad hoc)
signed (ad hoc)
installed /Users/you/stay-awake/Stay Awake.app
build succeeded in 0.2s
$ open "Stay Awake.app"
```

A second build with nothing changed restores its steps from the
[layer](glossary.md#layer) cache instead of running them: `#1 restored`
in place of `#1 ran 0.0s` ([building/layers.md](building/layers.md)).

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
  ([wrapp/instructions.md § "FROM"](wrapp/instructions.md#from)).
  No stage builds on or copies from itself, and no
  stage declares a name it already has (counting what custom instructions'
  [bodies](glossary.md#body) declare there). No `FOR`, `REPEAT` or `WHILE` body declares anything, and no `FOR`'s name is
  one an outer `CONST` has ([wrapp/instructions.md § "FOR"](wrapp/instructions.md#for)).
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
  ([wrapp/instructions.md § "FROM"](wrapp/instructions.md#from));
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
  ([wrapp/instructions.md § "APP"](wrapp/instructions.md#app));
- every `ADD --mirror` is on an `ADD` that gives `--checksum`, of a download
  ([wrapp/instructions.md § "ADD"](wrapp/instructions.md#add));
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

`lint`, `plan` and `build` print problems so, `build`'s warnings among its
progress included. A failure that isn't a problem in a `.wap` file has no
id: a step that failed (`error: #1 [1/1] RUN failed: exited with status 1`),
or a warning the build came across as it ran, such as a `LAYER-HINT` not
followed. The language server shows the id beside the problem, linked to
its section on the website
([language-support.md § "The language server"](language-support.md#the-language-server)).
Each id is explained in
[check-ids.md](check-ids.md), with an example of its mistake and its fix
where one `.wap` file can show it.

## wrappa plan

```text
wrappa plan <file> [--target <stage>] [--input <name>=<value>]… [--allow-path <path>]… [--allow-net-req <url>]… [--format plain|json]
```

Prints what building a stage would run, each step with where it was written,
and the disk space it needs at least
([building/planning.md](building/planning.md)).

| Option | Meaning |
| --- | --- |
| `--target <stage>` | The stage to build. Without it, the file's top level is built, and a file whose top level builds nothing fails ([The top level](wrapp/blocks-and-scope.md#the-top-level)) |
| `--input <name>=<value>` | An input's value, by name. Repeatable, an input given once: giving one twice is a wrong command line (2). |
| `--allow-path <path>` | A folder or file outside the app the build may read: relative or absolute; or `*` for any path, with a warning ([isolation.md § "Allowed paths"](isolation.md#allowed-paths)). Repeatable. |
| `--allow-net-req <url>` | A URL the build may request, with everything beneath it, or a host alone (`example.com`); or `*` for any request, with a warning ([isolation.md § "Allowed requests"](isolation.md#allowed-requests)). Repeatable. |
| `--format plain\|json` | The plan as text, a step a line (the default), or as one JSON document ([building/planning.md § "The plan as JSON"](building/planning.md#the-plan-as-json)). |

## wrappa build

```text
wrappa build <file> --out <app> [--target <stage>] [--input <name>=<value>]… [--app-id <id>] [--icon <path>] [--sign <identity>] [--cache all|off] [--lock-wait <duration>] [--force] [--allow-path <path>]… [--allow-net-req <url>]… [--progress auto|plain|tty|quiet|none|json]
```

Builds a stage into an app with the runner, then signs it, printing its
progress on stderr as it goes ([Progress](#progress)).

| Option | Meaning |
| --- | --- |
| `--out <app>` | Where the app is written. An app already there is replaced if its bundle id is the one being built; otherwise the build fails before it starts, naming both ids, unless `--force` is given. Anything else there (a file, a folder that isn't an app) fails it too. The app is built in a staging folder beside it, then swapped into place in one step, so a failed build leaves what was there as it was; an app there that's running (any process whose executable is inside it) fails the build at the swap, naming its processes ([swift-api.md § "Installing"](swift-api.md#installing)) |
| `--force` | Replaces whatever is at `--out`, whatever its id |
| `--target`, `--input`, `--allow-path`, `--allow-net-req` | As for [`plan`](#wrappa-plan) |
| `--app-id <id>` | The app's id, over the `.wap` file's `APP --default-id`; never `wrappa` ([wrapp/instructions.md § "APP"](wrapp/instructions.md#app)) |
| `--icon <path>` | The app's icon, an `.icns`, over the `.wap` file's `APP --icon`. A relative path is from the current directory, not the app. It's copied in to the app's `Resources/` as one from outside the app is ([wrapp/instructions.md § "APP"](wrapp/instructions.md#app)), and is allowed by being given, as an input's path is. |
| `--sign <identity>` | Signs the app with this code-signing identity from the person's keychain (`Developer ID Application: …`, or its SHA-1 hash), with the hardened runtime, rather than ad hoc ([Signing](#signing)) |
| `--cache all\|off` | Which layers the build uses: `all` (the default) restores and keeps them; `off` restores none and keeps none ([building/layers.md](building/layers.md)) |
| `--lock-wait <duration>` | How long a step waits for a store's [lock](glossary.md#lock) another build or app holds before failing, as `30s` or `1h30m` ([wrapp/types.md](wrapp/types.md)); 30 minutes by default ([wrapp/stores.md](wrapp/stores.md)) |
| `--progress <mode>` | What it prints as it builds, as `docker build --progress` does: `auto` (the default), `plain`, `tty`, `quiet`, `none` or `json` ([Progress](#progress)) |

A build never asks anything: what it needs is given before it starts.

### Progress

`wrappa build` prints its progress on stderr, in the form `--progress`
names, as `docker build --progress` does. Its stdout
holds nothing but `quiet`'s line, so a script can take the app's path alone.

| `--progress` | Prints |
| --- | --- |
| `auto` (the default) | `tty` when stderr is a terminal and `TERM` isn't `dumb`; `plain` otherwise, as in a CI log or a file. |
| `plain` | Each of the build's [events](glossary.md#event) a line, as it happens, the steps' output included: a step starts as Docker names one (`#5 [game 3/7] RUN ./install.sh`), each line it writes follows as `#5 \| <the line>`, and it ends as `#5 ran 3.2s` (or `restored`, `failed`, `cancelled`). A statement worked out while planning is one line, with what it decided or came to (`#- [game -/7] IF ${input.edition} == "standard"  taken`). A warning is written as `lint` writes one (`app.wap:3:1: warning[unread-input]: …`). Its signals' triggers are printed too, with their data. |
| `tty` | A view redrawn in place: each statement running, with its time so far and the last lines it wrote, and a download's progress or a wait for a store's lock beneath it. A statement that ends leaves the view as a line with its outcome and time, and a warning is printed above the view as it comes. When the build ends, the view gives way to a line saying where the app was put and how long it took. |
| `quiet` | Nothing as it builds but warnings; when it succeeds, the app's path on stdout, a line of its own. |
| `none` | Nothing. |
| `json` | The events and the signals' triggers with their data (not its states' changes), one JSON object a line, each with its `kind` ([swift-api.md § "The builder's events"](swift-api.md#the-builders-events)). |

A [statement](glossary.md#statement) is labelled, by `plain` and `tty`,
as Docker labels a step: `#5 [game 3/7]`, its number among the build's
steps, then its stage and its place among the stage's steps. A statement
that isn't a step has dashes for its number and position, which don't apply
to it: `#- [game -/7] APP --name=Game`, and at the top level with a target,
which has no steps, `#- [-/-]`. Each run of dashes is as wide as
the step before's number (the build's last step) and position (its stage's
last step), one dash before any, so its line lines up with theirs
(`#12 [game 10/14] …`, then `#-- [game --/14] …`). Each shows the statement
as written, not as planned
([swift-api.md § "The builder's events"](swift-api.md#the-builders-events)):

```text
#- [-/3] INPUT edition --default=standard  "standard"
#- [-/3] IF ${input.edition} == "standard"  taken
#1 [1/3] RUN echo ${const.greeting}
#1 ran 0.0s
#- [-/3] FOR n IN ["1", "2"]  2 rounds
#2 [2/3] ADD files/${const.n} Resources/
```

`tty` colours each statement as written, by its parts, as a code editor
does ([language-support.md § "What's highlighted"](language-support.md#whats-highlighted)):
its keyword, options, quoted words, `${…}`, a command's shell. It colours
nothing else: not the label, what the statement decided or came to, its
outcome, its time or what a step writes. `plain` and `json` are never
coloured, nor is `tty` when `NO_COLOR` is set (not empty) or `TERM` is
`dumb`.

A failure is printed after the progress whatever the form, `none` too, as
`error:` and its reason, as any command's is.

### Stopping a build

Ctrl-C (`SIGINT`), `SIGTERM` or `SIGHUP` during `wrappa build` cancels the
build rather than ending the CLI at once, as the build's processes live in
sessions of their own and would be left running
([wrapp/processes-and-mounts.md](wrapp/processes-and-mounts.md)). The
build is cancelled as [swift-api.md § "Building"](swift-api.md#building)
cancels one: what it started is stopped as `STOP` does, its mounts removed,
its session stores and staging removed and its locks released, and what was
at `--out` is left as it was. Then it prints `error: cancelled` and exits with
128 plus the signal's number: 130 for Ctrl-C. With `--progress plain` or
`json`, the events printed end with the cancelled step's, stage's and
build's `cancelled` outcomes.

A second signal while it's cleaning up ends the CLI at once, with 128 plus
that signal's number, saying that its mounts and session folders may be left
behind. What the build started is still stopped, and the disk images it
attached detached, as when the CLI is killed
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
  ([wrapp/instructions.md § "APP"](wrapp/instructions.md#app)).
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
what explains a miss, and every layer lock's file no build holds. It leaves
stores and the download cache alone.

## wrappa hash

```text
wrappa hash <path>
```

Prints the checksum `ADD --checksum` takes for a path
([wrapp/instructions.md § "ADD"](wrapp/instructions.md#add)), ready to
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
    `--input` reads one ([wrapp/input.md](wrapp/input.md)): text as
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
