# Plan: M2, the language

Date: 2026-12-09. Status: implemented 2026-12-09 (autonomous run; see `.local/autonomous-run-log.md`).
Milestone M2 of [the implementation strategy](2026-12-04-implementation-strategy.md),
split into M2a–M2d as the strategy's review asked. Each part has its own
fixture pass (a separate agent, from the spec), its implementation, and a
review against the spec, then fixes, before the next starts.

## Goal

Everything the language says that's known when planned: every keyword
parsed, bound and checked in its context, every value worked out, every
stage and module resolved, every `IF`, `FOR` and custom instruction
expanded, and a `LAUNCH` block planned as structure. `wrappa lint`,
`wrappa plan` and `wrappa fmt` complete for what's in M2; M3 adds the
steps' work (stores, signals, mounts, processes, downloads), and their
plan fields.

## The planner's architecture

M1's planner is one pass over the top level. M2 makes it the pipeline
implementation-notes.md § "The parser and the planner" describes:

```text
text ─parse─▶ syntax tree ─bind─▶ bound tree ─plan─▶ Plan
               (WrappaSyntax)      (checks: contexts,   (stages in run order,
                                    signatures, names)   values, IFs, expansion)
```

- **The keyword table** (`WrappaPlanner/Language/`): every keyword the
  language has, declared as data: its line shape per context, the contexts
  it may be written in, and its slots (as `SlotDeclaration`s, the same type
  code instructions derive, so one checker serves both). Code instructions
  (`ADD`, `RUN`, `EDIT`, `START`, `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`,
  `TRIGGER`, `APP`) come from `WrappaCoreInstructions`.
- **The parser asks with the context**: `SignatureLookup.shape(of:in:)`
  takes the enclosing blocks' keywords, so `ON` opens a body in a stage
  and not as a `SIGNAL`'s watcher (syntax.md § "What a signature tells the
  parser"). The parser tracks the stack.
- **Binding** (`Binder`) walks the tree with a context stack: checks each
  node is one its context takes (blocks-and-scope.md § "Contexts"), binds
  its words to its slots, and records every declaration and every name
  read, with its location, for scope checks. Its output, a bound tree, is
  what `lint` checks and `plan` plans.
