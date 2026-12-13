# Every statement reached, in a build's events, its plan and its progress

Date: 2026-12-13. Follows docs/historical-plans/2026-12-13-build-progress.md.
Status: implemented 2026-12-13.

## Why

`wrappa build`'s progress shows only steps: `APP`, `LAUNCH`, `CONST`, `IF`, `FOR`
and the rest leave no trace, and a `MOUNT`, which runs and can fail, has no events
at all. A first attempt added a `reached` event beside `step-started`/`step-finished`;
Callum turned it down as tacked on. wrappa has no users yet, so the model is made
consistent instead.

## Decisions (Callum, 2026-12-13)

- **Terms**: an *instruction* is a kind (`RUN`, `IF`, a custom instruction); a
  *statement* is one use of it, what a Wrappfile is made of
  (docs/glossary.md § "Statement"; the docs were brought in line first, as a
  commit of its own).
- **Every statement the run order reaches gets events**. Not `PARAM`, `FIELD` or
  a signal's watcher line (not statements). Not `STAGE`, which has
  `stage-started`/`stage-finished`. Watcher-heard `ON` bodies too, as they run.
  The top level with a target and a module's top level too (`stage: null`),
  but not the steps skipped there for want of a tree: they have no effect at
  all, so they're not reported (Callum).
- **`step-started`/`step-finished` become `statement-started` /
  `statement-finished`**, one `statement` object for every statement.
- **The plan lists every statement, interleaved, in `statements`**:
  `stages[].statements`, `build-end.statements`, `launch.statements` (renamed
  from `steps`, which already held `IF`s and `CONST`s in a launch).
- **Formats stay `/1`** (`wrappa-events/1`, `wrappa-plan/1`): unreleased, so no
  reader can break. The spec just says what they are, with no note of the
  change (AGENTS.md § "Updating the spec").
- **The extension protocol too**: an executable handler's `plan` answer is a
  list of statements, not steps (it may hold a `TRIGGER`, `APP`, `MOUNT`,
  `UNMOUNT`): `{"statements": [...]}`, each an *instruction statement*
  (`{"instruction": "ADD", …}`) or an *execute step* (`{"execute": …}`, a
  real step). A code instruction's nested `steps` in the plan's JSON becomes
  `statements` too. Covers WrappaExtensionKit's types and server, the wine and
  rosetta handlers, and the test handler's transcripts (Callum: heavy
  refactors are welcome before release, for a cleaner result).
