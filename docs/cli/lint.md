# wrappa lint

```text
wrappa lint <file> [--target <stage>] [--input <name>=<value>]… [--allow-path <path>]… [--allow-net-req <url>]…
```

Parses and checks a `.wap` file, given by its path (never a folder), planning its target for either kind of Mac when
it's given the [inputs](../glossary.md#input) the target reads, without building it. The options are
[`plan`](plan.md)'s. Warnings are printed too; they don't fail it.

## What it checks

`wrappa lint` checks a `.wap` file, and the [modules](../glossary.md#module) it uses, naming each
problem's line:

- every line parses ([wrapp/syntax.md](../wrapp/syntax.md)): an `=`
  has a space on each side (`STATE foo={bar: 4}` is one [word](../glossary.md#word), explained
  where a declaration's name has an `=` in it), and a `$` is followed by
  `{` or `$`, outside a raw command (a `RUN`'s, a `START`'s), the message
  suggesting `${…}` or `$$`;
- every [statement](../glossary.md#statement) uses a core [instruction](../glossary.md#instruction), or a custom, module or code
  instruction in [scope](../glossary.md#scope), and is given [options](../glossary.md#option) and [arguments](../glossary.md#argument) it takes, each [value](../glossary.md#value) of
  its [kind](../glossary.md#kind) ([wrapp/types.md](../wrapp/types.md)). A `STATE` or `CONST`
  given a `--kind` has a value that matches it, and one without has a value
  other than `null`, an empty list or a list whose items differ in kind. A
  `STATE` has a value, a `--kind` or both, and a kind admits `null` only
  where its declaration's value or default is `null`. Every `SET` gives a value of its [state](../glossary.md#state)'s kind, declared
  or taken from its value, an object's exactly its [fields](../glossary.md#field)
  (`SET window = {widht: 900, …}` is an error)
  ([wrapp/types.md § "A state's or constant's kind"](../wrapp/types.md#a-states-or-constants-kind)).
  No `\"` is written in an expression, where a quote is `""`
  ([wrapp/syntax.md § "After `=`"](../wrapp/syntax.md#after-)), and no list
  or object is read into a word with anything else in it
  ([wrapp/types.md § "A value in a word"](../wrapp/types.md#a-value-in-a-word)).
  Something newer than this
  wrappa (an instruction, an option, an operator) is an error naming it
  ([wrapp/syntax.md § "How the syntax changes"](../wrapp/syntax.md#how-the-syntax-changes));
- every path is in the app, or one outside it the build may read
  ([isolation.md](../isolation.md#paths-outside-the-app)); nothing is written
  outside the app. A `stage://<stage>/<path>` [source](../glossary.md#source) is checked against the stage
  it's added from. A path a [custom instruction](../glossary.md#custom-instruction) writes, one a `${…}` starts, or
  one with a scheme a module registers (`wine://…`), is checked when the
  build is planned, in the stage that has it, so only in a stage the target
  builds;
- stage names follow Docker's rule, and a custom instruction's name the
  rule for instruction names, and isn't a reserved word
  ([REGISTER INSTRUCTION](../wrapp/instructions/register.md#register-instruction));
- every value read (a `${…}` in a word, or a name in an [expression](../glossary.md#expression))
  names something there is ([Values](../wrapp/value-expressions.md)), in any branch.
  Every file it names is there, and one outside the app is allowed
  ([isolation.md](../isolation.md#paths-outside-the-app)). A [handle](../glossary.md#handle) is written
  by its name where one is taken, and a value read with `${…}`
  ([wrapp/syntax.md § "Handles and values"](../wrapp/syntax.md#handles-and-values));
- every stage, instruction, [signal](../glossary.md#signal), store, [lock](../glossary.md#lock) and input named is declared
  where it can be used: above it in the [run order](../glossary.md#run-order), in its stage, in a stage
  it's built `FROM`, or at the [top level](../glossary.md#top-level). Nothing reads what's declared
  below it, at the top level as in a stage, whether or not a target is
  given, as the same `.wap` file can be built either way
  ([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).
  No top-level statement that takes effect with a target uses a name only
  the top level's `FROM` gives
  ([FROM](../wrapp/instructions/from.md)).
  No stage builds on or copies from itself, and no
  stage declares a name it already has (counting what custom instructions'
  [bodies](../glossary.md#body) declare there). No `FOR`, `REPEAT` or `WHILE` body declares anything, and no `FOR`'s name is
  one an outer `CONST` has ([FOR](../wrapp/instructions/for.md)).
  Every [statement](../glossary.md#statement) uses an instruction
  its [context](../glossary.md#context) takes
  ([wrapp/blocks-and-scope.md § "Contexts"](../wrapp/blocks-and-scope.md#contexts)):
  a `PARAM` only first in a `REGISTER INSTRUCTION`, `SIGNAL` or
  `REGISTER COMMAND-RUNNER` [block](../glossary.md#block), or at a module's top
  level. A runner's `PARAM`s are only options, and none is one `RUN` or
  `START` has. A module's are of no handle's kind, and none is named `checksum`,
  `format`, `help` or `allow-path`. A `FIELD` is only in a `REGISTER KIND`
  or `SIGNAL` block. Every `RETURN` is the last statement of its body, or of each branch of a final
  `IF`, each returning a handle of the same kind, and that of its
  `--kind`. Every statement of a custom
  instruction gives its [parameters](../glossary.md#parameter), and nothing the instruction doesn't declare.
  Every option a `RUN` or `START` doesn't have is declared by the runner
  that runs its command, and every `EDIT`'s options are one [editor](../glossary.md#editor)'s, with
  a target or that editor's default
  ([Scope](../wrapp/blocks-and-scope.md#scope));
- the top level has at most one `FROM` of its own, above its first step,
  and no other context has one
  ([FROM](../wrapp/instructions/from.md));
- every `STAGE` is at the top level, no `REGISTER` or `USE` is inside an
  `IF`, a loop or a `TRY`, a `FROM` given a value gives a path, every block
  is closed, and no `ELSE IF` follows a `TRY` (an `IF` is written inside its
  `ELSE`);
- every module's name is one it may have, and no two of a file's are the same;
  every `USE` gives the module's params, and nothing it doesn't declare;
  and no two `USE`s of one module give it different values, where they're
  written out ([modules/overview.md § "Its params"](../modules/overview.md#its-params));
- every store and `LOCK` shared by `key`, and every store a `RETURN STORE`
  returns, gives `--key`. Every key written out is ASCII letters, digits,
  `.`, `-` and `_`, not starting with `.`. No session store is shared by
  `key`, and no store shared by `key` has a lock shared by `app-bundle-id`.
  Two declarations of one store, in one build, declare it the same way
  ([wrapp/instructions/store.md](../wrapp/instructions/store.md));
- every store a [mount](../glossary.md#mount) names is declared, and an `APP --icon` names an `.icns`
  that's there, and outside the app one it may read;
- every `APP --store` is on an `APP` that gives `--executable`, and names a
  store declared where the target can see it, never a session store
  ([APP](../wrapp/instructions/app.md));
- every `ADD --mirror` is on an `ADD` that gives `--checksum`, of a download
  ([ADD](../wrapp/instructions/add.md));
- every `rebuild-on-contents-change=false` is on an `ADD` or a mount whose
  source is a store ([building/what-builds-keep.md](../building/what-builds-keep.md#layers));
- every use of an [executable handler](../glossary.md#executable-handler) (a [code instruction](../glossary.md#code-instruction), a [path scheme](../glossary.md#path-scheme)'s
  path, a command a runner takes, an `EDIT` of a registered [editor](../glossary.md#editor), a mount of a [mount type](../glossary.md#mount-type)) is one it accepts. A mount's settings and a registered [watchable](../glossary.md#watchable)'s watcher's arguments are first checked against its signature. `lint` asks each, in stages it
  can't plan and `IF` branches a [plan](../glossary.md#plan) wouldn't take too, with what only a
  plan knows marked unknown. A use the [handler](../glossary.md#handler) can't check without planning
  is listed as unchecked, and doesn't fail it
  ([extensions/protocol/actions.md § "The `lint` phase"](../extensions/protocol/actions.md#the-lint-phase));
- where it plans, every executable handler's [steps](../glossary.md#step), needs, calls and
  downloads pass the checks the same written out would, and what it needs is
  allowed ([extensions/protocol/needs.md § "What it needs"](../extensions/protocol/needs.md#what-it-needs));
- every program a step uses (a `RUN`'s first word or `--uses`, an
  executable handler's interpreter or `fs-access` program) is found, an `xcrun` stub's with
  a developer folder, and named bare ([isolation.md § "Programs a step uses"](../isolation.md#programs-a-step-uses)).
  A script's interpreter is found too, when it's known before the build
  ([building/what-builds-keep.md § "A script's interpreter"](../building/what-builds-keep.md#a-scripts-interpreter));
- nothing is used where it can't be, as each context allows
  ([execution-model.md § "What may be computed when"](../execution-model.md#what-may-be-computed-when)).
  A `LAUNCH` block reaches nothing
  build-only, and a build nothing launch-only, written there, in a custom
  instruction's block used there, or among an executable handler's steps or
  declared calls. `REPEAT`, `WHILE`, `BREAK` and `TRY` are only where values
  are [known when reached](../glossary.md#known-when-reached) (a [launch](../glossary.md#launch)), and a `FOR`'s list is known where it's
  reached. A launch mounts nothing of wrappa's own mount types, and
  `EDIT`s no file known when planned (in the app, or the Mac's). `${store.…}` is read only in
  a `LAUNCH` block;
- states and signals are used as
  [wrapp/states-and-signals.md](../wrapp/states-and-signals.md) allows.
  An `ON` in a stage or at the top level holds only `TRIGGER`s, and `IF`s
  around them. Every `--monitor-process` names a signal with parameters
  (one with none is always [armed](../glossary.md#armed)). Every `--monitor-process`,
  `--ready-when`, `--fail-when` and `--done-when` names a signal whose parameters,
  if it has any, take a [process](../glossary.md#process). `TRIGGER` names only a signal whose
  [watcher](../glossary.md#watcher) is `MANUAL TRIGGER`, checked in every stage and branch
  where the file declares the signal itself, and where the plan reaches it for a signal
  declared elsewhere (`manual-trigger-only`); a `MANUAL TRIGGER` signal has no
  `PARAM`s, as nothing would arm it. No signal with no parameters declared
  at the top level has a watcher that reads the [tree](../glossary.md#tree) (a `FILE` path),
  whether or not a target is given. A [trigger](../glossary.md#trigger)'s data is read only in an
  `ON` listening to its signal, and each field read is one its watcher
  gives. No watcher's data is left unreadable (an `ON LOG … MATCHES` with
  named groups). Every `STOP`, `WAIT` and
  `UNMOUNT` names a process or mount alive there, once, and no process is
  started twice. No signal is armed while it's already armed, where the plan
  shows it, the error naming both causes
  ([wrapp/states-and-signals.md § "Arming a signal"](../wrapp/states-and-signals.md#arming-a-signal)).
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
  ([STAGE](../wrapp/instructions/stage.md)), given no
  `--target`, is checked but not planned either, as it may be a [module](../glossary.md#module), which only a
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
  ([extensions/protocol/actions.md § "The `lint` phase"](../extensions/protocol/actions.md#the-lint-phase)).

Warnings are shown as well, and they don't stop a build. A warning is
given for:

- a file given or imported whose name doesn't end in `.wap`, which `lint`
  alone warns about, as `plan` and `build` read any file;
- a name in upper case;
- an `INPUT`, `CONST` or `STATE` nothing reads, and an input given
  with `--input` that the target never reads;
- a line ending in a `\` that's part of a word;
- a `-` between two names without a space on each side, which is part of a
  name rather than subtraction;
- a lower-case `as` ending a `START`'s raw command (`START say Save as draft`
  runs `say Save` as a process named `draft`), in case quotes were meant
  (`START say Save "as" draft`). As `fmt` writes it `AS`, it's seen only in
  a file `fmt` hasn't formatted
  ([wrapp/syntax.md § "A raw command"](../wrapp/syntax.md#a-raw-command));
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
instruction whose program gave no [signature](../glossary.md#signature), are
shown with them
([extensions/executable-handlers.md § "Its signature"](../extensions/executable-handlers.md#its-signature)).