- **Values** (`Values/`): an expression parser (value-expressions.md's
  grammar) into an AST; an evaluator over an `Environment` (namespaces:
  `input`, `const`, `state`, `param`, `platform`, a module's by `::`);
  a value known only when reached stays an expression, encoded as
  planning.md's tagged JSON.
- **Kinds** (`Kinds/`): `--kind` and its options read into a `Schema`
  (types.md § "Kinds"), and checked (types.md § "The JSON form", the strict
  subset).
- **Stages** (`Stages/`): the stage graph (`FROM`, `ADD stage://`), the run
  order (states-and-signals.md § "The run order"), the top level with and
  without a target (execution-model.md § "The top level and the tree"),
  inherited scope as a chain of environments.
- **Modules** (`Modules/`): `USE` reading a module's file, its namespace,
  its params, its one instance (modules/overview.md).
- **Expansion**: `IF` decided, `FOR` unrolled, a custom instruction's body
  planned where it's used with its `PARAM`s, `RETURN`.

The plan's JSON grows to hold every node shape planning.md § "Its schema"
gives: `body`, `branches`, a loop's `condition`/`name`/`list`, `via`.

## The parts

| Part | Delivers | Its fixtures |
| --- | --- | --- |
| **M2a** Syntax and binding | The keyword table for every keyword; context-aware shapes; binding and the context checks; every code instruction's signature (`EDIT`, `START`, … declared, their bodies refusing "comes with M3"); `wrappa lint` (parse, bind, check; plan when it can); `wrappa fmt` and `--check` (cli.md § "The style"), lossless | `lint/` (diagnostics by check id and line), `fmt/` (input, expected, idempotent) |
| **M2b** Values and kinds | Expressions parsed and worked out; `${…}` in words and raw commands; `INPUT` (`--input`, the request's inputs, kinds, defaults, what an input allows), `CONST`, `STATE`/`SET` (one value along the run order), `PARAM` slots; kinds and their checks; `platform.…` | `plan/` (values in plans), `lint/` (kind and name errors) |
| **M2c** Stages, scope and modules | `STAGE … FROM`, `--target`, the run order, inherited scope and every scope error, `ADD stage://`, `FROM <path>` recorded, `USE` (path and core), `::` names, `DIRECTLY`, a module's params, `MODULE`; the default build with stages | `plan/` (stages, order, scope), `lint/` |
| **M2d** Control flow and handlers | `IF`/`ELSE IF`/`ELSE` decided; `FOR`; `REGISTER INSTRUCTION` blocks, `PARAM`s, `RETURN`, `via`; `LAUNCH` blocks planned into tagged expressions (`IF` kept, loops, `TRY`, `BREAK`, launch-only checks), `launch.json` with steps; `LAYER-HINT` recorded | `plan/`, `lint/` |

What M2 parses and binds but leaves to M3 to plan (each a
`not-yet-supported` problem when a plan reaches it, never silent):
`SIGNAL`, `ON`, `TRIGGER`, `STORE`, `LOCK`, `MOUNT`, `UNMOUNT`, `START`,
`STOP`, `WAIT`, `EDIT`, `ON BUILD END`, `REGISTER` of anything but
`INSTRUCTION`, `LAYER-HINT`'s layers.

## Fixtures

New areas, in the formats M1 set (Tests/Fixtures/README.md):

- **`lint/<case>/`**: `Wrappfile` (and modules), `case.json` (with a
  `request` as for `plan/`), and `diagnostics.json`:
  `{"errors": [{"check": "…", "at": {"line": 3}}], "warnings": [{"check": "…"}]}`,
  compared as a subset (arrays exact: every error listed).
- **`fmt/<case>/`**: `input.wrappfile` and `expected.wrappfile`; the test
  also checks formatting `expected.wrappfile` changes nothing.

## Decided without Callum

(Filled in as each part is done; mirrored in the run log.)

### M2a (syntax and binding; fmt separately)

- **The keyword table is `Keyword`s with `KeywordForm`s** (Sources/WrappaPlanner/Language):
  a keyword's forms are told apart by its words (`LAUNCH` alone, `SIGNAL <name>`, a
  `REGISTER` ending in a path or giving `--to`), and `ON`'s shape alone reads the context
  (no body in a `SIGNAL` block). Code instructions' keywords are derived from their
  signatures; `START`'s `AS`, `MOUNT`'s `=`, `TRIGGER`'s open options and `buildOn`
  context, and `APP` not in a build's end are added in the table.
- **The parser asks for a line's exact closing keyword** (`SignatureLookup.closingLine`),
  so `ELSE IF` after a `TRY` is `unexpected-end`, never the `TRY`'s `ELSE` with words.
- **`LineShape.wordsBeforeRest`** reads a `FOR`'s `<name> IN` before its list, so the list
  is the expression (`size IN [640, 800]` would otherwise be one `IN` expression).
- **The parser reports warnings** (`SyntaxTree.warnings`): `backslash-ends-word`,
  `lowercase-as`.
- **A node its context doesn't take is reported once** (`wrong-context`), its words
  aren't read, and it doesn't count in its block's order; its body is bound as the context
  its keyword opens.
- **Declarations in a loop's body and `BREAK` outside a loop are `wrong-context`**
  (doc: cli.md's table, instructions.md § "BREAK").
- **Two check ids added**: `unexpected-assignment`, `missing-assignment`.
- **A handle slot takes a bare name** in `Schema.problem(with:)` (it refused every value).
- **Custom instructions registered anywhere in the file are known everywhere**, checked
  against their `PARAM`s; a program-registered one, or a module's `::` name with a `USE`
  in the file, is listed as unchecked (`LintReport.unchecked`).
- **The planner plans the bound tree**: a node binding found wrong isn't planned (reported
  once); a top-level `STAGE` is skipped until M2c; everything else not planned yet is
  `not-yet-supported` naming its part.
- **`lint` plans only when parsing and binding found no error**, and a plan's problems
  then fail it. `Wrappa.lint` returns problems in the report; a request it can't take
  (inputs, until M2b) is a problem there too.

#### M2a review fixes

- **Binding runs on a thread of its own with a 64 MB stack**, and blocks nest at most 64
  deep (`too-deep`): debug builds crashed binding ~60 levels deep on a task's stack. The
  parser is iterative (checked at 200 levels); the binder's helper walks stop at 64 too.
- **RUN, START and EDIT take open options**: one their signature lacks is a runner's or
  editor's, listed as unchecked until M3; the plan refuses it (`not-yet-supported`) once
  the instruction has been asked, so it's never dropped silently.
- **The planner plans from the binder's reading** (`BoundNode.form`, `BoundArgument`): one
  binding path, so TRIGGER's fields and MOUNT's `=` aren't refused by a second reading.
- **`RETURN [--kind] <INSTRUCTION> …`** binds as a use of a custom or `::` instruction.
- **Check ids added**: `missing-watcher`, `manual-trigger-with-params`, `too-deep`.
  `SIGNAL x ON BUILD END` is `wrong-context` (as `ON BUILD END` in a SIGNAL block is).
- **The clean-* lint cases only bind their stages** (the default build skips them); in
  M2c their stages will be planned and reach M3's `not-yet-supported`, so they'll need
  revisiting (a target, or their stages' M3 lines moved). `clean-top-level-planned` plans.
- **Deferred**: nothing of the review's one-liners.

### M2b (values and kinds)

- **Values are worked out while planning, along the run order** (`Values/Scope`, the
  top level's until M2c), by an expression parser and evaluator in `Values/`. Before the
  walk, **one pass reads the whole file** (`Planning+Reads`): every expression parsed once
  (its syntax errors and `dash-between-names` reported wherever it is, in any stage or
  branch), and what the file declares and reads, for `undeclared-input` and
  `unused-declaration`.
- **`unused-declaration` is the file's, not the target's**: an `INPUT`, `CONST` or `STATE`
  nothing anywhere in the file reads (an `ON STATE CHANGE` reads its state; a `SET` doesn't).
  `unread-input` is the target's, at the `INPUT`'s line; a given input gets only that.
- **`<`, `<=`, `>`, `>=` take numbers only, `AND`/`OR`/`NOT` booleans only**, and every
  operand is worked out (so names on both sides of an `AND` are checked): doc clarified
  (value-expressions.md § "Expressions"). Text isn't ordered: `"10.0" < "9.0"`.
- **A given input is read and checked at its `INPUT`, read or not** (`wrong-kind`, and
  `file-missing` for a path); one nothing gives fails at its first read (`missing-input`,
  once). A failed declaration still declares its name, unknown, so nothing cascades.
- **`lint` without an input reads it as unknown**: unknown spreads silently, a step reading
  it isn't asked, and `no-launch` isn't checked: checked, not planned.
- **A relative `host-relative-path` given as text is from the current directory**
  (`PlanningRequest.currentDirectory`), through the Swift API too: doc clarified
  (swift-api.md, input.md). One with `://` is kept as written (an `http(s)` one allows the
  request). **A default is the Wrappfile's**: relative in its folder, allowing nothing
  (input.md clarified), and not checked to exist until something reads the path.
- **`Plan.inputAccess`** carries the paths and URLs inputs allow to the builder, whose
  step context checks against them as the plan's does.
- **A `\"` in quoted text is `escaped-quote` only when what follows can't follow a text**,
  so `"C:\Games\"` is a path ending in `\`.
- **Kinds**: `--kind=list` alone is `{"type": "array"}`; `--of` only on a list or object,
  `--pattern` only on text, `--min`/`--max` only on a number or list (`wrong-kind`
  otherwise); a handle's kind on an `INPUT`/`CONST`/`STATE` is `wrong-kind`, a module's
  `not-yet-supported`, an unknown one `unknown-kind`. `Schema.problem(with:)` is now strict
  (a keyword outside the subset is a problem, naming it) and checks type lists with `null`,
  bounds and an object's fields.
- **`signal.`, `process.`, `store.` reads are `not-yet-supported` (M3)**, `wine::…` reads
  M2c. The evaluator's `.reached` tagged form (`{"read"}`, `{"op"}`, `{"text"}`,
  `{"index"}`, `{"list"}`, `{"object"}`) is wired and unit-tested; M2b's build never makes
  one.
- **Check ids added** (cli.md): `bad-expression`, `escaped-quote`, `undeclared-name`,
  `declared-twice`, `wrong-operand`, `divide-by-zero`, `missing-key`, `value-not-text`,
  `value-not-quotable`, `kind-needed`, `unknown-kind`, `state-not-set`, `missing-input`,
  `undeclared-input`, and warnings `unread-input`, `unused-declaration`,
  `dash-between-names`.
- **Fixtures fixed**: `plan/values-run-dollars-for-the-shell` used `$HOME`, which the
  runner replaces with the case's home (now `$USER`); `lint/values-warn-unused-and-unread`
  expected `unused-declaration` on a given, unread `INPUT`, which input.md gives only
  `unread-input` (now at its line). `plan/error-value-not-yet-supported` removed: values
  are planned.

#### M2b review fixes

- **Deep values are refused, never a crash** (`too-deep`): an expression nests at most 64
  deep (brackets, `${…}`, `NOT`, `-`, lists, objects, quoted `${…}`) and joins at most
  1000 operators; a value given as an input nests at most 64 deep. Expressions are parsed
  on a deep-stack thread (`DeepStack`, shared with binding), and the evaluator walks an
  operator chain down its left side rather than recursing once per operator.
- **A launch reads a state and `${platform.…}` when the app is opened**: a program
  `LAUNCH`'s arguments are tagged values (`PlannedLaunch.arguments`), `{"expression": …}`
  where they read either; nothing known only when reached is dropped. The launcher already
  refuses an expression argument, saying so, until M4.
- **Each path and URL a list or object input holds is resolved, checked and allowed** by
  its kind, at any depth. **A `host-relative-path` input is never a URL**, `file://`
  included (input.md says so; M2b had kept one with `://` as written).
- **Ruling: a list glued to anything else in its word of a raw command**
  (`--flags=${const.flags}`, `x${const.empty}y`) is `value-not-quotable` (syntax.md).
- **Ruling: `--pattern` is ICU's dialect** (NSRegularExpression), not ECMA-262 (types.md,
  as a deviation from JSON Schema's wording); one that doesn't compile is `bad-pattern`
  where the kind is read, and a schema holding one says so rather than "doesn't match".
- **Ruling: a whole number of ±2^53 or beyond is `number-too-large`**, written in a
  Wrappfile (a literal, a word read as JSON) or given as an input (types.md § "Values").
- **Ruling: an input is given once**: `--input t=a --input t=b` is a wrong command line
  (exit 2, cli.md).
- **Nits**: `--min`/`--max` on a list must be a whole number (`wrong-kind`); `$ref` and
  `$defs` are refused until module kinds are read (REGISTER KIND isn't planned yet);
  "an object"; input messages no longer say "given expected …"; expression names are
  ASCII; `01` isn't a number; a binary operator's problem points at the operator (its
  node's location is the operator's).
- **Check ids added**: `bad-pattern`, `number-too-large`; `too-deep` widened.

### M2c (stages, scope and modules)

- **Two passes over names**: a scope check (`Stages/Planning+ScopeCheck.swift`) walks every
  file, every stage and every branch, whatever the target, for `undeclared-name` and
  `declared-twice` (values, `::` names, instructions, stages, module names); planning then
  works values out along the run order (`Stages/Planning+Stages.swift`). Both may find one
  problem: problems are said once per check and place (`Planning.once`). Names are keys in a
  `NameTable` (`const.dir`, `engine::state.mode`, `tools::instruction.INSTALL`,
  `engine::stage.base`, `module.engine`) bound to a declaration (`DeclID`, its file and
  place); values are kept by declaration, so one state is one value whichever stage names
  it, and two names for one declaration (through the top level and through `FROM`) aren't
  declared twice.
- **"Reading from below" without and with a target is one rule**: a stage of the built
  Wrappfile that its top level needs (an `ADD stage://` there, or through what that stage
  needs) is checked against the top level as it stands at the first node needing it; any
  other stage against the whole top level. A module's stages see all of their module's top
  level (it has no tree, so needs none).
- **The scope check walks a `REGISTER INSTRUCTION` body against the names where it's
  defined** plus its own declarations and `PARAM`s, declaring them nowhere else (M2d plans
  them where used); a use of a custom instruction not registered where it's used is
  `undeclared-name`. `LAUNCH` blocks aren't walked (M2d: a launch starts from the build's
  end); `SIGNAL` and other `REGISTER` blocks aren't (M3).
- **Run order and the plan's `stages`**: a stage is planned when first needed (`FROM`
  before its body; `ADD stage://` at that step, the stage's values seeing the top level as
  it stands there) and listed when it finishes, so a needed stage comes first; the default
  build's top level is last, `name: null`. The target is named as `stages` names it (its
  `STAGE`'s spelling, a module's as `engine::base`); `--target` finds one in any case, a
  module's through its name; none is `unknown-target`.
- **Records**: a stage of the built file starts, with a target, from the top level's kept
  `APP`s and `LAUNCH`; `FROM <path>` too (the folder records nothing, the top level still
  does); `FROM <stage>` from that stage's. **A module's stage starts from none of its
  module's top-level records** (instructions.md § "STAGE" clarified): they're its own
  default build's, never the importer's.
- **A cycle is reported at the first `STAGE` of it**, as blocks-and-scope.md says; the
  fixture `lint/scope-error-stage-builds-on-itself` expected the self-`ADD`'s line (11) and
  now expects the `STAGE`'s (9).
- **`nothing-to-build`** is static: the top level has no step in any branch (a custom or
  module instruction's use, or an unknown keyword, counts as maybe one). The build fixture
  `error-launch-program-missing` had no top-level step, so it now has `RUN true`; unit
  tests' Wrappfiles get one appended when they have none (`withAStep`).
- **Modules** (`Modules/`): every file is read once (`Program`), modules before the file
  importing them is bound, so a module's instructions are bound by their signatures
  (`TOOLS::INSTALL`); its path is written out (overview.md clarified), relative to its
  importer's folder, read when allowed or when `--checksum` matches (`checksum-mismatch`);
  a bare name is `unknown-module` (no core modules yet), naming `./…`; a file importing
  itself is `module-cycle` at the closing `USE`. A module that couldn't be read leaves its
  name marked, so nothing read through it is reported again. A module's `at.file` is its
  path from the built Wrappfile's folder.
- **A module's name**: `AS`, or its file's name without `.wrappfile`; a file name that
  makes none (`Wrappfile`, `app.wrappfile`, a bad name) is `module-name-needed`; `AS app`
  is `bad-name`; two imports under one name in what a stage has are `declared-twice`; one
  file importing one module under two names warns `module-under-two-names` (per file).
  `DIRECTLY`'s clash (a name, or a stage of the file's own) is `declared-twice` at the
  `USE`.
- **Params**: checked against the module's `PARAM`s statically (`unknown-option`,
  `missing-option`, a `bool` defaulting to `false`), values worked out where the `USE` is
  and checked against the `PARAM`'s kind. One instance per module: `module-values-differ`
  in `lint` when both `USE`s write their values out (compared with defaults), in the plan
  when worked out, at the second in the run order, once per module. The built file's own
  `PARAM`s are their defaults; one without is `missing-option` at its `PARAM`.
- **A module's top level** runs at its first `USE` without a tree (steps skipped, warned
  about statically as `module-top-level-step`), its records dropped; `INPUT` in a module is
  `input-in-module` (still declared, its default its value, so reads don't cascade).
  `unused-declaration` stays the built file's only.
- **Builder**: each planned stage is built in a tree of its own under the staging folder:
  empty, a copy (APFS clones files, via `FileManager.copyItem`) of the stage it's built
  `FROM`, or of the folder; the last stage's tree is the app. `ADD stage://` reads through
  `CoreStepContext.stageContents`, the path kept inside that stage's tree.
- **Deep stacks**: the scope check runs on `DeepStack` (it walks blocks 64 deep).
- **Check ids added** (cli.md): `uppercase-name` (warning), `stage-cycle`,
  `nothing-to-build`, `unknown-target`, `unknown-module`, `module-cycle`,
  `module-name-needed`, `input-in-module`, `module-values-differ`, `module-under-two-names`
  (warning), `module-top-level-step` (warning), `checksum-mismatch`.
- **Left**: `modules-instruction-through-namespace` stays pending until custom instructions
  are expanded (M2d); a module's kinds (`--kind=m::k`) wait for `REGISTER KIND`; a module
  read because it's inside an input's path isn't (its path is read before inputs are);
  `APP --icon=stage://…` and a `bind` mount's `stage://` don't build the stage yet;
  `wrappa.inspect` isn't built.

### M2d (control flow and handlers) — done

- **`Flow/`** holds it: `Planning+Control` (`IF` decided, `FOR` unrolled, `LAYER-HINT` kept
  as a node whose `body` the builder runs in order, `PlannedStep.runnable`),
  `Planning+Expansion` (custom instructions), `Planning+LaunchBlock`/`+LaunchSteps`.
  `PlannedStep` is now the general node (`via`, `body`, `branches`, `condition`, `name`,
  `list`, `value`); `PlannedLaunch.form` is `.program` or `.steps(_, states:)`.
- **An `IF`'s branch not taken** declares its values with no value (`Scope.notTaken`), so a
  read is `declared-in-branch-not-taken`; a condition `lint` can't decide (an input not
  given) plans no branch and leaves their values unknown. A condition that isn't a
  boolean, and a `FOR` over something not a list, are `wrong-kind`. Conditions are
  worked out lazily, in order.
