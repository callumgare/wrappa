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
