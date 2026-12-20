# Top-level `FROM`

Status: implemented 2026-12-20 (commits fe1d9b0f to the docs review's fix-up).
Reviewed 2026-12-20. Decisions taken on 2026-12-20 on the
decisions page (https://claude.ai/artifact/QWWYSNyduqLbC1WG5ATuNG); the
review's findings are folded in below, and its open questions answered by
Callum the same day.

## Goal

A `FROM <stage>` statement at the top level builds the default build (the
top level, one implicit stage) on a stage's tree instead of an empty one.
The top level is one stage, so `FROM` is written there at most once; a file
that needs several stages uses `STAGE`. This is the only change in
behaviour. The Guide page `docs/guide/concepts/stages-and-from.md` was
drafted by Callum ahead of it.

## Rules (Reference first)

- **Once, at the top level, outside every block.** In a stage's body or a
  block it's `wrong-context` (an existing id); written twice, `from-twice`.
- **Above the first step**, where a step is what
  [cli.md § "The style"](../../../docs/cli.md#the-style) already counts as
  one for `fmt`: the steps, `START`, `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`, a
  code instruction's use with an execute step, and a block (`IF`, `FOR`,
  `LAYER-HINT`, a block handler's use) holding any of them, and
  `ON BUILD END`, whose body holds steps. Below one, it's
  `from-below-step`. `USE`, declarations, `SET`, `IF`s of no steps, `APP`
  and `LAUNCH` may come before it; they can't read what the stage declares.
- **The stage runs at `FROM`**, and sees the top level as it stands there,
  as a stage a top-level step needs runs at that step and sees the top level
  as it stands there. A stage reading a top-level declaration below `FROM`
  is the existing read-below-its-declaration error, whether or not a target
  is given; that covers `--target <the FROM stage>` too.
- **With `--target`, `FROM` is skipped** as a step is, so the stage isn't
  built for it and no stage starts from it. A non-step top-level statement
  (a declaration, `SET`, `IF`'s condition, `APP`, `LAUNCH`, a top-level
  `ON`) reading a name that only `FROM` provides is `read-only-through-from`,
  whether or not a target is given, as the same file can be built either
  way; a step may read one. A top-level use of an instruction or other
  handler that only the `FROM` stage registers is parsed with the stage's
  registrations (known when planned, with no build) and, with a target,
  skipped whole, as a step is.
- **A path as well as a stage**, by `STAGE … FROM`'s rule: a `/` makes it a
  path, allowed as any path outside the app is; a value may give a path,
  never a stage's name.
- **A top level of `FROM` and no step is buildable**: `FROM bass` alone makes
  `bass` the default build. `nothing-to-build`'s fix suggests it.
- **Records (`APP`, `LAUNCH`) combine in the run order**: the stage's are
  applied where `FROM` is reached, so a top-level `APP` above `FROM` is under
  the stage's and one below is over it (values win, entitlements add up, a
  later launch wins). `STAGE … FROM` already behaves this way, as its `FROM`
  is always first; the Reference states it as run order for both.
- **A `lint` warning, `overridden-by-from`**, for a top-level `APP` value
  or `LAUNCH` written above `FROM` that the stage's `APP` or `LAUNCH`
  replaces, as the top of a file is their usual place and they would
  otherwise lose silently.
- **A module's top level may have one**, for its own default build only:
  skipped when the module is `USE`d, and reported by `module-top-level-step`
  as its steps are, its fix text offering `FROM` as well as
  `STAGE … FROM`.
- **What the top level inherits through it**: the stage's tree,
  declarations, registrations, records and `ON BUILD END` blocks, as
  `STAGE … FROM` passes on
  ([blocks-and-scope.md § "Inherited scope"](../../../docs/wrapp/blocks-and-scope.md#inherited-scope)).
  Its states are the one shared handle as ever, so a top-level step reads
  what the stage's last `SET` left.
- **`fmt` moves every stage above `FROM`**, as a Dockerfile's stages come
  before its last `FROM`; with no `FROM`, above the first step, as now.
- **A custom instruction named `FROM`** is shadowed at the top level, so
  `REGISTER INSTRUCTION FROM` gets `name-of-another-context`'s warning.

## Work

1. **Reference docs**
   - `docs/wrapp/instructions.md`: a `## FROM` section (synopsis, examples,
     Good to know, Full rules, Docker callout: Docker's final `FROM`, Errors
     table); `STAGE` links to it, and its "With no `--target`, the top level
     is itself the one thing built" is reworded; § `APP` and § `LAUNCH`
     (the last one a stage reaches wins, inherited through `FROM`) state run
     order; § `REGISTER INSTRUCTION`'s shadowed names; the summary table of
     instructions.
   - `docs/wrapp/blocks-and-scope.md § "The top level"` (its "can't build
     on a stage", line ~549) and § "Inherited scope".
   - `docs/execution-model.md § "The top level and the tree"` / "With a
     target" / "Without one" / "A module's top level".
   - `docs/wrapp/states-and-signals.md § "The run order"`: the `FROM` stage
     in it.
   - `docs/check-ids.md`: `from-twice`, `from-below-step`,
     `read-only-through-from`, `overridden-by-from`, each with a failing
     `.wap` example (`<!-- expect: … -->`) and its fix; `wrong-context`'s
     list; `nothing-to-build`'s and `module-top-level-step`'s fixes.
   - `docs/building/planning.md § stages`: the default build's entry (name
     `null`) has a non-null `from`, the `FROM` stage listed before it; with a
     target, the skipped `FROM` isn't in `top-level`.
   - `docs/building/layers.md`: the top level's first step's key has the
     stage's last key as parent, or a path's fingerprint.
   - `docs/cli.md`: what `lint` checks; `fmt`'s style (stages above `FROM`).
   - `docs/glossary.md`: "Default build" (no longer "from an empty tree",
     line ~225), "Run order" (~547), "Top level".
   - `docs/wrapp/overview.md`, `docs/modules/overview.md`,
     `docs/language-support.md` (`FROM` as a top-level keyword).
2. **Spec-first fixtures** (`Tests/Fixtures/`), each citing its rule, in a
   pass of their own:
   - the default build from a stage, a module's stage, a path, a value
     giving a path; a `FROM`-only top level;
   - the stage run at `FROM`: a stage reading a top-level declaration below
     `FROM` (an error), and the same file with `--target <the FROM stage>`;
   - a top-level step reading a state the `FROM` stage `SET`;
   - `ON BUILD END` inherited through a top-level `FROM` (the Notepad++
     case);
   - records combining in the run order, and `overridden-by-from`;
   - with `--target`: `FROM` skipped, `read-only-through-from`;
   - with `--target`: a top-level use of an instruction only the `FROM`
     stage registers, parsed and skipped;
   - `wrong-context` (in a stage, in a block), `from-twice`,
     `from-below-step` (incl. an `IF` holding a step, and `ON BUILD END`);
   - a module's top-level `FROM`;
   - `fmt` placing stages above `FROM`;
   - the plan JSON's `from` for the default build; a layer restored across
     `FROM`;
   - highlighting spans and the grammar.
3. **Code**
   - Parsing: `FROM` as a top-level keyword
     (`Sources/WrappaPlanner/Language/Keywords+Blocks.swift`); the binder,
     where `STAGE`'s `FROM` is a connective (`Binding/Binder+Slots.swift`
     ~182).
   - Planner: `Stages/StageGraph.swift` (`from` read only from `STAGE`
     lines today; it drives cycles and the run order),
     `Stages/Planning+Stages.swift` (the default build, `nothing-to-build`
     ~313), `Stages/Planning+ScopeCheck.swift` (the new checks),
     `Signals/Planning+BuildEnd.swift` (`inheritSignals`, end blocks),
     records' combining, the plan's JSON encoding, layer keys.
   - `fmt`: `Formatter.swift` (stages above `FROM`),
     `Formatting/LineWriter.swift` (~328: upper-cases `FROM` only after
     `STAGE`).
   - The highlighter, the TextMate grammar (`x-wrapp-keywords` gains
     `FROM`; `Scripts/rebuild-grammar`), the LSP if it lists keywords.
4. **Examples** (Callum's request: a file with one stage uses the top level
   with `FROM`, unless there's a good reason to keep `STAGE`):
   - `examples/putty/app.wap`: `STAGE putty FROM wine::macfixes-11.23-build4`
     becomes top-level `FROM wine::macfixes-11.23-build4`; its README's
     command loses `--target putty`.
   - `examples/notepad-plus-plus/app.wap`: the same; its `ON BUILD END` is
     allowed at the top level; README loses `--target notepad-plus-plus`.
   - `examples/beneath-a-steel-sky/app.wap`: unchanged (Callum reverted the
     draft stages).
   - No other example has a stage. Neither of the two has a reason to keep
     `STAGE`: no `stage://` reads, no second variant. Neither reads a name
     only the stage gives: the wine module registers its runner, mount
     types and instructions at its own top level
     (`Modules/wine/wine.wap`), not in its `macfixes-*` stages.
   - Docs that embed them (`<!-- example: … -->`, checked equal by
     `DocExampleTests`) change with them: `docs/guide/examples.md`,
     `docs/guide/start/windows-program.md` (the tutorial gets simpler: no
     stage to name, no `--target`; its "`STAGE putty` names the stage you're
     writing" passage is rewritten around `FROM`).
   - Guide pages showing the same one-stage pattern, kept consistent with
     the examples (agreed with Callum): `how-to/windows-installer.md`,
     `how-to/edit-settings.md`, `how-to/stop-a-hanging-installer.md`,
     `how-to/show-progress.md`, `how-to/share-steps-with-modules.md`
     (`STAGE game FROM scummvm::engine`), `concepts/signals.md`,
     `concepts/modules.md`; their `--target` commands too.
   - `docs/guide/concepts/for-docker-users.md`: a row for Docker's final
     `FROM`.
   - The home page: `website/src/components/home/features/WindowsPrograms.astro`
     shows `STAGE notepad-plus-plus FROM …`.
   - Reference examples that are about `STAGE` itself keep it.
5. **The Guide page** `docs/guide/concepts/stages-and-from.md`: Callum's
   draft plus the review fixes (typos, a `USE` above the module `FROM`
   example, the default build explained again, the `stage://` TODO answered
   from the Reference, "A common mistake" offering `FROM`, the Docker
   callout's place). Renamed to `docs/guide/concepts/stages.md`, its links
   fixed: `website/astro.config.mjs` (sidebar; no redirect, as wrappa is
   unreleased), `docs/guide/concepts/how-wrappa-works.md`,
   `docs/guide/concepts/app-bundles-and-paths.md`, AGENTS.md's docs/guide
   row ("stages and `FROM`").
6. **Finish**: `editors/grammar/tests/expected-spans.json` regenerated
   (`Scripts/rebuild-grammar`) after every guide block's edit, not only the
   rename; `Scripts/check --record-signals`, `Scripts/check-docs`,
   `Scripts/build-website`; this plan moved to `docs/historical-plans/`.

## Decided without Callum

- **A stage never sees what the top level's `FROM` passes on** (2026-12-20,
  from the spec review). Without a target, a stage a step below `FROM`
  needs could otherwise read the `FROM` stage's names, and with a target
  couldn't. The other option was to extend `read-only-through-from` to such
  a stage; keeping every stage's view the same with or without a target was
  simpler and needs no new check (it's `undeclared-name`).
- **`ON BUILD END`, `TRIGGER` and a `USE`'s params count as statements that
  take effect with a target** for `read-only-through-from`: a top-level
  `ON BUILD END`'s steps are the target's end steps
  (`Tests/Fixtures/plan/sig-plan-build-end-order`).
- **A `REGISTER` block's body and `FOR`'s list are restricted too** (2026-12-20,
  from the code review): a top-level handler registered below `FROM` may be
  used in a stage, and a `FOR`'s list is read with a target. Both added to the
  spec's list and `read-only-through-from`.
- **Known gap, left for later: reads through handles.** A top-level statement
  that takes effect with a target and uses a signal, store or lock handle only
  the `FROM` stage declares (`TRIGGER s`, `MOUNT store`) is reported only where
  the handle is read as `${…}`; the handle-taking forms aren't checked against
  `fromOnly`. Planning with a target still fails on them (undeclared), so it's
  a late error, not a wrong build.
  *(Post-implementation, 2026-12-20, Claude at Callum's request: closed. The
  planner now reports `read-only-through-from` where it resolves a signal,
  store, lock or handle param named by such a statement.)*

## Outcome

- Built as planned. The code review's fixes and the docs review's are in
  their own commits.
- Two guide examples keep a `STAGE` built `FROM` a Wine version: the
  hanging-installer how-to and the signals concept. Each declares a watcher
  that reads the tree, which can't be at the top level
  (`top-level-watcher-reads-tree`). The how-to's complete example ends with
  `FROM notepad-plus-plus`, so it builds with no `--target`.
- On Callum's request during the run, every "Coming from Docker?" callout
  became "Familiar with Docker?".
- Known gap, left for later: reads through handles (see Decided without
  Callum).