- **Expansion**: each use is an expansion with an id in its declarations' `DeclID`, so a
  body's `CONST` used twice is two declarations (`declared-twice` at the second use, as the
  scope check also says) and two uses in different stages never share a value. The body
  is planned in the names where it's defined; what it declares then moves to the using
  stage. `PARAM`s are worked out where used, checked against the `PARAM`'s kind; a `PARAM`
  of a handle's kind is `not-yet-supported` (M3).
- **Ruling: an instruction a body uses is found where it's defined, then where it's used**
  (blocks-and-scope.md clarified), so mutual recursion is expressible, and is the
  `recursive-instruction` error (static, per file, by name, at the first `REGISTER` of the
  cycle, naming the chain); the scope check doesn't report an undeclared instruction
  inside a body (planning does, where used).
- **Ruling: a module's instruction declares under the module's name**
  (`TOOLS::SETUP` → `${tools::const.bin}`), as the importer names a module's things.
- **Handles in the scope check**: `START`/`MOUNT … AS`, and a custom use's `AS`, declare
  `handle.<name>`; `STOP`, `WAIT`, `UNMOUNT` and `RETURN <name>` must name one (or a
  `PARAM`). A body's returned name isn't declared in the using stage.
- **`RETURN`**: `return-not-last` and, new, `missing-return` (a final `IF` returning in some
  branches returns in every one, with `ELSE`), `wrong-kind` for branches returning
  different kinds or a `--kind` that differs (kinds inferred from the node or the body's
  declaration). **Ruling: `RETURN <word>` naming a handle the body declares is that
  handle**, even where an instruction has the name (the fixture's `SERVER` returns
  `server`). An `AS` on a use of an instruction that returns nothing is `unexpected-as`.