- **Progress label**: a step `#2 [game 2/4] RUN …`; a statement that isn't a
  step `#- [game -/4] APP …`. The dash means "not applicable". Each run of
  dashes is as wide as the step before's number (the build's previous step) and
  position (its stage's previous step), one dash before any.
- **Control flow shows what was decided** (`taken`, `2 rounds`); **a value
  what it came to**, when that isn't its expression as written; an `INPUT`
  always its value.

## Design

### The statement object

The same fields in an event's `statement` and in the plan's JSON:

```json
{"keyword": "ADD", "when": "built", "number": 3, "position": 2,
 "written": "ADD files/${const.n} Resources/", "at": {"file": "Wrappfile", "line": 7},
 "via": [], "decided": null, "result": null, …a step's fields in the plan…}
```

- **`when`**: `planned` (worked out while planning: `IF`, `FOR`, `CONST`,
  `SET`, `APP`, `LAUNCH`, `USE`, …) or `built` (run by the build: every step,
  and a `MOUNT`, which isn't one).
- **`number`, `position`**: a step's (the build's step count, its place among
  its stage's steps), `null` for a statement that isn't a step. The plan's
  steps gain them too, as the events count them (`after-step` already does).
  No `step` boolean: "is it a step" is "has it a number".
- **`written`**: the statement as written (not `source`, which an `output`
  event's field already is), on every statement, continuation
  lines joined, a block's first line (its keyword alone where its file's text
  isn't to hand). Progress shows `written` for every statement (Callum).
- **`planned`**: on an event only, a step's line with its values filled in
  (today's `text`): for a reader that wants it, not shown by the CLI. The
  plan's JSON has the structured `options`/`arguments` instead.
- **`decided`** (`taken`, `not taken`, `branch 2 taken`, `ELSE taken`,
  `no branch taken`, `2 rounds`) and **`result`** (what a `CONST`, `STATE`,
  `SET` came to when not its expression as written; an `INPUT`'s value):
  `null` where they don't apply. (`result`, not `value`: a node's `value`
  already means what follows `=`.)

### The events

```json
{"kind": "statement-started", "statement": {…, "stage": "game", "of": 7, "planned": "ADD /…/files/1 Resources/"}, "handled-by": […]}
{"kind": "statement-finished", "statement": {…}, "outcome": "ran", "duration": 1.2, "handled-by": […]}
```

- `statement` replaces `step` (which had `stage` and `of` already).
- `outcome`: for one that runs: `ran`, `restored`, `failed`, `cancelled`; for
  one worked out while planning: `planned`. The spec's unused `skipped`
  outcome goes.
- An `IF`'s `statement-finished` comes before its branch's statements: it was
  decided before they ran. Intended, stated in the spec.
- A `TRIGGER`'s `trigger` event comes after its `statement-finished` (the bus
  queues it): the spec says "follows".
- `MOUNT`: started, then `ran`/`failed`/`restored`. Its handler's output is
  tagged with the `MOUNT` statement, not the next step.
- A code instruction's use isn't reported itself: its execute steps carry its
  keyword already. A handler's body's statements, run inside a step, have no
  events (the spec already says its calls have none).
- A stage the build doesn't build at all still has no events.
- **Fixtures**: a new matcher, `{"$not": null}` (present and not `null`),
  beside `{"$absent": true}`, in `JSONSubset` and Tests/Fixtures/README.md;
  a fixture listing steps only matches `"statement": {"number": {"$not": null}}`.
- **Swift API**: `BuildEvent.Step` → `BuildEvent.Statement` (`number`,
  `position` optional, `when`); `event.step` → `event.statement`;
  `Kind.stepStarted/stepFinished` → `.statementStarted/.statementFinished`;
  `WrappaError.step` → `.statement` (a `MOUNT` failure carries one with no
  number; code `step-failed` stays for a step, a `MOUNT`'s failure keeps its
  current code); `Statement.init?(json:)` takes a null number;
  `startedFirstStep` set only for a step.

### The plan (internally)

- A statement worked out while planning is recorded as a point,
  `PlannedPoint.statement(PlannedStatement)`, in `signals.pending`, as triggers
  are, and the builder's `reach` reports it. **Layer keys, `StageLayout`,
  `KeyWorker.fill`, `executed`, `runnable`, space and `after-step` never see
  it.** Each `PlannedStatement` carries the stage it was written in (`null`
  for a top level). Recorded only on a build's run order: not when
  `flow.inLaunch`, not in a handler's body (whose steps' `before` the
  scheme-value check walks, Planning+SchemeValues.swift:120).
- **Order** (review 2, B1–B3):
  - **A `MOUNT`** takes the pending `.statement` points into a `before` of its
    own (triggers and arms stay pending for the next step, as the spec says);
    `runNode`'s non-step path reaches it, and so do both restored paths
    (StageWalk's and the build end's); `replayCovered` walks `executed`, not
    `runnable`, so it sees `MOUNT`s.
  - **A stage planned because another needs it** (`ADD stage://…`, `FROM`, an
    `APP --icon stage://…`): `planStage` sets the caller's `.statement` points
    aside and gives them back after, so they stay in the stage they were
    written in; only triggers and arms move into the needed stage's `before`.
    The builder reports a node's `before` statements before building its
    `stagesNeeded`.
  - **A top level with a target**: its points go in `Plan.topLevel`, reported
    before the target's first stage is built, not in the target's `before`.
  - **`TRIGGER`**, a node in `steps` today that `executed` drops: recorded as a
    `.statement` point right before its `.trigger` point, and the `TRIGGER`
    node itself leaves `steps` (nothing walks it). **`LAYER-HINT`**: a point
    before its body (its `written` the `LAYER-HINT` line); its body's steps
    stay as they are. **A custom instruction's use** (a block): a point before
    its body's statements; its body's statements are recorded as any are,
    with `via`.
  - A `FOR`'s rounds: its point, then each round's statements in turn.
  - A stage not built at all (`replayCovered`): its points aren't reported,
    as it has no events; one restored whole reports them, as now its steps.
- **`ON` bodies**: the ones the planner runs (`runBody`/`lastingNodes`,
  Planning+Triggers.swift:146-201) record points as any statement is; the ones
  the bus runs (a watcher's, a code instruction's `trigger`,
  `codeTriggered`) need per-statement data in `ListenerNode` (keyword,
  `written`, `at`, an `IF`'s location and decision) and the stage and `of`
  where the bus is; the bus emits their events.
- **`written`** comes from `SyntaxTree.lines` and `Node.lineRange`, which the
  parser keeps already (core modules' text is embedded and parsed, so theirs is
  there too). A code instruction's steps are parsed from the handler's
  generated text: their `written` is the generated line, not the use's file's.
  A node a `RETURN` makes: its generated line likewise.
- **Step numbers**: `countStep` stores the number on `PlannedStep`, and the
  builder uses it rather than working it out from `runOrder` (which misses a
  stage only a `MOUNT` needs and orders the icon stage after the target), so
  the plan, the events and `after-step` agree.

### The plan (JSON and text)

- `statements` (was `steps`) in stages and build-end interleaves the steps (as
  now) with the statement points merged in at encoding, in run order; every
  one has the statement object's fields (`when`, `number`, `position`,
  `written`, `decided`, `result`), a step its own as now. Decoding needn't split them back: a
  decoded plan is for reading only (Plan+Decoding.swift:9-13); readers get
  public `PlannedStage.statements` and `Plan.topLevel` (FixtureTests,
  LaunchDocumentAgreementTests, the CLI). The top
  level with a target gets `top-level: {"statements": […]}`.
- `launch.statements` (was `launch.steps`): its nodes as now, with `written`;
  no `when`, `number` or `position` (nothing is built at launch). The launcher reads `launch.json`: rebuilt and
  checked in; `LaunchDocument`'s format stays `/1`.
- Text: a statement that isn't a step in place, as written, with what was
  decided: `IF ${input.edition} == "standard"    # Wrappfile:5, taken`.

### Progress (CLI)

- plain: every line shows `written`; a step's lines as now; a statement worked
  out while planning one line, start and finish together:
  `#- [game -/7] IF … taken`; a `MOUNT` like a step, with dashes.
- tty: an instant one goes straight above the view; a `MOUNT` runs in it.
- json: as every event.

## Review findings (2026-12-13, first review), and what changed

- B1 (keys would change), B2 (the builder never sees them): points, above.
- B3 (watcher-heard `ON` bodies run in the bus): reported by the bus.
- B4 (top level with a target, module top levels): reported, skipped steps not,
  `top-level` in the JSON.
- Field collisions: `result` not `value`; `text` split into `written` (every
  statement) and `planned` (a step's, events only) (Callum).
- Formats: stay `/1`, noted (Callum).
- Swift API fallout: listed above, plus docs/swift-api.md's example and
  docs/extensions/extension-points.md:167.
- Event fixtures' `$only`: `"statement": {"number": {"$not": null}}`, a new
  matcher (Callum), rather than a `step` boolean.
- Plan fixtures: ~154 change (`steps` → `statements`, and the new entries).
  Done by a script that renames the key and inserts
  `{"keyword": K, "when": "planned"}` at the positions the new planner gives, its
  diff reviewed by hand before it's committed.
- Not taken: the reviewer's dash width from the total step count; Callum chose
  the step before's.

## Work

- [x] Terminology pass over docs/ and AGENTS.md (its own commit).
- [x] Spec: states-and-signals.md (events; its `TRIGGER` and `MOUNT` bullets,
      which say they have no events), planning.md (statements, JSON,
      text, `top-level`), cli.md (Progress), swift-api.md, extension-points.md,
      execution-model.md. Written as if always so (AGENTS.md § "Updating the spec").
- [x] Tests/Fixtures/README.md and `JSONSubset`: `{"$not": null}`.
- [x] Spec-first fixtures: a build's statement events (declarations, IF, FOR,
      SET, APP, LAUNCH, MOUNT, a target's top level); a plan's statements.
- [x] Planner: points (order rules above), numbers at `countStep`, top levels,
      `ON` bodies, `ListenerNode` data; JSON encoding, public readers, text.
- [x] Builder and bus: report points, `MOUNT`, `ON` bodies; `BuildEvent`,
      `WrappaError`.
- [x] Launcher: `launch.statements`; rebuild.
- [x] Extension protocol and kit: `statements`, instruction statements; handlers
      and transcripts; docs/extensions/*.
- [x] Fixture migration (scripted, reviewed).
- [x] CLI: labels with dashes; one line for an instant one.
- [ ] `PlannedStep` → `PlannedStatement`, a commit of its own, after.
- [x] Format, revisions, lint, both packages' tests; move this plan.

## Second review (2026-12-13), and what changed

- B1 (`MOUNT` reported before the statements before it), B2 (points moving
  into other stages' `before`), B3 (`TRIGGER`/`LAYER-HINT` never walked):
  § "The plan (internally)", Order.
- S1 (step numbers disagree with `runOrder`): as built, numbers aren't stored at
  `countStep`; `runOrder` instead visits the stages any node it runs needs (a `MOUNT`'s
  too) where the builder builds them, and both the builder and the plan's JSON number
  from it (one source).
- S3 (`written`): `SyntaxTree.lines`; generated text for code steps.
- S4 (the bus): `ListenerNode` gains statement data; planner-run `ON` bodies.
- S6 (decoding): not split back; public readers.
- S7 (where recorded): build run order only.
- S5: the statement's field is `written`; `output` keeps `source` (Callum).
- S2: steps skipped for want of a tree aren't reported, and `skipped` leaves the
  spec's outcomes (Callum).
- Nits: a code instruction's use keeps its nested `steps` key? (→ `statements`,
  for consistency); the label for a top level with a target is `#- [-/-]`
  when it has no steps; a statement at the end of a `LAYER-HINT` body is
  reported before the next step, after the block, as its JSON shows.

## As built (2026-12-13)

- A `TRIGGER`'s and a `LAYER-HINT`'s node takes everything pending into its `before`
  (statements, triggers, arms), so their order holds; `StageLayout` carries a node the
  builder doesn't run's `before` on to the next it does (at every level: a code
  instruction's statements, a `LAYER-HINT`'s body), and what's left to the stage's end
  (`trailing`). A `MOUNT` takes only statements, as the spec puts triggers before the
  step after it. Where there's no tree, a `TRIGGER` keeps no node and takes nothing.
- The plan's JSON numbers steps from `runOrder`, as the builder does.
- A module's top-level statements are reported in the stage of the `USE` that runs them,
  where the run order reaches them (not `stage: null`, as review 2's plan said).
- A `RETURN` that makes a node is reported, and the step it makes too: both are
  statements reached.
- The fixtures: event fixtures migrated by script (`step-*` kinds and keys renamed, a
  steps-only `$only` gaining `"statement": {"number": {"$not": null}}`); plan fixtures by
  a script that dumped each case's plan and inserted `{"keyword": K, "when": "planned"}`
  where it has a statement worked out while planning, then hand-checked; `"steps"` keys
  renamed everywhere but layer-key material (`keyNode`, an unpacker's key), so layer keys
  only change with the revision.

## Code review (2026-12-13), and what changed

Fixed: a `TRIGGER` without a tree dropping pending points; a code instruction's use
reported, and the statements before it listed inside it; `written` missing from launch
statements and execute steps; `decided`/`result` missing from built statements'
`statement-finished`; a no-tree `LAYER-HINT` not listed; an `ON` body's `TRIGGER`
decoded as a node; a restored step's statements reported after the stage it needs; an
unpacker's layer-key field renamed; `of` `null` at a top level with a target (`#- [-/-]`);
`placeNow` set when a stage starts and a `MOUNT` runs; stale wording.

Not done:
- The plain form's `# unpacked by zstd:2` after a step (states-and-signals.md's
  `handled-by` bullet) isn't printed: it wasn't before either.
- The plan's signals' trigger `after-step` comes from the planner's own counter, not
  `runOrder`, so it can disagree with the events' numbers where `runOrder` differs
  from planning order (a stage only a `MOUNT` needs). Unchanged from before.
- `StageLayout` doesn't flatten a `LAYER-HINT` inside a code instruction's statements,
  which can't occur (a handler's answer may hold only ADD, RUN, EDIT, START, STOP, WAIT,
  MOUNT, UNMOUNT, TRIGGER, APP).
