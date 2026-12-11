# M6a: Kinds, handle params and returned handles

*Claude, 2026-12-11.* Three specced v1 features M5g left `not-yet-supported`,
"planned from M6, with the wine module…". They're v1 under the feature freeze,
and the wine module needs them, so they're built ahead of it.

## What it delivers

- **`REGISTER KIND`** (types.md § "REGISTER KIND"): a kind of a Wrappfile's
  own, a record of `FIELD`s, declared with inherited scope; named by its name
  below it (`--kind=session`), and through a module's name from its importer
  (`--kind=wine::session`), wherever `--kind` or `--of` is written (`INPUT`,
  `CONST`, `STATE`, `PARAM`, `FIELD`). A value of it is checked against it
  when planned (and by the launcher, when reached), its fields' defaults
  filled in.
- **Its JSON form**: `{"$ref": "#/$defs/<full name>"}`, each schema wrappa
  writes (a launch's `CONST`, `STATE` and `SET` nodes' `schema`, a signal's
  data `schema`) holding at its root the `$defs` its `$ref`s use. `Schema`
  (the kit) takes `$ref` and `$defs`, so a handler's signature may use them
  too.
- **A `PARAM` of a handle's kind** in a `REGISTER INSTRUCTION` block
  (instructions.md § "PARAM"): given by a handle's name where the
  instruction is used, of its kind; in the body a handle under its name,
  written bare wherever a handle of its kind is taken, its fields read as
  `${param.<name>.…}`.
- **Returned handles** (instructions.md § "RETURN", blocks-and-scope.md
  § "Returning a handle"): `RETURN <handle>` (which planned only for a store:
  a process returned by name failed `started-twice` and `not-alive` at its
  uses) and `RETURN <node>` for every node that makes a handle (`START`,
  `MOUNT`, `SIGNAL`, `STORE`, `LOCK`, `STATE`), in a build and in a launch:
  the handle declared in the using stage under the use's `AS` name alone.

## The spec it implements

types.md § "Kinds", § "The JSON form", § "REGISTER KIND", § "Handles";
instructions.md § "REGISTER KIND", § "RETURN", § "PARAM", § "FIELD";
blocks-and-scope.md § "Lexical scope", § "Returning a handle";
value-expressions.md § "Handles and values"; modules/overview.md (a module's
things through its name); planning.md § "Its schema" (a launch's `schema`s).

## Spec gaps, and the rulings made (each written into its doc, "clarified 2026-12-11")

1. **A kind's record takes exactly its fields** (`"additionalProperties":
   false`), as an object a `STATE` takes its kind from does; the example in
   types.md § "REGISTER KIND" said nothing of extra fields.
2. **A field left out is its default, filled in where the value is checked**
   against the kind (when planned, or by the launcher when reached), so
   `${param.session.drives}` reads `["C:"]` when the caller gave only
   `prefix`.
3. **A kind's name follows an instruction's rule, and isn't one of wrappa's
   own kinds** (`text`, `process`, …): `bad-name`. Two of one name where one
   is seen are `declared-twice`. A kind is declared once its block ends, so a
   `FIELD` can't name its own kind.
4. **`$defs`' keys are full names as the schema's own slot names them**:
   `session` for the Wrappfile's own kind, `wine::session` for a module's
   named from its importer, and a kind the module's kind names in turn
   under the same prefix (`wine::drive`). Each schema is a document of its
   own: a `$ref` is `#/$defs/<name>`, resolved in the `$defs` at that
   schema's root; any other `$ref`, or `$defs` below the root, is a keyword
   wrappa doesn't support.
5. **`${param.<name>…}` of a handle reads what the handle's namespace
   reads**: a process's fields (`${param.p.output}` as `${process.…}`), a
   state's value, a store's folder (in a launch), a signal's data (in an `ON`
   listening to it). A lock, stage or mount has nothing to read
   (`wrong-kind`).
6. **A handle `PARAM` given a name nothing declares is `undeclared-name`, one
   of another kind `wrong-kind`**; one with `--default` is `wrong-kind` (it
   "has no default").
7. **A returned handle used without `AS` has no name**: a returned process or
   mount runs unnamed, as a `START` without `AS` does, and a signal, state or
   lock is declared under no name the caller can write.

## Fixtures and tests

Spec-first, in a commit of their own, held back by `PendingFixtures` until
their part lands:

- `lint/kinds-error-register-kind`: a `FIELD` of a handle's kind, a kind
  declared twice, a kind named `text`, `--kind=nosuch`, `--kind=m::nosuch`, a
  default of the wrong kind, a value missing a field or with one too many.
- `lint/flow-error-handle-params`: a handle param given an undeclared name,
  one of another kind, one with a default, `${param.l}` of a lock.
- `plan/kinds-plan-own-kind`: the Wrappfile's kind used by a `CONST`, an
  `INPUT` and an instruction's `PARAM`; a default filled in and read.
- `plan/kinds-plan-module-kind`: a module's kind through its name, a launch
  `STATE` of it with `$ref` and `$defs`, and a kind naming the module's
  other kind (`wine::drive` under `$defs`).
- `plan/flow-plan-returned-handles`: `RETURN server`, `RETURN START …`,
  `RETURN MOUNT …`, `RETURN SIGNAL …` used twice under two `AS` names, each
  stopped, unmounted or armed by its caller's name.
- `plan/flow-plan-handle-params`: `PARAM` of kind process (`STOP`, `ON
  PROCESS`, `${param.p.output}`), signal (`TRIGGER`), state (`SET`,
  `${param.s}`), mount (`UNMOUNT`), passed on to another instruction.
- `plan/flow-plan-launch-returned-handles`: a launch's `RETURN START` and
  `RETURN SIGNAL`, and a state param `SET` in a launch, the plan's names the
  caller's.
- `launch/flow-launch-returned-process`: a launch block's instruction
  returning a started helper, stopped by its `AS` name; the app runs.
- `plan/code-plan-signature-kind-ref`: a code instruction's signature using
  `$ref`/`$defs`, a use given a record, and one missing a field.
- Unit tests: `Schema`'s `$ref`, `$defs`, filled defaults, refused refs.

## Done when

`PendingFixtures` is empty, no "planned from M6" is left in `Sources`, the
docs say what's built (the rulings above, `bad-name`'s row, the glossary),
and both lints are clean.

## As built

Rulings made while building it, beside those above (each in its doc,
"clarified 2026-12-11"):

- **The plan, and a launch, know a returned handle by the caller's name**: a
  process started `AS server` in `SERVER AS api`'s body is `api`; a signal or
  state a module's instruction returns is the caller's (`up`, not `m::up`).
  A `TRIGGER` step names its signal as the plan does.
- **`RETURN LOCK` gives `--key`**, as `RETURN STORE` does
  (`store-key-needed`).
- **A handle param's `--default`** is reported when its `REGISTER
  INSTRUCTION` is planned, as the scope check's errors stop `lint` before
  planning.
- **A stage param** is named in the body's `stage://<param>/…` paths.
- **`RETURN <INSTRUCTION> …` passes the handle on** to the outermost caller's
  `AS` name; its kind is the kind the instruction it uses returns.

## Decided in M6a

*Claude, 2026-12-11, while building M6a.* Items marked **(Callum?)** are ones Callum may want to look at.

### Kinds

- **A kind's record takes exactly its fields** (`"additionalProperties": false`), as an object a `STATE` takes its kind from does. types.md's example JSON gained it (clarified 2026-12-11). **(Callum?)**
- **A field left out is its default, filled in where the value is checked**: when planned (`CONST`, `STATE`, `SET`, `PARAM`, an `INPUT` given or defaulted, a module's param) and by the launcher for a launch's `CONST`/`STATE`/`SET` reached. JSON Schema's `default` is only an annotation, but types.md says `--default` "is its value when it isn't given". The fill is the kit's `Schema.filled(_:)`, through `$ref`s, lists' items and fields. **(Callum?)**
- **A kind's name follows an instruction's rule and is never one of wrappa's own kinds** (`bad-name`), reported when planned (a binder error stops `lint` before planning, which would hide the case's other errors). cli.md's `bad-name` row says so.
- **A kind is declared once its block ends**, with inherited scope like a `CONST`, so no `FIELD` names its own kind (no recursive kinds). Two of a name where one is seen: `declared-twice`.
- **`$defs` keys are full names as the slot names them**: `session` for the Wrappfile's own, `win::session` from the importer, and the kinds that kind's fields name under the same prefix (`win::drive`, written `--kind=drive` in the module). Each schema is a document of its own: `$ref` is only `#/$defs/<name>`, naming one at its own root; `$defs` below the root, or any other `$ref`, is `unsupportedKeyword`. A handler's signature may use them, its kinds named as it likes; the planner gives each option or argument slot the signature's root `$defs` (`Schema.part(_:)`). wrappa doesn't resolve a handler's `$ref` against the Wrappfile's kinds: a handler's schema is self-contained. **(Callum?)**
- **`Schema` (kit, public) gained** `defs`, `part(_:)`, `dereferenced`, `hoistingDefs()` and `filled(_:)`; `list(of:)` and the planner's `with(_:_:)` hoist a kind's `$defs` to the root. `kindName(of:)` names a `$ref`'s kind.
- **A path in a kind's field isn't resolved where it's given** (a `wrapp-relative-path` field normalized, a `host-relative-path` made absolute), as a `PARAM`'s path is: the kinds a definition's params name are read statically (`paramKinds`), before the definition's names are known. Its kind is checked. **(Callum?)**