- **Launch blocks** are recorded when reached and planned after the target, from its end
  names (overlaid on the names at the `LAUNCH` line, for one in a body), `states` from the
  end. A launch's own `CONST` at its top, known when planned, is filled in; in a block
  (`IF`, `TRY`), and a `FOR`'s name, it's `{"read": "const.…"}` (planning.md clarified).
  Branches are planned each from the names before them. `${error.…}` reads only in a
  `TRY`'s `ELSE`. A node a custom instruction brings into a launch that the launch
  doesn't take is `wrong-context` at the use in the launch, naming `LAUNCH › SETUP › ADD`.
  Only `RUN`, the blocks and declarations are planned in a launch; the rest is M3.
- **The scope check doesn't walk launch blocks**; their reads are checked when the target
  is planned (a launch may read the target's end, which no static walk of one stage knows).
- **Check ids added**: `declared-in-branch-not-taken`, `recursive-instruction`,
  `return-not-last`, `missing-return`; `wrong-kind` and `wrong-context` widened.
- **Fixtures**: all `flow-*` and `modules-instruction-through-namespace` pass unchanged;
  new build fixtures `flow-layer-hint-runs-its-steps`, `flow-launch-block-recorded`.
- **Left**: the launcher still refuses a launch of steps (M4); a returned store's `--key`
  check, handle `PARAM`s and `RETURN <node>` wait for M3; an expanded body doing
  `ADD stage://` at the top level sees the definition's names as the top level's.

#### M2c review fixes (done with M2d, a commit of their own)

- **Modules load on `DeepStack`**, and a chain of imports deeper than 64 is `too-deep` at
  the `USE` (an 80-deep chain crashed lint).
- **Ruling: a module has a name through each chain of `USE`s** (`LoadedFile.prefixes`,
  worked out from the built file after loading, at most 16 per module): `--target` takes
  any (`wine::eng::base`, `eng::base`, `e2::base`), and a stage is shown by the shortest,
  the first in order among those as short, never by load order (planning.md clarified).
- **Ruling: the builder runs steps in the run order**: a stage the top level (or a stage)
  adds from is built where that step is reached, its `FROM` first; steps are numbered in
  that order, and `space.unknown` numbers them the same (`Plan.runOrder`).
- **`FROM <path>` through a link** is followed: the plan records the folder it leads to,
  which is what's cloned.
- **Every `USE` is checked**: access before anything about the file is looked at (not
  allowed is said the same whether or not it's there), and `--checksum` against the
  file's hash, kept with it, for a second `USE` of a file read already too
  (modules/overview.md clarified).
- **A module without `AS` is named from its path as written**, not a link's target
  (modules/overview.md clarified).
- **Ruling: a special file (FIFO, socket, device) in a tree fails the build** where the
  tree is cloned for a `FROM`, or becomes the app: a new `WrappaError` code
  `special-file` (swift-api.md § "Failing"), naming the stage and the file.
- **Nits**: `plan.text` says "needs no space for steps" for none; `ADD stage://` is bounded
  at the stage's `Contents/` (launcher rebuilt); a module cycle's chain and `FROM`'s
  messages show paths as written. Other messages may still show resolved paths.

#### M2d review fixes

- **A module's body read in a launch is written through the module's name**
  (`m::state.mode`, as `states` names it); a launch's own `CONST`, `STATE` and `FOR` name
  declared in one are too (`Expansion.readPrefix`).
- **A path given to a `PARAM`** (in a list's items and an object's values too) is resolved
  where it's given, before the body's file is entered.
- **A module's instruction finds one its module registers after it** (the module's top
  level as it ends); a use of a `REGISTER` that failed isn't reported again.
- **`${error.…}` doesn't reach a body used in an `ELSE`**; a `LAYER-HINT` reached through a
  body inside another, and a declaration a body brings into a loop's body, are
  `wrong-context` naming the chain, at the use.
- **Ruling (flagged for Callum): a `REGISTER INSTRUCTION` body may hold a launch's only
  blocks (`TRY`, `WHILE`, `REPEAT`, `BREAK`)**: such an instruction is a launch's only, used
  only in a launch; one with a build's only lines (`ADD`, a record, `INPUT`, `REGISTER`, …)
  a build's only; one mixing both is `wrong-context` at the line that does. Binding decides
  a body's mode by its first such line (`Binder.decideBody`), and a use of a launch-only
  instruction takes only a launch (or another body). blocks-and-scope.md § "Contexts"'s
  handler row says so, agreeing with instructions.md § "The block form".
- **Ruling: a `LAUNCH` block in an instruction's body finds names where the instruction is
  defined**, never the using stage's own, with their values at the build's end
  (blocks-and-scope.md § "In a `LAUNCH` block").
- **After an `IF` or `TRY` in a launch, only what every branch declares is read** (an `IF`
  with `ELSE`; a `TRY`'s body and its `ELSE`); another is `declared-in-branch-not-taken`.
- **A plan holds at most 50,000 nodes** (`too-many-steps`, cli.md): exponential expansion
  stops there.
- **Nits**: launch nodes are written as text, expressions as written; an untaken branch's
  custom uses mark what they declare; messages name `the instruction INNER`; a module
  name's message shows the path as written.

## Status

Implemented 2026-12-09: M2a–M2d, each reviewed and its findings fixed.

- [x] M2a syntax and binding, `lint`, `fmt`
- [x] M2b values and kinds
- [x] M2c stages, scope and modules
- [x] M2d control flow and handlers
