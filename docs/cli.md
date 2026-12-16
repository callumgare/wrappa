# The `wrappa` CLI

`wrappa` is the command-line interface to the wrappa Swift package. It checks,
plans, formats and builds [`.wap` files](glossary.md#wap-file)
([wrapp/overview.md](wrapp/overview.md)). Its commands are Second Chance's builder tool's,
`wrapp-builder` (`~/repos/second-chance/docs/dev-cli.md § "wrapp-builder"`),
with `check` named `lint`, plus the [store](glossary.md#store) and [layer](glossary.md#layer) commands Second Chance's
`sc` has. It parses arguments, calls the package and prints what comes back: the
package is the product, and everything the CLI does can be done from Swift
([swift-api.md](swift-api.md), which maps each command and flag).

| Command | Second Chance's | Does |
| --- | --- | --- |
| [`wrappa lint`](#wrappa-lint) | `wrapp-builder check` | Checks a `.wap` file, planning its [target](glossary.md#target), without building it |
| [`wrappa plan`](#wrappa-plan) | `wrapp-builder plan` | Prints what building a [stage](glossary.md#stage) would run |
| [`wrappa build`](#wrappa-build) | `wrapp-builder build` | Builds a stage into an [app](glossary.md#app) |
| [`wrappa fmt`](#wrappa-fmt) | `wrapp-builder fmt` | Writes `.wap` files in the one style |
| [`wrappa store`](#wrappa-store) | `sc store` | Lists and removes stores |
| [`wrappa clean layers`](#wrappa-clean-layers) | `sc clean layers` | Removes every layer, or prunes them |
| [`wrappa hash`](#wrappa-hash) | none | Prints a folder's or file's checksum, for `ADD --checksum` |
| [`wrappa module`](#wrappa-module) | none | Runs a module's [tool](glossary.md#tool) |
| [`wrappa lsp`](#wrappa-lsp) | none | A language server for code editors |

A failure prints `error:` and its reason. A problem in a `.wap` file names its
file and line. Every command exits with one of:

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
  its [kind](glossary.md#kind) ([wrapp/types.md](wrapp/types.md)); a `STATE` or `CONST`
  given a `--kind` has a value that matches it, and one without has a value
  other than `null`, an empty list or a list whose items differ in kind; a
  `STATE` has a value, a `--kind` or both; a kind admits `null` only where
  its declaration's value or default is `null`; every `SET` gives a value of its [state](glossary.md#state)'s kind, declared
  or taken from its value, an object's exactly its [fields](glossary.md#field)
  (`SET window = {widht: 900, …}` is an error)
  ([wrapp/types.md § "A state's or constant's kind"](wrapp/types.md#a-states-or-constants-kind));
  no `\"` is written in an expression, where a quote is `""`
  ([wrapp/syntax.md § "After `=`"](wrapp/syntax.md#after-)); no list
  or object is read into a word with anything else in it
  ([wrapp/types.md § "A value in a word"](wrapp/types.md#a-value-in-a-word)).
  Something newer than this
  wrappa (an instruction, an option, an operator) is an error naming it and,
  where wrappa can tell, the version that added it; a `.wap` file's own
  instruction sharing a name a later wrappa gave a core instruction is an
  error saying so, fixed by renaming its own;
- every path is in the app, or one outside it the build may read
  ([isolation.md](isolation.md#paths-outside-the-app)); nothing is written
  outside the app. A `stage://<stage>/<path>` [source](glossary.md#source) is checked against the stage
  it's added from. A path a [custom instruction](glossary.md#custom-instruction) writes, or one a `${…}` starts, is
  checked when the build is planned, in the stage that has it;
- stage names follow Docker's rule, and a custom instruction's name the
  rule for instruction names, and isn't a core instruction's;
- every value read (a `${…}` in a word, or a name in an [expression](glossary.md#expression))
  names something there is ([Values](wrapp/value-expressions.md)), in any branch;
  every file it names is there, and one outside the app is allowed
  ([isolation.md](isolation.md#paths-outside-the-app)); a [handle](glossary.md#handle) is written
  by its name where one is taken, and a value read with `${…}`
  ([wrapp/syntax.md § "Handles and values"](wrapp/syntax.md#handles-and-values));
- every stage, instruction, [signal](glossary.md#signal), store, [lock](glossary.md#lock) and input named is declared
  where it can be used: above it in the [run order](glossary.md#run-order), in its stage, in a stage
  it's built `FROM`, or at the [top level](glossary.md#top-level), and nothing reads what's declared
  below it, at the top level as in a stage, whether or not a target is
  given, as the same `.wap` file can be built either way
  ([execution-model.md § "The top level and the tree"](execution-model.md#the-top-level-and-the-tree));
  no stage builds on or copies from itself, no
  stage declares a name it already has (counting what custom instructions'
  [bodies](glossary.md#body) declare there), no `FOR`, `REPEAT` or `WHILE` body declares anything, no `FOR`'s name is
  one an outer `CONST` has ([wrapp/instructions.md § "FOR"](wrapp/instructions.md#for)),
  every [statement](glossary.md#statement) uses an instruction
  its [context](glossary.md#context) takes (a `PARAM` only first in a `REGISTER INSTRUCTION`,
  `SIGNAL` or `REGISTER COMMAND-RUNNER` [block](glossary.md#block), or at a module's top level, a runner's only options, and none `RUN`
  or `START` has; a module's of no handle's kind, and none named `checksum`,
  `format`, `help` or `allow-path`; a `FIELD` only in a `REGISTER KIND` or `SIGNAL` block;
  [wrapp/blocks-and-scope.md § "Contexts"](wrapp/blocks-and-scope.md#contexts)),
  every `RETURN` is the last statement of its body, or of each branch of a final
  `IF`, each returning a handle of the same kind, and that of its
  `--kind`, every statement of a custom
  instruction gives its [parameters](glossary.md#parameter), and nothing the instruction doesn't declare, and
  every option a `RUN` or `START` doesn't have is declared by the runner
  that runs its command, and every `EDIT`'s options are one [editor](glossary.md#editor)'s, with
  a target or that editor's default
  ([Scope](wrapp/blocks-and-scope.md#scope));
- every `STAGE` is at the top level, no `REGISTER` or `USE` is inside an
  `IF`, a loop or a `TRY`, a `FROM` given a value gives a path, every block
  is closed, and no `ELSE IF` follows a `TRY` (an `IF` is written inside its
  `ELSE`);
- every module's name is one it may have, and no two of a file's are the same;
  every `USE` gives the module's params, and nothing it doesn't declare;
  and no two `USE`s of one module give it different values, where they're
  written out ([modules/overview.md § "Its params"](modules/overview.md#its-params));
- every store and `LOCK` shared by `key`, and every store a `RETURN STORE`
  returns, gives `--key`; every key written out is ASCII letters, digits,
  `.`, `-` and `_`, not starting with `.`; no session store is shared by
  `key`, and no store shared by `key` has a lock shared by `app-bundle-id`;
  and two declarations of one store, in one build, declare it the same way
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
  path, a command a runner takes, an `EDIT` of a registered [editor](glossary.md#editor), a mount of a [mount type](glossary.md#mount-type)) is one it accepts, a mount's settings and a registered [watchable](glossary.md#watchable)'s watcher's arguments first checked against its signature (clarified 2026-12-11): `lint` asks each, in stages it
  can't plan and `IF` branches a [plan](glossary.md#plan) wouldn't take too, with what only a
  plan knows marked unknown. A use the [handler](glossary.md#handler) can't check without planning
  is listed as unchecked, and doesn't fail it
  ([extensions/extension-protocol.md § "The `lint` phase"](extensions/extension-protocol.md#the-lint-phase));
- where it plans, every executable handler's [steps](glossary.md#step), needs, calls and
  downloads pass the checks the same written out would, and what it needs is
  allowed ([extensions/extension-protocol.md § "What it needs"](extensions/extension-protocol.md#what-it-needs));
- every program a step uses (a `RUN`'s first word or `--uses`, an
  executable handler's interpreter or `fs-access` program) is found, an `xcrun` stub's with
  a developer folder, and named bare ([isolation.md § "Programs a step uses"](isolation.md#programs-a-step-uses)),
  and a script's interpreter when it's known before the build
  ([building/layers.md § "A script's interpreter"](building/layers.md#a-scripts-interpreter));
- nothing is used where it can't be, as each context allows
  ([execution-model.md § "What may be computed when"](execution-model.md#what-may-be-computed-when)):
  a `LAUNCH` block reaches nothing
  build-only, and a build nothing launch-only, written there, in a custom
  instruction's block used there, or among an executable handler's steps or
  declared calls; `REPEAT`, `WHILE`, `BREAK` and `TRY` are only where values
  are [known when reached](glossary.md#known-when-reached) (a [launch](glossary.md#launch)), and a `FOR`'s list is known where it's
  reached; a launch mounts nothing of wrappa's own mount types, and
  `EDIT`s no file known when planned (in the app, or the Mac's), and `${store.…}` is read only in
  a `LAUNCH` block;
- states and signals are used as
  [wrapp/states-and-signals.md](wrapp/states-and-signals.md) allows:
  an `ON` in a stage or at the top level holds only `TRIGGER`s, and `IF`s
  around them; every `--monitor-process` names a signal with parameters
  (one with none is always [armed](glossary.md#armed)), and every `--monitor-process`,
  `--ready-when`, `--fail-when` and `--done-when` a signal whose parameters,
  if it has any, take a [process](glossary.md#process); `TRIGGER` names only a signal whose
  [watcher](glossary.md#watcher) is `MANUAL TRIGGER`, and a `MANUAL TRIGGER` signal has no
  `PARAM`s, as nothing would arm it; no signal with no parameters declared
  at the top level has a watcher that reads the [tree](glossary.md#tree) (a `FILE` path),
  whether or not a target is given; a [trigger](glossary.md#trigger)'s data is read only in an
  `ON` listening to its signal, and each field read is one its watcher
  gives; no watcher's data is left unreadable (an `ON LOG … MATCHES` with
  named groups); every `STOP`, `WAIT` and
  `UNMOUNT` names a process or mount alive there, once, and no process is
  started twice; no signal is armed while it's already armed, where the plan
  shows it, the error naming both causes
  ([wrapp/states-and-signals.md § "Arming a signal"](wrapp/states-and-signals.md#arming-a-signal));
  no launch names a process the build started; where it plans, no two mounts in
  place at once write one path (`mounts-collide`); and no signal and state
  share a name;
- the file given, and each a `USE` imports, is a file, not a folder
  (`not-a-file`), as `plan` and `build` require too;
- the target (the top level, without `--target`) has something to build, and
  plans, for either kind of Mac, with the inputs `lint` is given,
  and reaches a `LAUNCH` or has an `APP --executable`, never both, so a
  problem only a plan shows fails the check, not a build. Without the inputs a target reads, it's checked but not planned.

Warnings (a file given or imported whose name doesn't end in `.wap`, which
`lint` alone warns about, as `plan` and `build` read any file; a name in upper case, an `INPUT`, `PARAM`, `CONST` or `STATE` nothing reads,
an input given with `--input` that the target never reads,
a line ending in a `\` that's part of a word,
a `-` between two names without a space on each side, which is part of a
name rather than subtraction,
a lower-case `as` ending a `START`'s raw command (`START say Save as draft`
runs `say Save` as a process named `draft`), in case quotes were meant
(`START say Save "as" draft`): as `fmt` writes it `AS`, it's seen only in a
file `fmt` hasn't formatted
([wrapp/syntax.md § "A raw command"](wrapp/syntax.md#a-raw-command)),
a store shared by `app-bundle-id`, other than a session store, with no
`--key` (renaming it would leave its data behind), a store's or `LOCK`'s
key shared by `key` with no `.`, two declarations of one store from different files unless both
give `--key`, a file importing one module under two names,
a module's top-level steps, which never run when it's imported, a process
or mount still alive at its stage's end (at its `START` or `MOUNT`), a `RUN --mount` while a process is
alive, an `ON` in a launch that reads a
state above the `ON` that sets it, for the same signal,
and an executable handler's own warnings) are shown as well, with the uses no handler could check
without planning, and those of a code instruction whose program gave no
[signature](glossary.md#signature)
([extensions/executable-handlers.md § "Its signature"](extensions/executable-handlers.md#its-signature));
they don't stop a build.

### Check ids

Each problem carries the id of the check that found it, for a tool or a
test to match on rather than its message, which may change. An id is
kebab-case, as `WrappaError`'s codes are
([swift-api.md § "Failing"](swift-api.md#failing)), and is stable once a
release has it. Planning reports problems with the same ids, as a plan
fails for the same reasons `lint` does. Ids are added here as the checks
above are implemented:

| Id | The problem |
| --- | --- |
| `unknown-instruction` | a keyword that isn't an instruction in scope |
| `unknown-option` | an option the instruction doesn't take; for a `RUN` or `START`, one neither it nor the command runner that runs its command takes, naming the runner, or one given to a command no runner runs itself ([extensions/extension-points.md § "Its options"](extensions/extension-points.md#its-options)); a mount's setting its mount type's signature doesn't have; an option on a registered watcher other than `ON`'s own ([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](extensions/extension-points.md#register-mount-type), [§ "REGISTER WATCHABLE"](extensions/extension-points.md#register-watchable); clarified 2026-12-11) |
| `missing-option` | an option the instruction needs, not given; or a block `REGISTER UNPACKER` with neither `--extension` nor `--magic` ([extensions/extension-points.md § "REGISTER UNPACKER"](extensions/extension-points.md#register-unpacker)), or a block `REGISTER COMMAND-RUNNER` without `--match` ([extensions/extension-points.md § "Its forms"](extensions/extension-points.md#its-forms)) |
| `repeated-option` | an option given twice that may be given once |
| `wrong-argument-count` | too few or too many arguments |
| `wrong-kind` | a value that isn't of its slot's kind: a condition that isn't `true` or `false`, a `FOR`'s list that isn't a list, a `PARAM` given a value of another kind (or a handle of another kind, a handle's with a `--default`, or a lock, stage or mount read as `${param.<name>}`), a `RETURN` of another kind of handle than its `--kind` or its other branches', a mount in a launch that isn't one (no `type=`, or a type that's no mount type), a launch's watched `store://` path whose `..` leaves its store's folder; a `REGISTER UNPACKER --magic` that isn't hex or a `--separator` that isn't one character; a path a registered scheme resolves to a download where a path in the app is taken, or a declarative scheme's plain path where something is read from, or a path in the app that leaves it; a code instruction's declared download or bind source only a block scheme downloads ([extensions/extension-points.md § "Resolving"](extensions/extension-points.md#resolving)) |
| `unclosed-body` | a body left open at the end of the file, naming the line that opened it |
| `unexpected-end` | an `END`, or a closing line, with no body open that it closes |
| `unclosed-quote` | a quote with no closing quote on its line |
| `unclosed-bracket` | a `[`, `{` or `${` with no matching close |
| `bad-dollar` | a `$` followed by neither `{` nor `$`, outside a raw command |
| `words-after-end` | anything after `END` on its line but a comment |
| `unexpected-as` | an `AS <name>` on a line whose instruction makes nothing to name |
| `file-missing` | a file the `.wap` file names, or the `.wap` file itself, isn't there |
| `not-a-file` | a folder given where one file is taken: as the `.wap` file to check, plan or build, or as the module a `USE` imports ([modules/overview.md § "Importing"](modules/overview.md#importing)) |
| `not-a-wap-file` | a warning, from `lint` alone: the file given, or one a `USE` imports, has a name not ending in `.wap` (at the `USE`'s line for an import, as its path is written) |
| `refused` | a code instruction refused its use, with its own message; or an executable handler answered a request with an `error`, shown with the last lines it wrote ([extensions/extension-protocol.md § "Requests and responses"](extensions/extension-protocol.md#requests-and-responses)) |
| `handler-failed` | an executable handler that didn't answer as the protocol says: no `hello`, or one choosing a version wrappa didn't offer, a request not answered within its time limit, a message wrappa doesn't understand or at the wrong time, or exiting with a request unanswered, shown with the last lines it wrote ([extensions/extension-protocol.md § "Processes"](extensions/extension-protocol.md#processes)) |
| `handler-unusable` | a registered handler wrappa can't run: not an executable file, a folder that's neither a program nor an artifact bundle (a Swift package's, which wrappa doesn't compile), or an artifact bundle without exactly one artifact, of type `executable`, with a variant for the Mac, or a pinned one with a symlink leading out of it ([extensions/executable-handlers.md § "Registering one"](extensions/executable-handlers.md#registering-one)) |
| `handler-warning` | a warning a code instruction's handler gave about its use when `lint` or `plan` asked, shown at the use's line, not failing it ([extensions/extension-protocol.md § "The `lint` phase"](extensions/extension-protocol.md#the-lint-phase); in `plan`, clarified 2026-12-12) |
| `not-one-process-step` | a code instruction's use run as a process (`--monitor-process`), or a `START`'s or process-taking `RUN`'s command a runner runs itself, whose handler didn't answer with exactly one execute step, marked as the process; or such a command a block runner takes, as only a program says which program it started ([extensions/executable-handlers.md § "As a process"](extensions/executable-handlers.md#as-a-process)) |
| `unlisted-downloads-at-launch` | a code instruction's execute step in a launch that declared `unlisted-downloads`, which only a build may ([extensions/extension-protocol.md § "What it needs"](extensions/extension-protocol.md#what-it-needs)) |
| `signal-schemas-differ` | two uses of code instructions declaring one signal with different schemas ([wrapp/states-and-signals.md § "A code instruction's signals"](wrapp/states-and-signals.md#a-code-instructions-signals)) |
| `escaped-value` | a `${…}` straight after a `\` in a raw command, which the shell would read together |
| `words-after-closing` | an `=`, `AS` or command on a closing line (`ELSE`, `ELSE IF`, `UNTIL`) |
| `missing-until` | a `REPEAT` closed by `END`: it closes only with `UNTIL <condition>` |
| `value-in-unsupported-quoting` | a `${…}` in a raw command inside `$'…'`, `$"…"` or backticks, where nothing says how to quote it |
| `value-in-comment` | a `${…}` in a raw command's shell comment, which a line break in the value would end |
| `wrong-context` | an instruction used where its context doesn't take it, naming the contexts that do: a `FIELD` in a stage, a `PARAM` that isn't first, a `STAGE` inside another block, a `REGISTER` or `USE` inside an `IF` or a loop, a `REGISTER TOOL` anywhere but a file's top level ([extensions/extension-points.md § "REGISTER TOOL"](extensions/extension-points.md#register-tool)), a launch-only block in a build, a `LAUNCH` block in a launch, a declaration in a `FOR`, `REPEAT` or `WHILE` body, a `BREAK` outside a loop, an instruction a launch doesn't take reached through a custom instruction used in one, naming the chain (`LAUNCH › SETUP › ADD`) |
| `unexpected-assignment` | an ` = <expression>` on a line whose instruction takes none (`APP --name=Drift = 1`) |
| `missing-assignment` | no ` = <expression>` on a line whose instruction needs one (`CONST`, `SET`) |
| `missing-watcher` | a `SIGNAL` block with no `ON` line naming its watcher |
| `manual-trigger-with-params` | a `MANUAL TRIGGER` signal with `PARAM`s, which nothing would arm |
| `too-deep` | blocks nested more than 64 deep, modules importing each other more than 64 deep, an expression or a value given nesting more than 64 deep, or an expression joining more than 1000 operators, which wrappa doesn't read |
| `bad-pattern` | a `--pattern` that isn't a regular expression, as ICU reads one ([wrapp/types.md § "Kinds"](wrapp/types.md#kinds)), or a `REGISTER PATH-SCHEME`'s or `REGISTER COMMAND-RUNNER`'s `--match` or `--short` that isn't one |
| `bad-capture` | a `REGISTER PATH-SCHEME --to` or `REGISTER COMMAND-RUNNER --to` whose `$1` to `$9` names a group its `--match` doesn't have ([extensions/extension-points.md § "Resolving"](extensions/extension-points.md#resolving)) |
| `reserved-name` | a `REGISTER PATH-SCHEME` of `stage` or `store`, wrappa's own schemes, which no registration replaces ([extensions/extension-points.md § "The `stage` and `store` schemes"](extensions/extension-points.md#the-stage-and-store-schemes)), or a custom instruction named `PARAM`, `RETURN` or a closing word (`END`, `ELSE`, `ELSE IF`, `UNTIL`) ([wrapp/blocks-and-scope.md § "Contexts"](wrapp/blocks-and-scope.md#contexts)) |
| `reserved-option` | a command runner's `PARAM … --option` named as one of `RUN`'s or `START`'s own options (`--network`, `--uses`, `--mount`, …), which no runner can declare, or a mount type whose signature declares `type` or `rebuild-on-contents-change`, wrappa's own settings ([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](extensions/extension-points.md#register-mount-type); clarified 2026-12-11), or a tool whose signature declares `format`, `help` or `allow-path`, `wrappa module`'s own ([§ "wrappa module"](#wrappa-module); clarified 2026-12-11) ([extensions/extension-points.md § "Its options"](extensions/extension-points.md#its-options)) |
| `scheme-no-match` | a path in a registered scheme its `--match` doesn't match, or that its program answers isn't its own, written in full, so no other scheme can take it ([extensions/extension-points.md § "Resolving"](extensions/extension-points.md#resolving)) |
| `handler-cycle` | a chain of path schemes that comes back to a path it has already seen, naming the chain, or that goes through more than 64 paths without ending (a program answering a new path each time) ([extensions/extension-points.md § "Resolving"](extensions/extension-points.md#resolving)); or a chain of command runners' rewrites that does the same with commands, or a block runner whose steps run a command it runs itself ([extensions/extension-points.md § "REGISTER COMMAND-RUNNER"](extensions/extension-points.md#register-command-runner)) |
| `number-too-large` | a whole number of ±2^53 or beyond, which a value can't keep exactly ([wrapp/types.md § "Values"](wrapp/types.md#values)) |
| `bad-name` | a name a `STAGE`, `REGISTER INSTRUCTION` or `USE … AS` defines that breaks its rule: an ASCII letter, then ASCII letters, digits and the punctuation the rule lists, and a module's never `app` ([wrapp/syntax.md § "Names' rules"](wrapp/syntax.md#names-rules)); a `REGISTER KIND` name that breaks an instruction's rule, or is one of wrappa's own kinds (`text`, `process`, …) ([wrapp/types.md § "REGISTER KIND"](wrapp/types.md#register-kind), clarified 2026-12-11); or a `REGISTER PATH-SCHEME` name under two characters, which a drive letter (`C:`) would be read as |
| `name-of-another-context` | a warning: a custom instruction named like an instruction of a context it isn't used in (a custom `TRY`, used in a stage), which that context's own instruction comes before ([wrapp/blocks-and-scope.md § "Contexts"](wrapp/blocks-and-scope.md#contexts)) |
| `uppercase-name` | a warning: a stage's name written all in upper case, as an instruction is ([wrapp/syntax.md § "Names' rules"](wrapp/syntax.md#names-rules)) |
| `stage-cycle` | a stage that builds on or adds from itself, directly or through others, reported once, at the first `STAGE` of the cycle in the file ([wrapp/blocks-and-scope.md § "Inherited scope"](wrapp/blocks-and-scope.md#inherited-scope)) |
| `nothing-to-build` | a file with no top-level steps built without a `--target` ([wrapp/blocks-and-scope.md § "The top level"](wrapp/blocks-and-scope.md#the-top-level)) |
| `unknown-target` | a `--target` that names no stage, of the file or, through its name, of a module it imports |
| `unknown-module` | a `USE` of a bare name that isn't a core module this wrappa has, saying a file is written `./…`, or of one the program using wrappa doesn't include, saying so (clarified 2026-12-11) ([modules/overview.md § "Importing"](modules/overview.md#importing)); likewise `wrappa module`'s `<module>` |
| `module-cycle` | a module that imports itself, directly or through others, at the `USE` that closes the cycle |
| `module-name-needed` | a module imported without `AS` whose file's name makes no module name (`app.wap`, `2d.wap`) ([modules/overview.md § "Its name"](modules/overview.md#its-name)) |
| `input-in-module` | an `INPUT` in a module, which is given values as params instead |
| `module-values-differ` | two `USE`s of one module giving it different values: in `lint` where they're written out, in a plan where they're worked out, at the second ([modules/overview.md § "Its params"](modules/overview.md#its-params)) |
| `module-under-two-names` | a warning: a file importing one module under two names |
| `module-top-level-step` | a warning: a step at a module's top level, which never runs when it's imported |
| `checksum-mismatch` | a module whose file doesn't match its `USE --checksum`, or a handler whose file doesn't match its `REGISTER --checksum` |
| `equals-without-spaces` | a word with an `=` in it where an `=` alone was likely meant (`STATE foo={bar: 4}`) |
| `backslash-ends-word` | a warning: a line ending in a `\` that's part of a word, in case a continuation was meant |
| `lowercase-as` | a warning: a lower-case `as` ending a `START`'s raw command, in case quotes were meant |
| `bad-expression` | an expression that doesn't parse: an operand or operator out of place, a bracket not closed, `=` where `==` was meant, a key given twice ([wrapp/value-expressions.md § "Expressions"](wrapp/value-expressions.md#expressions)) |
| `escaped-quote` | a `\"` in an expression's quoted text, where a quote is `""` ([wrapp/syntax.md § "After `=`"](wrapp/syntax.md#after-)) |
| `undeclared-name` | a value read (`${…}`, or a name in an expression) that names nothing declared above it, or a `SET` of something that isn't a state; a `${handler.…}` outside a `REGISTER` block, or of a field its extension point doesn't give; or a path whose scheme no registration names ([wrapp/paths.md § "Paths with a scheme"](wrapp/paths.md#paths-with-a-scheme)) |
| `declared-twice` | a name declared where it's declared already ([wrapp/blocks-and-scope.md § "Inherited scope"](wrapp/blocks-and-scope.md#inherited-scope)) |
| `declared-in-branch-not-taken` | a value read that's declared only in an `IF` branch the build doesn't take, so has no value ([wrapp/blocks-and-scope.md § "In an `IF`"](wrapp/blocks-and-scope.md#in-an-if)) |
| `recursive-instruction` | a custom instruction whose body uses itself, directly or through others: one error for a cycle, at the first `REGISTER INSTRUCTION` of it in its file, naming the chain; or, for a cycle through a code instruction's steps, found as it's planned, at the use that closes it ([execution-model.md § "What may be computed when"](execution-model.md#what-may-be-computed-when)) |
| `not-written-out` | a `REGISTER INSTRUCTION <name> <path>` whose name or path is worked out from a value (`${…}`), not written out, as its signature is asked before the `.wap` file runs ([extensions/executable-handlers.md § "Registering one"](extensions/executable-handlers.md#registering-one)); a `USE` whose module's path is, as a module is read before the `.wap` file runs ([modules/overview.md § "Importing"](modules/overview.md#importing); clarified 2026-12-11) |
| `return-not-last` | a `RETURN` that isn't the last statement of its body, or of a branch of a final `IF` ([wrapp/instructions.md § "RETURN"](wrapp/instructions.md#return)) |
| `missing-return` | a final `IF` that returns a handle in some branches but not every one, or has no `ELSE`, so some path returns none |
| `ambiguous-return` | a `RETURN <name>` whose body declares the name as more than one kind of handle (`STATE server` and `START … AS server`), with no `--kind` saying which ([wrapp/instructions.md § "RETURN"](wrapp/instructions.md#return)) |
| `too-many-steps` | a plan holding more than 50,000 statements, as custom instructions using each other many times over expand to, or more than 50,000 triggers that follow the run order, as an `ON` triggering a signal it hears makes, which wrappa doesn't plan (more than 50,000 from one moment as a build runs fail the build instead, as `step-failed`: [wrapp/states-and-signals.md § "Signals"](wrapp/states-and-signals.md#signals)) |
| `wrong-operand` | an operator given operands it doesn't take (`1 + "a"`), or a key read from a value that has none: nothing is converted |
| `divide-by-zero` | a `/` or `%` by zero |
| `missing-key` | a key an object doesn't have, or a position past a list's end |
| `value-not-text` | a list or object read into text: a word with `${…}` and anything else in it, a quoted text, a `LAUNCH`'s argument |
| `value-not-quotable` | a list inside the shell's quotes, or an object anywhere, read into a raw command ([wrapp/syntax.md § "A raw command"](wrapp/syntax.md#a-raw-command)) |
| `kind-needed` | a `STATE` or `CONST` whose kind its value can't say (`null`, an empty list, items of differing kinds) given no `--kind`, or a `STATE` with neither ([wrapp/types.md § "A state's or constant's kind"](wrapp/types.md#a-states-or-constants-kind)) |
| `unknown-kind` | a `--kind` or `--of` naming no kind |
| `state-not-set` | a state read before anything has set it |
| `missing-input` | an input the target reads that nothing gives a value: no `--input`, no default ([wrapp/input.md § "Giving one"](wrapp/input.md#giving-one)) |
| `undeclared-input` | an input given that the `.wap` file declares nowhere |
| `unread-input` | a warning: an input given that the target never reads |
| `unused-declaration` | a warning: an `INPUT`, `CONST` or `STATE` nothing in the file reads |
| `dash-between-names` | a warning: a `-` between two names without a space on each side, which is part of a name rather than subtraction (`state.total-state.done`) |
| `any-path-allowed` | a warning: `--allow-path=*` allows any path, so paths outside the app aren't checked |
| `path-not-allowed` | a path outside the app the build may not read ([isolation.md § "Paths outside the app"](isolation.md#paths-outside-the-app)) |
| `no-app-id` | an app with no id: neither the caller's nor `APP --default-id` |
| `no-launch` | a target that reaches no `LAUNCH` and has no `APP --executable` |
| `two-editors` | an `EDIT` with options of two editors (`--ini` and `--plist`), which uses one ([wrapp/instructions.md § "EDIT"](wrapp/instructions.md#edit)) |
| `create-with-glob` | an `EDIT --create` whose `--ini` target is a glob, with no one file to make |
| `request-not-allowed` | a URL wrappa would request (an `ADD` of one, or one a code instruction's execute step needs) that no checksum pins and nothing allows: no allowed request, and not beneath an input's URL ([isolation.md § "Requests wrappa makes"](isolation.md#requests-wrappa-makes)) |
| `any-request-allowed` | a warning: `--allow-net-req=*` allows any request, so requests aren't checked |
| `mirror-without-checksum` | an `ADD --mirror` on an `ADD` with no `--checksum`, which is what makes another URL safe ([wrapp/instructions.md § "ADD"](wrapp/instructions.md#add)) |
| `mirror-not-a-download` | an `ADD --mirror` whose source isn't a download |
| `download-needs-a-name` | an `ADD` of a URL whose path ends in `/`, so names no file, to a destination that ends in `/` too |
| `unpack-not-a-file` | an `ADD --unpack` whose source is a folder: only a file is unpacked |
| `rebuild-without-store` | `rebuild-on-contents-change=false` on an `ADD` whose source isn't in a store, or a mount whose source isn't a store (a `bind` of anything but a `store://` path, a `fetch`) ([wrapp/stores.md § "Stores"](wrapp/stores.md#stores)) |
| `accept-license-without-unpack` | an `ADD --accept-license` with no `--unpack`: only a disk image being unpacked has a licence agreement to accept ([wrapp/instructions.md § "ADD"](wrapp/instructions.md#add)) |
| `program-not-found` | a program a step uses (a `RUN`'s or `START`'s first word or `--uses`, or a script's interpreter) that isn't found: a bare name on no folder of the search path, or a path that isn't a program ([isolation.md § "How one is resolved"](isolation.md#how-one-is-resolved)) |
| `needs-command-line-tools` | a program that's one of Apple's `xcrun` stubs (`/usr/bin/git`), on a Mac with no developer folder, or one without that program |
| `developer-tool-by-path` | one of Apple's `xcrun` stubs named by its path (`RUN /usr/bin/git …`, `#!/usr/bin/python3`), which can't run in a step's sandbox: named bare, the developer folder's program runs in its place ([isolation.md § "How one is resolved"](isolation.md#how-one-is-resolved)) |
| `not-alive` | a `STOP` or `WAIT` of a process that isn't alive there, or an `UNMOUNT` of a mount that isn't in place there: never started or mounted, or already ended ([wrapp/processes-and-mounts.md § "Known when planning"](wrapp/processes-and-mounts.md#known-when-planning)) |
| `started-twice` | a `START … AS <name>` of a name a process was started with already, in the stage or in what it inherits, even one since ended ([wrapp/instructions.md § "START"](wrapp/instructions.md#start)) |
| `alive-at-stage-end` | a warning: a named process still alive, or a named mount still in place, at its stage's end, where wrappa stops or removes it, at its `START` or `MOUNT` ([wrapp/processes-and-mounts.md § "What ends them"](wrapp/processes-and-mounts.md#what-ends-them)) |
| `run-mount-while-alive` | a warning: a `RUN --mount` while a process is alive, which can reach a `bind` or `fetch` mount while it's in place ([wrapp/instructions.md § "RUN"](wrapp/instructions.md#run)) |
| `kept-store-in-build` | a build step reaching a kept store: a mount of one, or its `store://` path, or a code instruction's execute step needing one (`mounts`, `stores`) ([wrapp/stores.md § "Stores"](wrapp/stores.md#stores)) |
| `store-key-needed` | a store or `LOCK` shared by key with no `--key`, or a `RETURN STORE` or `RETURN LOCK` with none ([wrapp/stores.md § "Stores"](wrapp/stores.md#stores)) |
| `bad-store-key` | a store key that isn't ASCII letters, digits, `.`, `-` and `_`, or starts with `.`: written out, or worked out from an input or param |
| `session-shared-by-key` | a session store shared by key ([wrapp/instructions.md § "STORE"](wrapp/instructions.md#store)) |
| `lock-shared-differently` | a store shared by `key` whose `--exclusive=<lock>` names a `LOCK` shared by `app-bundle-id` ([wrapp/stores.md § "How a lock is held"](wrapp/stores.md#how-a-lock-is-held)) |
| `store-declared-differently` | two declarations of one store (the same retention, sharing and key) with different locks, naming both |
| `store-in-two-files` | a warning: two declarations of one store from different files, unless both give `--key` |
| `store-no-key` | a warning: a store shared by `app-bundle-id`, other than a session store, with no `--key`, naming the key it falls back to |
| `store-key-no-dot` | a warning: a key shared by key with no `.` in it |
| `app-store-needs-executable` | an `APP --store` on an `APP` that gives no `--executable` ([wrapp/instructions.md § "APP"](wrapp/instructions.md#app)) |
| `app-store-session` | an `APP --store` naming a session store |
| `launch-and-executable` | a target that reaches a `LAUNCH` and has an `APP --executable`: nothing would run its launch |
| `manual-trigger-only` | a `TRIGGER` naming a signal whose watcher isn't `MANUAL TRIGGER` ([wrapp/instructions.md § "TRIGGER"](wrapp/instructions.md#trigger)) |
| `not-a-process-signal` | a `--monitor-process`, `--ready-when`, `--fail-when` or `--done-when` given a signal whose parameters don't take the one process it gives (a first of kind `process`, and any after it with defaults), or a `--monitor-process` given a signal with no parameters, which is armed already ([wrapp/states-and-signals.md § "Arming a signal"](wrapp/states-and-signals.md#arming-a-signal)) |
| `armed-twice` | a signal armed where it's armed already, naming both causes |
| `signal-data-outside-on` | a trigger's data (`${signal.<name>.<field>}`) read anywhere but an `ON` listening to that signal ([wrapp/states-and-signals.md § "A trigger's data"](wrapp/states-and-signals.md#a-triggers-data)) |
| `unknown-field` | a `${signal.<name>.<field>}` of a field the signal's data doesn't have |
| `unreadable-watcher-data` | an `ON` with its watcher written in place whose watcher finds data (`LOG … MATCHES` with named groups), which can't be read: a `SIGNAL` can |
| `top-level-watcher-reads-tree` | a signal with no parameters declared at the top level, or a top-level `ON` with its watcher written in place, whose watcher reads the tree (a `FILE` path in it), whether or not a target is given ([wrapp/states-and-signals.md § "Declaring a signal"](wrapp/states-and-signals.md#declaring-a-signal)) |
| `signal-and-state-share-name` | a signal and a state named alike where both can be named |
| `known-when-reached` | a value known only when reached (a started process's `${process.…}`) where its slot takes one known when planned: a build's step, or its `SET`, or a kind's option, even in a launch ([wrapp/types.md § "Kinds"](wrapp/types.md#kinds)), or a one-program `LAUNCH`'s program, or an argument of it reading anything known when reached but `${platform.…}`, or a launch's `store://` path whose store's name is read from a value (`store://${state.s}/x`, [wrapp/paths.md § "`store://`"](wrapp/paths.md#store)), or a step or call a code instruction's use in a launch answered with that holds an unknown ([extensions/extension-protocol.md § "At launch"](extensions/extension-protocol.md#at-launch)), or a declarative command runner's `--match` that reaches into such a value in a launch's command ([extensions/extension-points.md § "Its forms"](extensions/extension-points.md#its-forms)) ([execution-model.md § "When a value is known"](execution-model.md#when-a-value-is-known), [wrapp/states-and-signals.md § "Known when planning"](wrapp/states-and-signals.md#known-when-planning)) |
| `mount-type-not-at-launch` | a mount of one of wrappa's own types (`store`, `bind`, `fetch`) in a launch, by `MOUNT`, `RUN --mount` or a code instruction's execute step's `mounts` need, each of which places something in the signed app ([wrapp/instructions.md § "The block form"](wrapp/instructions.md#the-block-form)) |
| `mounts-collide` | two mounts in place at once of which one writes a path the other writes, or one inside it: a mount type's `writes`, wrappa's own mounts' targets, at the line placing the second ([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](extensions/extension-points.md#register-mount-type)) |
| `launch-writes-app` | an `EDIT` in a launch of a path in the app, which is never written to once built ([wrapp/instructions.md § "EDIT"](wrapp/instructions.md#edit)), or a mount in a launch whose type's `target` setting is a path in the app by its kind ([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](extensions/extension-points.md#register-mount-type)) |
| `launch-edit-outside-stores` | an `EDIT` in a launch of an absolute path on the Mac, which can't be in one of the launch's stores, or of a `store://` path whose `..` leaves its store's folder |
| `wine-not-installed` | a Wine step (a `RUN` or `START` the wine module's runner takes, a `WINE::PREFIX`) with no `WINE::INSTALL` before it to lay Wine in, or a `WINE::INSTALL --version` the module's table doesn't have ([modules/wine.md § "Versions and their features"](modules/wine.md#versions-and-their-features); clarified 2026-12-11) |
| `feature-missing` | a step that needs a Wine feature the version `WINE::INSTALL` laid in lacks, naming it: an `EDIT --registry` of a Mac driver's `ColorDepth` without `color-depth`, among others ([modules/wine.md § "Versions and their features"](modules/wine.md#versions-and-their-features); clarified 2026-12-11, and 2026-12-12) |
| `prefix-not-created` | `WINE::PREFIX --pack` or `--delete` of a prefix that isn't `created`, `--unpack` of one that isn't `packed`, `--create` of one that is; a Wine `RUN` or `START` while the prefix isn't `created` (none made, deleted, or packed); or a Windows path into the prefix (`C:\…`) once it's packed, naming the line that packed it or the build's end. A path into `C:\` with no prefix (`none`) resolves into the tree as ever ([modules/wine.md § "The prefix"](modules/wine.md#the-prefix), [§ "Running programs"](modules/wine.md#running-programs), [§ "Windows paths"](modules/wine.md#windows-paths); clarified 2026-12-11, and 2026-12-12) |
| `wine-alive` | `WINE::PREFIX --delete`, `--pack` or `--unpack`, `WINE::DRIVE`, or a `wine::drive` or `wine::registry` mount, while a Wine process is alive, naming its `START` ([modules/wine.md § "The prefix"](modules/wine.md#the-prefix), [§ "Drives"](modules/wine.md#drives), [§ "Registry layers"](modules/wine.md#registry-layers); clarified 2026-12-11, and 2026-12-12) |
| `rosetta-helper-missing` | a `ROSETTA::REQUIRE` in a launch whose app has no Rosetta helper, as no `ROSETTA::REQUIRE` in its build comes before it ([modules/rosetta.md § "ROSETTA::REQUIRE"](modules/rosetta.md#rosettarequire); clarified 2026-12-11) |
| `signature-unknown` | a note from `fmt`, not a problem: a line whose instruction's signature it couldn't learn, which keeps the indentation and spacing it's written with ([§ "The style"](#the-style); clarified 2026-12-12) |
| `not-yet-supported` | something the spec has that this version of wrappa doesn't do yet; only while the first version is being written |

## wrappa plan

```text
wrappa plan <file> [--target <stage>] [--input <name>=<value>]… [--allow-path <path>]… [--allow-net-req <url>]… [--format plain|json]
```

Prints what building a stage would run, each step with where it was written,
and the disk space it needs at least
([building/planning.md](building/planning.md)).

| Option | Meaning |
| --- | --- |
| `--target <stage>` | The stage to build. Without it, the file's top-level steps are built, and a file with none fails ([The top level](wrapp/blocks-and-scope.md#the-top-level)) |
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
| `--app-id <id>` | The app's id, over the `.wap` file's `APP --default-id` ([wrapp/instructions.md § "APP"](wrapp/instructions.md#app)) |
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
| `plain` | Each of the build's [events](glossary.md#event) a line, as it happens, the steps' output included: a step starts as Docker names one (`#5 [game 3/7] RUN ./install.sh`), each line it writes follows as `#5 \| <the line>`, and it ends as `#5 ran 3.2s` (or `restored`, `failed`, `cancelled`). A statement worked out while planning is one line, with what it decided or came to (`#- [game -/7] IF ${input.edition} == "standard"  taken`). A warning is written as `lint` writes one (`app.wap:3: warning: …`). Its signals' triggers are printed too, with their data. |
| `tty` | A view redrawn in place: each statement running, with its time so far and the last lines it wrote, and a download's progress or a wait for a store's lock beneath it. A statement that ends leaves the view as a line with its outcome and time, and a warning is printed above the view as it comes. When the build ends, the view gives way to a line saying where the app was put and how long it took. |
| `quiet` | Nothing as it builds but warnings; when it succeeds, the app's path on stdout, a line of its own. |
| `none` | Nothing. |
| `json` | The events and the signals' triggers with their data (not its states' changes), one JSON object a line, each with its `kind` ([wrapp/states-and-signals.md § "The builder's events"](wrapp/states-and-signals.md#the-builders-events)). |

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
([wrapp/states-and-signals.md § "The builder's events"](wrapp/states-and-signals.md#the-builders-events)):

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
that signal's number, saying that processes the build started may still be
running and that its mounts, locks and session folders may be left behind.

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
  an app to share. Notarising it is left to whoever shares it.
- **Either way, with the entitlements the `.wap` file's `APP`s add up to**
  (`APP --entitlement`), and none it doesn't name
  ([wrapp/instructions.md § "APP"](wrapp/instructions.md#app)).
  They're the app's own programs': the app, its executable, and what's in
  its tree. A library is given none, as codesign puts entitlements in a
  program only: what a library loads with is its program's. A bundle wrappa adds itself, such as the
  [rosetta module](modules/rosetta.md)'s helper (one whose bundle
  identifier starts `cafe.cals.wrappa.`), is signed with none, and what's
  in it too, as it's no part of what the `.wap` file asked for; with
  `--sign`, still with the hardened runtime (clarified 2026-12-11).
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
  image `hdiutil` makes, such as a Wine prefix's, has Finder information
  (clarified 2026-12-12).
- **Everything executable in it is signed, from the inside out**: each
  program and library in the tree, each executable handler copied in
  ([extensions/executable-handlers.md § "In a launch"](extensions/executable-handlers.md#in-a-launch)),
  the app's executable (wrappa's launcher, or `APP --executable`'s), and
  then the app, which seals the tree, `launch.json` and
  `Info.plist`. A file in the tree that's already signed is signed again
  with the app's identity, but in an ad hoc build, one whose signature
  still matches its contents is left as it is when it already has what it
  would be given: a program signed ad hoc with exactly the entitlements it
  would be given (none, when it would be given none), or a library signed
  by anyone, as a library is given none, and an ad hoc app's programs, with
  no hardened runtime, load a library whoever signed it (Wine's, signed
  with wine-mac-builds' Developer ID). Signing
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
  a custom one's included where it's used, but its name in lower case where
  `REGISTER INSTRUCTION` defines it; `AS` and the operators (`AND`, `OR`,
  `NOT`, `IN`, `HAS`) in upper case too, inside a `${…}` as anywhere, and
  `true`, `false` and `null` as JSON writes them
  ([wrapp/syntax.md § "Case"](wrapp/syntax.md#case)). So an `as`
  ending a `START`'s raw command is written `AS`, showing what wrappa reads:
  `START say Save as draft` becomes `START say Save AS draft`
  ([wrapp/syntax.md § "A raw command"](wrapp/syntax.md#a-raw-command)).
  An expression is wherever one is written: after `=`, the rest of an `IF`'s
  line, a `${…}` (in a raw command too) and an option's bracketed value; a
  word that isn't one keeps its case (`--name=True` may be text), and so do
  quoted text, an object's key (`{in: 1}`) and a name (`const.in`). A
  watcher's keyword is an instruction's, so it's upper case too, with the
  connecting words of wrappa's own watchables (`ON LOG … MATCHES …`);
- two spaces of indent for each block's body (`STAGE`, `REGISTER`,
  `SIGNAL`, `IF`, `ELSE`, `FOR`, `WHILE`, `REPEAT`, `TRY`, `LAYER-HINT`,
  `LAUNCH`, `ON`), whether a line opens one being read from its signature
  ([wrapp/syntax.md § "What a signature tells the parser"](wrapp/syntax.md#what-a-signature-tells-the-parser)):
  where a code instruction's program gave none, `fmt` keeps the file's
  indentation for it, and says so. Such a line (a module's instruction too,
  until modules are read) keeps its spacing as well, as its words may be a
  raw command, and only its keyword is written in upper case;
- every stage above the first top-level step, in the order they were
  written, so the top-level steps come last. Everything else at the top level
  keeps its order. As where a stage is written never changes what it does,
  this never changes what anything reads
  ([The top level](wrapp/blocks-and-scope.md#the-top-level)). A step
  here is a statement that runs a process or changes the tree (`ADD`, `RUN`, `EDIT`,
  `START`, `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`), one of a custom or module's
  instruction, which may, or an `IF`, `FOR` or `LAYER-HINT` holding one;
  the comment lines leading into the step (with no blank line between) stay
  with it, the stages going above them;
- a line continued with `\` indented four spaces past its statement, and
  a comment line between its continued lines with them. A line continuing an
  expression whose bracket is open keeps the indent it had past the line it
  continues (a tab counting as two spaces);
- one space between a line's words, an expression's included (outside quoted
  text), but within a raw command, which is the shell's and kept as written
  (but for the blanks ending it, which the shell never gets), a `${…}` and an
  option's bracketed value, and before a comment after a line;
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
[store key](glossary.md#store-key) (`com.example.drift.saves`,
`cafe.cals.wrappa.wine.prefix-data`, `com.example.platform.sign-in.alice`),
with its retention, whether it's shared by an app (which) or by key, its
size, and whether its lock is held. It finds the stores shared by an app
through the index of apps with stores, never by looking through every
app's folders ([wrapp/stores.md § "Where each lives"](wrapp/stores.md#where-each-lives)).
`--format json` prints them as one JSON document, every field always
present:

```json
{ "format": "wrappa-stores/1",
  "stores": [ { "key": "com.example.drift.saves", "retention": "keep", "shared-by": "app-bundle-id",
                "app": "com.example.drift", "size": 52428800, "path": "/Users/me/Library/Application Support/com.example.drift/stores/com.example.drift.saves",
                "lock": { "held": true, "holder": { "pid": 4182, "kind": "app", "app": "com.example.drift", "since": "…" } } } ] }
```

`--format plain`, the default, prints a line for each store: its key,
retention, whose it is, size and lock
(`com.example.drift.saves  keep  app com.example.drift  12 KB  free`).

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
wrappa module wine audit ~/Applications/Drift.app
wrappa module wine shadows ~/Applications/Drift.app --remove=4c13…
wrappa module ./modules/platform.wap --account=alice sign-out
```

- **`<module>` is named as `USE` names one**: a core module by its name
  (`wine`), any other by its path (with `./`, `../` or `/`). A bare name
  that isn't a core module this wrappa has fails as `USE` fails,
  `unknown-module`, saying a file is written `./…` when it looks like one
  (`m.wap`) (clarified 2026-12-11). A module's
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
    list or an object (clarified 2026-12-11).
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

## Deviations from Second Chance

| Deviation | Decided |
| --- | --- |
| The command is `wrappa`, and `check` is named `lint`. | Callum, at the start: `wrappa lint`, `wrappa fmt` and `wrappa build`. |
| Commands take a `.wap` file, not a bundle folder, and have no `--edition`: a `.wap` file is given by its path, never a folder, except to `fmt`, which takes many files. | Callum, 2026-11-13: wrappa knows only `.wap` files. |
| `wrappa plan` takes `--format json`, printing the plan in the form the app's launch is recorded in. | Callum, 2026-11-14. |
| A relative path on the command line is from the current directory, `--allow-path`'s included. | Callum, 2026-11-14. |
| `wrappa build` takes `--icon`, over the `.wap` file's. | Callum, 2026-11-14. |
| `wrappa build` signs the app, ad hoc unless given `--sign <identity>`, and takes `--cache all\|off`. | Callum, 2026-11-15. |
| The app is signed with the entitlements its `.wap` file names (`APP --entitlement`), adding up through `FROM`; a symlink leading out of the app fails the build where a layer could be kept, so a link a process makes and removes while it runs (a Wine session's drive links) passes, as a mount's does. | Callum, 2026-11-21: Wine needs entitlements under the hardened runtime, and a link out of the bundle was found only when signing. Links a process removes, Callum, 2026-12-04, from the wine module's plan. |
| An ad hoc build leaves a file already signed ad hoc, with the entitlements it would be given, as it is, rather than signing it again, so it keeps sharing its blocks with its clones in other apps. In Second Chance, only the app's own bundle is signed (`codesign --force --sign -`), and the files inside are left as they were. | Callum, 2026-11-22, from the wine module's plan: Wine's prepared programs and libraries are about 320 MB of each app. |
| `wrappa hash` is new: it prints the checksum `ADD --checksum` takes, a folder's included. | Callum, 2026-11-14. |
| `wrappa module <module> <tool>` is new: it runs a command a module offers (`REGISTER TOOL`), its command line parsed by the tool's signature, unsandboxed. Second Chance's `sc` has its own commands for its modules. It takes `--allow-path`, as `lint` does, for the module's handlers. | Callum, 2026-12-04, from the wine module's plan: `wrappa module wine audit` and `shadows`. `--allow-path`: the M5 run, 2026-12-10, pending Callum's look. |
| `wrappa clean layers --prune` prunes by the layer policy. | Callum, 2026-11-21. |
| `wrappa lsp` is new: a language server for code editors. `wrappa build --progress tty` colours each statement as written. | Callum, 2026-12-13, from the syntax highlighting plan. |
| `wrappa build` prints its progress on stderr as `docker build --progress` does (`auto`, `plain`, `tty`, `quiet`, `none`, `json`), live in a terminal by default, where `wrapp-builder build` printed nothing unless given `--events plain\|json`. | Callum, 2026-12-13: a plain build showed nothing, its warnings included. |
| Exit codes are specified (0, 1, 2). `wrappa build` takes `--lock-wait`, and replaces an app at `--out` only if it has the bundle id being built, unless given `--force`. `wrappa fmt` takes `--allow-path`. | Callum, 2026-11-21. |
| `wrapp-builder`'s `--modules`, `module` and `engine` commands are left out, and `build` has no `--template` (wrappa's launcher is its own). | Callum, 2026-11-13: Second Chance's module features are set aside ([second-chance-modules.md](second-chance-modules.md)). |