### Handle params and returned handles

- **A handle param is resolved where the instruction is used**, as any handle there: a body's own name for one (a param it was given, or what it returns) first, then what's declared. Nothing of that name: `undeclared-name`; a handle of another kind: `wrong-kind`; both at the use, and the body isn't expanded. Where lint doesn't know what's alive (an undecided `IF`), a process or mount isn't reported. instructions.md § "PARAM" (clarified 2026-12-11).
- **A handle param's `--default` is `wrong-kind`, at the `PARAM`, reported when its `REGISTER INSTRUCTION` is planned** (not by the scope check, whose errors stop lint before planning). An instruction registered where lint doesn't plan isn't checked. **(Callum?)**
- **`${param.<handle>…}` reads through the handle's own namespace**: a process's `process.<given>…` (known when reached), a state's, signal's or store's value. A lock, stage or mount has nothing to read: `wrong-kind`. **(Callum?)**
- **A stage param works in `stage://<param>/…`** (the planner plans stages on demand; the static scope check and stage graph skip the param's name, which isn't a stage).
- **The plan knows every handle by the caller's name**: a process `START`ed `AS server` in `SERVER AS api`'s body is `api` (its `START`'s `as`, `STOP`'s argument, what's alive); a returned signal's or launch state's plan name is the caller's, without the module prefix the body would give it (`M::READY AS up` is `up`). `TRIGGER`'s step argument is now the signal's plan name (it was the name as written, which differed only in a module's body).
- **A use with no `AS` leaves what it returns unnamed**: a process or mount unnamed; a signal, state or lock declared under `<instruction>#<n>`, a name no Wrappfile can write. **(Callum?)**
- **`RETURN LOCK` must give `--key`** (`store-key-needed`), as `RETURN STORE` must: its key would otherwise be the body's name for it. **(Callum?)**
- **`RETURN <name>` of a declared signal/state/lock/store is declared at the caller under the AS name only**; the body's name isn't (this changes `STORE s … RETURN s`, which used to also declare `store.s` in the using stage, against the spec's "only the caller's AS name is declared").
- **`RETURN <INSTRUCTION> …` passes the handle on**: the inner use is planned with the body's own name for what's returned, so a chain names it by the outermost caller's `AS`. The kind of a returned use is worked out from the instruction it uses.
- **A returned state is declared at the use for the static scope check**, so `SET <as>` and `${state.<as>}` pass it.
- Implementation: `HandleAlias` per expansion (`Expansion.handles`, mirrored in `Scope.handles`), names installed in the body's name table for name-keyed kinds; process and mount names mapped where the plan records them (`track`, launch `START`/`MOUNT`/`STOP`/`WAIT`/`UNMOUNT`, `PROCESS` watchers, `process.…` reads). A made node (`RETURN START …`, `RETURN SIGNAL …`) is planned as that node, named `return#` in the body.

### Test runs

- No full root `swift test` or `Scripts/check` (disk-image service): targeted suites instead. Planner, kit, WrappaLaunch, PackageTests (citations), LauncherResource, BuilderRevision, Lint/Plan/Launch/Store/Handler/Fmt fixtures, Flow, LaunchBlock, Lint, Values, ExpansionEdge, CodeInstruction, Stages, BuildSignals, ModuleLoading, LaunchDocumentAgreement, Inspect, Launcher, and the new ReturnedHandleTests/HandleParamTests all pass. CLI tests (35) pass from a copy in a folder named `wrappa`. Both lints are clean.

## As reviewed

*Post-implementation, 2026-12-11, Claude, after a review of M6a.* The review's
findings were fixed in commits of their own; their rulings are in the docs,
"clarified 2026-12-11". Corrections to what this plan says above:

- "Decided in M6a" says a field left out is filled in for "a module's
  param": a module's `PARAM`s come before its `REGISTER KIND`, so none can be
  of the module's own kind, and that case can't happen.
- "A path in a kind's field isn't resolved where it's given" was reversed:
  it is, recursively, as types.md says of text with a meaning.
- "A use with no `AS` leaves what it returns unnamed" was changed: a
  returned process or mount is named `<instruction>#<n>` in the plan, as a
  signal, state or lock was, so its body can name it.
- "`RETURN <name>` of a declared signal/state/lock/store" was refused by the
  scope check, and is now accepted.

## Decided in M6a's review

*Claude, 2026-12-11, fixing what the review of M6a found.* Items marked **(Callum?)** are ones Callum may want to look at.

### Names a use returns

- **A use's `AS` name is declared in the caller as if the caller had declared the node**: one the caller has already (`SIGNAL up` then `READY AS up`, `STATE mode` then `MODE AS mode`, in a build or a launch) is `declared-twice`, at the use. The planner checks it for every returned kind (signal, state, lock, store, the `RETURN STORE` too); the static scope check for a state, as it tracks no signals, stores or locks. instructions.md § "RETURN" (clarified 2026-12-11).
- **A returned node's launch name is kept by its declaration** (`Scope.launchNames`, keyed by `DeclID`), not by the name written: a param returned (`PASS phase AS other`) is `phase` for `SET`, `${state.…}`, `ON STATE`, `${store.…}` and the plan's `stores[].names`; one the body declares is the caller's `AS` name. The launch's `states` are keyed the same way, so `phase` isn't also recorded as `other`.
- **A store's name in the plan's `stores` is now its launch name everywhere**, including inside a body that was given it as a param (was the param's name, `s`). **(Callum?)** It's what the ruling asks for ("a store's `names`"), but it changes what a body's `--mount=type=store,source=s` records.
- **A use with no `AS` names its returned process or mount `<instruction>#<n>`** in the plan (as a signal, state or lock already was), so its body's `STOP`, `WAIT`, `ON PROCESS` and watchers name it. instructions.md § "RETURN" (clarified 2026-12-11) replaces "a process or mount unnamed".
- **A build's process and mount aliases are dropped when a `LAUNCH` block is planned** (filtered from the expansion's handles at the launch's start): the launch's own `server` and `again` are its own. State, signal and store aliases are kept, as those reach a launch. Scoping aliases to their owning expansion would have been neater, but the top level's expansion is the owner of a top-level use's alias, and it's the one the launch starts from, so the filter is what's needed. **(Callum?)**
- **A stage param hides a stage of its name in `stage://<name>/…`**: the planner looks at the body's handles before the file's stages, and plans the stage given. instructions.md § "PARAM" (clarified 2026-12-11).

### `RETURN <name>`

- **`RETURN <name>` takes a `STATE`, `SIGNAL`, `STORE` or `LOCK` the body declares**, not only a process or mount: the static scope check accepts any handle name the body declares (`Binder.handleNames`), and the planner returns it under the `AS` name alone (`store.s` isn't declared in the caller).
- **A name the body declares as more than one kind of node is ambiguous: `ambiguous-return`**, a new check id (cli.md), a binder error so `lint` reports it. **`RETURN --kind=<kind> <name>` says which, and isn't an error.** **(Callum?)** The ruling said "RETURN <name> is ambiguous"; I read `--kind` as resolving it, since `--kind` exists to state what's returned, and it gives the "move only the returned kind" fix a case a Wrappfile can reach. If Callum wants it an error even with `--kind`, drop the `stated == nil` condition in `Binder.collectKinds`.
- **`returnToCaller` and the static `bodyDeclarations` move only the returned node's kind**: another kind's node of the same name keeps inherited scope (`STATE server` stays `state.server` in the caller when `RETURN --kind=process server`).
- A `PARAM` of a value's kind no longer counts as a declaration `RETURN` may name (it was counted, as `bool` or `text`, which made `half` in FlowTests ambiguous); returning one is as unchecked as before.
- Noticed, not fixed: **`RETURN SIGNAL ON MANUAL TRIGGER` on one line fails `wrong-argument-count`**; the block form works. **(Callum?)** The one-line `SIGNAL <name> ON …` with its name left out reads `ON` as the name, so the one-line form may simply not exist for a returned signal; the spec doesn't say.

### Kinds

- **Every schema wrappa composes from kinds holds their `$defs` at its root**: a signal's data schema (`dataSchema`), and in the kit, `Signature.optionsSchema` and `argumentsSchema`, a watchable's `fields`, a code instruction's signal schema. Where the planner splits such a schema into parts (a mount type's settings, a watchable's arguments and fields, a code signal's field kinds), each part is given the root's `$defs` (`Schema.part`). `hoistingDefs` now walks `anyOf` and `prefixItems` too. Audited: nothing else wrappa sends a handler is composed from a Wrappfile's kinds (a watch request carries no schema).
- **A `$ref` kind admits `null` as `{"anyOf": [{"$ref": …}, {"type": "null"}]}`**, the root's `$defs` kept at the root: the smallest addition to the subset, `anyOf` taken only in that form, beside nothing but a `default`. types.md § "The JSON form" has a row for it, and § "Left out" says other `anyOf`s are still out. **(Callum?)**
- **Keywords beside a `$ref` apply** (JSON Schema 2020-12): `problem(with:)` checks the kind it names, then the siblings (`default` aside). `dereferenced` keeps a sibling the kind has none of (an `enum`), so `filled` and a schema's readers see it; where both have one, the check applies both but `dereferenced` shows the kind's. **(Callum?)** for the last part: a reader of `dereferenced.json` alone could miss a sibling that clashes with the kind's own.
- **A path in a registered kind's field is resolved where the value is given**, recursively through fields, items and maps: `paramKinds` resolves a `--kind` a `REGISTER KIND` declares in the definition's names, and `fullPaths` walks a record's `properties` through its `$ref`. Replaces M6a's "(Callum?)" decision that it wasn't. types.md § "REGISTER KIND" (clarified 2026-12-11).
- **Defaults are filled wherever a value is checked against its kind**: a planned `TRIGGER`'s field, the launcher's `trigger()`, a build `ON` body's `TRIGGER` as the build runs (`SignalBus`), and a watcher's data (`SignalWatchers.data`), each through the signal's data schema. types.md § "REGISTER KIND" (clarified 2026-12-11).
- Fixed on the way, needed by the launch fixture: **`${signal.<name>.<field>.<field>}` reads through a record a field holds**, in a launch (`LaunchScope`) and in a build's `ON` body (`SignalBus.resolve`): both read only the first field, so `${signal.got.s.drives}` was null in a launch and the whole `s` in a build.

### Corrections to M6a's plan

- The plan's "Decided in M6a" said defaults are filled for "a module's param" of a kind: a module's `PARAM`s come before its `REGISTER KIND`, so none can be of the module's own kind. Noted in the plan's "As reviewed" section rather than rewritten.

### Test runs

Recorded in the final report.
- CLI tests (copy in a folder named `wrappa`): 35 tests in 6 suites passed.
- Committed as 2931a9a (returned names, findings 2-8) and d9cfc01 (kinds, findings 1 and 9-11, and the plan's "As reviewed" note).

## Decided in M6a's second review

*Claude, 2026-12-11, fixing what the second review of M6a found.* Items marked **(Callum?)** are ones Callum may want to look at.

### A stage param in the stage graph (ruling 1)

- **The static walk (`StageGraph.stageSources`) hides a name a stage `PARAM` declares in the body it heads and every block inside it**, lexically, case-insensitively, so neither `stage-cycle` nor `findCuts`' need of the file's stage sees it. A `PARAM` counts as a stage param when its `--kind` is `stage` in any case. instructions.md § "PARAM" says so (clarified 2026-12-11).
- Tested also that a top-level `REGISTER`'s stage param is no need of the file's stage of its name (that stage then sees the whole top level, not the top level as it stood at the `REGISTER`).

### A use's AS name, by the kind it returns (ruling 2)

- **What a use returns is worked out from the instruction**, in three places that each had their own: the binder (`CustomInstruction.returnedKind(of:in:)`, from the body as written, or a code instruction's signature; a module's own uses found through its name first), the scope check (`useReturnedKind`, the definition it finds by scope, else the file's instruction map), and the planner (`returnedKind(ofUse:names:depth:)`, by `flow.definitions`). `Binder.declaredKinds` now walks syntax and takes a `useKind` closure.
- **The scope check declares a use's AS name as `handle.<name>` for a process or mount, `state.<name>` for a state, nothing for a signal, store or lock** (it tracks none of those; the plan checks them). **One whose kind can't be told is still a handle**, as before, so its `STOP` isn't reported again; that covers an ambiguous return and an unsigned code instruction.
- **A returned signal named as a state, or a returned state named as a signal, is `signal-and-state-share-name`** at the use, in a build and a launch, as declaring the node would be (the ruling's "same rules"); it's the plan's check, not lint's scope check, as signals aren't tracked there.
- **A launch checks no process name twice**: a direct `START … AS p` twice in a `LAUNCH` block isn't `started-twice` today, so a use returning a process named as one the launch started isn't either, by the ruling's "exactly when declaring K directly would be". The clash tests check process-vs-process in a build only. **(Callum?)** whether a launch should check `started-twice` at all (instructions.md § "START" says "in a target").

### Nested returns (ruling 3)

- **`Binder.handleNames` counts a use's `AS`**, so `RETURN x` of a use's name is a handle the body declares even where an instruction is named `X`.
- **`returnedKinds` now gives a `RETURN <INSTRUCTION> …`'s kind too** (it gave none before and the planner worked it out itself), so the binder's checks across branches and against `RETURN --kind=` now see it (instructions.md § "RETURN": a stated kind that differs is an error at the `RETURN`). Not covered by a test of its own.
- Tested state, signal, store and process through two levels (state and signal in a build and a launch; a store's launch read through `${store.c}`), and `ambiguous-return` when the body also declares the use's name as another kind. Signal and store already worked; state and the ambiguity didn't.

### Paths where a value is given (ruling 4)

- **One resolver for a value given for a declared kind, `given(_:_:_:at:)`**: checked, then `resolved` (`fullPaths`, through `$ref`, records, lists, maps), in the folder of `scope.file`. Used for `CONST`, `STATE`, `SET` (build and launch), every `--default` through `kind(of:)` (`INPUT`, `PARAM`, `FIELD`, a `REGISTER KIND` field), a module's params on `USE`, and a `TRIGGER`'s fields (build, an `ON` body's, a launch's: all go through `triggerData`). Custom instruction uses already resolved their params at the use; code uses resolve through schemes and then `resolved`.
- **A module's param defaults are worked out with `scope.file` the module's**, so a relative default is in the module's folder; given values on the `USE` stay the importer's.
- **Registered-scheme resolution of values stays where a path is taken** (code instruction options and arguments), as paths.md § "Where a path can have a scheme" says; a `CONST`, `STATE` or `TRIGGER` field keeps `wine://…` as written. `schemesResolved` and `holdsPath` now follow `$ref`, `properties`, `items` and maps. **`stage://…` and `store://…` in a value aren't resolved where given** (they're reserved, so `schemesResolved` leaves them, as it does a top-level one): a `stage://base/x` given from a caller to a module's instruction is still read in the module where it's taken. The ruling's "(e.g. `stage://…`)" reads as wanting that resolved through the kind; I made the record's field go through the same path as a top-level value of its kind, which for `stage://` is "as written". **(Callum?)** whether a `stage://` path in a value should name the giver's stage (it would need the plan to write it as `stage://<display>/…` and the body to accept a module-qualified display name).
- **A value only a launch knows when reached** (`SET st = {disc: "${state.x}"}`) isn't resolved: there's nothing known at plan time, and the launcher doesn't resolve paths in values. **(Callum?)** if that should be specced.
- **An input given by whoever runs the build is unchanged** (from the current directory, input.md); a record input's fields given that way aren't resolved by the planner.
- types.md § "Text with a meaning" now lists where each kind of value is given (clarified 2026-12-11); paths.md § "Where a path can have a scheme" says records' fields too.

### Smaller (ruling 5)

- `ReturnedNameClashTests` cite instructions.md § "RETURN" (the "same rules" bullet).
- **`RETURN SIGNAL ON <watcher>` on one line works**: instructions.md § "RETURN" says a returned node is written "with its name left out wherever it would be", and § "SIGNAL" has a one-line form, so the grammar allows it. The binder's `signalLine` reads `ON` first when the form has no name slot; `RETURN SIGNAL r ON …` is `wrong-argument-count`. instructions.md § "RETURN" names the one-line form (clarified 2026-12-11).
- The stage param tests moved from ReturnedNameTests.swift to StageParamTests.swift (file length).

### Test runs

- Targeted suites (planner, returned names/nodes, stage params, given paths, kinds, lint/plan/launch/handler fixtures, flow, expansion, code instructions, modules, PackageTests) pass.
- Full root `swift test`: one failure, build fixture `runner-build-process-end-code` (a process timing case), which passed rerun alone: a flake under load.
- CLI tests (copy in a folder named `wrappa`): 35 tests; `withNoToolItListsTheModulesTools` timed out waiting for a handler's hello under load, passed rerun alone.
- `swift format lint --strict` and `swiftlint lint --strict` clean.

## Decided in M6a's third review

1. **Finding 1 had four exponential walks, not one.** Besides `CustomInstruction.returnedKind`
   (with `Binder.declaredKinds`), the same doubling per level was in
   `CustomInstruction.modes(of:)` (its memo kept only a non-nil mode, so an instruction of
   either mode was worked out again every time), the planner's `returns(in:names:)` /
   `returnedKind(ofUse:)` and `untakenDeclarations` (a path-scoped visiting set). Each now
   works out an instruction once: a memo whose in-progress entry (nil) ends a cycle, and a
   shared `seen` set keyed by instruction and prefix for the untaken branch's declarations.
   What each instruction returns is now worked out once per file at load
   (`LoadedFile.returnedKinds`), after its modules' instructions are merged in, so the scope
   check no longer recomputes it per use (that was cubic: depth 60 took 17 s, now 1 s).
2. **A cycle's memo can leave a member's kind or mode unknown** (worked out while another
   member was in progress). Only a recursive program, which `recursive-instruction` already
   fails, can see that, so nothing else was done.
3. **Two walks hop onto a deep stack every eighth use deep** (`DeepStack.run`): the
   planner's `returns(in:names:)` chain and `untakenDeclarations`. With the exponential
   gone, a 30-deep chain overflowed the cooperative thread's 512 KB stack in planning, and
   a 60-deep one in the untaken branch's walk. A thread per call (tried first) slowed the
   expansion-limit test to 36 s; hopping only past eight uses keeps it at the baseline's
   (25 s vs 28 s before), and a 60-deep chain still plans in about 1 s.
4. **Finding 2's guard is on the whole of `fullForm`**: text containing `://` is left as
   written for every path kind, so a `wrapp-relative-path` with a scheme nothing registers
   is no longer silently normalized into a relative path; it fails where it's taken, as the
   spec says.
5. **Finding 3's tests give an input of a `REGISTER KIND` as JSON** (`.value`) and as text;
   the relative case is written from the test process's current directory (as many `../` as
   its depth, then the absolute path), as `BuildRequest` has no current directory to set and
   the shared test process can't `chdir`.
6. **Finding 4: what gets a `folder`.** The planner tags a value known only when reached with
   `folder` when its kind holds a path (`holdsPath`: a `host-relative-path`,
   `wrapp-relative-path` or `any-path`, through lists, maps, records and `$ref`s), at the
   sites where the launcher has the kind: a launch's `CONST`, `STATE`, `SET` (the node's
   `schema`) and a `TRIGGER`'s fields (the signal's schema). The folder has no trailing `/`.
   A value known when planned keeps no `folder`, being in full already.
7. **Finding 4: what isn't covered.** A custom instruction's `PARAM` given a value known only
   when a launch reaches it is neither checked nor resolved: the expression is spliced into
   the body's reads, and the launcher never sees the param's kind. Covering it needs a new
   expression form carrying the kind and folder (`{"resolve": <expression>, "schema": …,
   "folder": …}`), which seemed beyond the ruling. Likewise a code instruction's option or
   argument of a path kind known when reached, which paths.md already covers (one with a
   scheme fails the step). (Callum?)
8. **The planner and launcher share one walker**, `GivenPaths` in `WrappaCoreInstructions`
   (which the launcher already links), so they can't drift; the planner's `fullPaths` and
   `fullForm` now call it. A path in the app that leaves the app fails the launch's step
   naming the value (`CONST w = "…": … leaves the app`), as a kind mismatch does.
