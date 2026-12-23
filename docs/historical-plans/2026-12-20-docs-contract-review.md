# Docs as the contract, code as the truth for the rest

Date: 2026-12-20. Status: implemented 2026-12-24 (f2e41f59 on main, then branch
`docs-contract`). Critically reviewed 2026-12-20 and its subplan 2026-12-23, both folded in
below. What was decided while doing it is at the end. The `.local/` files it names (the
audit's tables, the subplan) were working notes and aren't in the repository.

## Why

wrappa is built, and the docs-first process that served building it roughly doubled the
cost of each change: every behaviour, public or not, was stated in `docs/` first, fixtures
written in a pass of their own, and prose, schemas and fixtures kept in step. Agreed with
Callum (2026-12-20), now in AGENTS.md § "Docs and code":

1. **Public contracts are documented before or with the code.** When docs and code disagree
   it's a bug, and which is wrong is decided; the code doesn't win by default.
2. **Internal behaviour: the code is the truth.** Docs explain it where that helps.
3. **Tests are written with the code.** A spec-first pass is for a new public format or a
   redesign.
4. **Tests cite the docs only for a stated requirement.**

This plan brings the existing docs into line, and adds a high-level architecture overview
(Callum: keep docs that describe the architecture at a high level; cut most of the docs of
lower-level internal behaviour).

## Skills to use

Every phase that writes or judges docs uses the `wrappa-docs` skill (with `diataxis`), and
`humanizer` for the line-by-line pass on prose written or changed. A subagent given part of
this work loads all three first.

## Scope: proportionate, not a full audit

The review found the Reference already written at contract level almost everywhere (a
keyword sweep for internals finds nothing in syntax, types, value-expressions, paths,
states-and-signals or processes-and-mounts). The value is in a few places, so the plan
works on those. Every page still goes through the sitemap (phase 1b): readability,
not refactoring cost, decides its shape (see "What decides"). Expected shrink: 15–18% of the Reference's ~180k words.

The targeted work:

1. The architecture overview, with Mermaid diagrams (new pages, touch no cited text).
2. implementation-notes.md frozen, then split up (nothing deleted).
3. Duplication removed: instructions.md against its topic docs; the handlers' docs.
4. Internal mechanics cut (wine.md, isolation.md, layers.md, stores.md, app-runtime.md,
   caching.md): the docs get lighter, not just tidier (Callum: cut docs that add nothing
   or confuse, for a lighter codebase to work with).
5. Checks that keep docs and code from drifting.

Every other doc gets only the scripted inventory (phase 2) and whatever it flags.

## What decides

**The most readable docs, structured in the most user-friendly way, win over refactoring
cost** (Callum, 2026-12-20). Citation churn, renames and moved files are scripted costs,
never a reason to keep a worse structure.

## Cost

Be as efficient as possible without much lowering the likely quality (Callum, 2026-12-20):

- **Scripts before agents.** The inventory, citation counts, Guide links, re-pointing
  citations, the word ledger and every check are scripts; agents only judge.
- **One agent per group, not per doc**, and each agent's brief carries the reader journeys
  and the agreed sitemap, so it doesn't rediscover them.
- **One reading serves several purposes.** The audit agent for a group also does the
  build-output handover's read-against-the-code for that group, and notes diagram spots.
- **Judgement on the strongest model; mechanical edits on a cheaper one** (moving agreed
  text, re-pointing by a table, applying a decided rename), each checked by the tests.
- **Review where it pays.** One critical review of the subplan (where mistakes are cheap to
  fix); verification of the audit samples rows (every cut, ~10% of the rest), not all.
- **The final read-through covers only pages that changed substantially**, one agent per
  site topic, reading as that topic's reader; unchanged or lightly changed pages are left.
- **Checks scale with the change**: per commit the doc tests (seconds); per group the
  website build; the full `Scripts/check` once at the end.

## Where things go

- **Contract:** stays in the Reference, visible or in its section's "Full rules".
- **Internal mechanics:** cut by default, cited or not (Callum, 2026-12-20: collapsing
  isn't the default; the point is fewer docs to work with). A test of internal behaviour
  then cites nothing, or the code comment or contributor page that explains it (rule 4).
  Moved, not cut, only where a contributor would otherwise have to rediscover it (a
  spike's finding, a decision's only record). Collapsed (kept, in a `<details>` beside
  the contract it explains) where it's genuinely useful to a reader of that page, judged
  case by case, not as a way to avoid cutting.
- **Internal material a contributor needs** (spike findings, testing notes, how a part
  works): contributor pages in `docs/`, in the site's Architecture topic
  (`docs/architecture.md` and, where a part needs more, `docs/internals/<part>.md`, plus a
  testing page). A test may cite these for the reason behind internal behaviour (AGENTS.md
  § "Citing the documentation" updated to say so).
- **One function's reasons:** a code comment.
- **DocC:** only a public library's contract (`WineKit`, `WrappaExtensionKit`, …), not
  internals. DocC is published under `/api/` for third-party callers, most internal targets
  (`WrappaExecutor`, `DiskImages`, the planner, the launcher) have no catalog, and
  `DocExamples` doesn't parse DocC's blocks.
- **Explanation** (one Diátaxis kind per page): for authors, the Guide's concept page; for
  contributors, the Architecture topic.

## Callum's calibration (2026-12-20)

What he wants to be asked about: changes to what a `.wap` author or caller can rely on,
deleting a doc or a topic, contradicting something he decided, a close call. Specifically:

- `goals-and-principles.md`: wording that keeps the meaning is mine; meaning changes, ask.
- Renaming cited headings: mine when there's a good case (no one reads the docs yet).
- Lock records', stores' folders', caches' details: not contracts yet; mine.
- The pretty build output: described, not specified; mine.
- Code that breaks a clear contract: fixed by me when it looks accidental; raised when it
  looks deliberate.
- JSON formats: prose keeps every field's meaning; the schema holds types and
  requiredness, no per-field descriptions; fixtures checked against it.
- Still to ask: deleting a whole doc or topic, where wine.md's internals go, changing a
  contract to match the code, removing his own open questions.

## Decisions to ask Callum now (the audit can't change them)

On the sitemap's decision-review page (phase 1b), before phase 2:

1. **Handlers' docs**, decided by what a handler author reads, not by the 283 citations.
   (a) Fold executable-handlers.md into extension-points.md (the `.wap` side) and
   extension-protocol.md (the wire); (b) keep it as the one page on writing a handler
   program (what it's asked when, what it may reach), its duplicated rules replaced by
   links (e.g. § "In a launch" restates extension-protocol § "At launch"). The subplan
   recommends after reading the three as an author would.
2. **caching.md and layers.md.** Leaning: trim both to their promises, then merge into one
   page of what a build keeps (layers.md's content its main part, the download cache a
   section; layers.md has 161 citations, caching.md 26, re-pointed by script). The review
   leaned "keep separate" to save citation churn; with cutting the default and renames
   allowed, one short page is lighter.
3. **wine.md's internals.** Only 10–15% is truly internal (packing's `hdiutil`/`ULFO`
   steps, format migration, launch recovery, the record's lock and compare-and-set, the
   save watch, the window server's sandbox rules). Shadows, registry layers' semantics and
   per-session/per-Mac keys are contract (the Guide relies on Shadows) and stay. Leaning:
   cut the mechanics, moving to `docs/internals/wine.md` only what a contributor would
   otherwise rediscover the hard way (why the window server's rules are as they are).
4. **implementation-notes.md published?** It is today, with "Agreed, Callum, …" markers that
   writing-docs.md § "Kept out of published pages" forbids. Leaning: after the split it
   holds only open ideas; unpublish it (contributor-only, like writing-docs.md), so its
   markers are fine.
5. **`docs/internals/`** beside the overview (agreed home: `docs/architecture.md` in the
   site's Architecture topic), for parts that need more than the overview gives.

## Handed over from build-output's M7

Build-output's M7 checks only that the contracts it changed are right (the events' and
the plan's formats, the events' schema, cli.md's output options). The rest of M1's doc
list was left to this plan on purpose, so it must be covered here, not assumed done:

- [ ] **M1's doc list, read whole against the built code**, as part of phase 2's audit
      for each doc it touches: cli.md § "Progress" and its subsections, swift-api.md §
      "The builder's events", planning.md § "Its schema" and its subsections, layers.md
      (§ "Why a step ran", § "Statements unchanged since an earlier build"), caching.md,
      stores.md (the lock's `name`), glossary.md (Detail level, Run, Run key), the Guide's
      progress how-to (`guide/how-to/show-progress.md`) and the other Guide pages M1
      changed, implementation-notes' build-output notes.
- [ ] **Stale wording from the old shapes** (`statement-started`, `stage-*`, `installed`,
      `number`, `via`, `written`, `when`, `after-step` as a step number) anywhere in
      `docs/`, fixtures' `about` texts and citations, by a grep first, then by reading.
- [ ] **cli.md's description of the pretty table** rewritten as a description, not a
      character-level spec (Callum's calibration), and its length cut to what a user needs.
- [ ] **The build-output notes in implementation-notes.md** (the build's output from its
      events, run keys, `wrappa replay`) moved per phase 4, not deleted.
- [ ] **The nine launcher/values citations** of planning.md § "Its schema" (if build-output
      hasn't re-pointed them with a launcher rebuild by then).

Check before starting: build-output's run log section says what M7 did and didn't do.

## The agreed sitemap (Callum, 2026-12-20)

Callum accepted every recommendation on the "Docs sitemap review" page
(https://claude.ai/artifact/4gdAtKA6TTxqW3e1Qtfhmy; source: the cards in
`docs-audit/sitemap-decisions.json`; reasons and journeys in `docs-audit/1b-*.md`):

1. **Handlers**: executable-handlers.md kept as "Writing a handler program" (lifecycle,
   reach, calls); its per-point sections folded into extension-points and the protocol;
   § "WrappaExtensionKit" a page of its own, "Writing a handler in Swift".
2. **caching.md + layers.md** trimmed to their promises and merged into
   `building/what-builds-keep.md`, "What a build keeps"; mechanics to internals/building.
3. **wine.md's internals** (~30%, ~4,650 words, not 10–15%): cut; ~1,600 words (and
   HostMode's ~250) moved to `docs/internals/wine.md`; each cut leaves its promise.
4. **implementation-notes.md** frozen, split, and what's left unpublished as `docs/ideas.md`.
5. **Architecture topic**: `architecture.md`, `testing.md`, and a page per part in
   `docs/internals/` (building, sandbox-and-processes, handlers, launcher, wine,
   language-tools); architecture-glossary.md folded into architecture.md and deleted.
6. **instructions.md** split into `wrapp/instructions/<name>.md` (33 pages) with an index;
   input.md merged into INPUT, states-and-signals § "Declaring a signal" into SIGNAL,
   stores.md's sharing and key rules into STORE, types § "REGISTER KIND" into REGISTER.
7. **One home per rule**: an instruction's page owns its rules; topic pages own the rules
   that span instructions and link; Errors tables are indexes whose ids link to
   check-ids.md, and topic pages drop theirs.
8. **Sidebar moves**: syntax.md and execution-model.md to Reference › Wrapp; isolation.md
   to Reference › Building (its handlers' sandbox to "Writing a handler program").
9. **modules/overview.md** ("Modules") lands the Creating Modules & Extensions topic;
   Reference › Modules becomes "Core modules" (wine, rosetta).
10. **extension-protocol.md** split in three: messages and processes; what wrappa asks;
    what a handler needs and asks for. Examples beside their actions.
11. **wine.md** split into five pages: the module, the prefix, running programs, paths
    drives and links, the registry.
12. **stores.md** gains H2s; internals cut; the file-level lock protocol and `store.json`
    go to `docs/internals/building.md` (Callum, 2026-12-20: not a contract; a launcher of
    one's own uses WrappaRuntime).
13. **"A launcher of your own"** (`docs/own-launcher.md`, Library API topic) merges
    app-runtime § "Another executable" and swift-api § "WrappaRuntime", and says locks and
    stores are taken through WrappaRuntime; swift-api gains
    § "Requirements".
14. **Formats**: CLI Reference › Formats, `docs/formats/plan.md` and `docs/formats/events.md`.
15. **cli.md**: an overview plus `docs/cli/<command>.md`, each with the generated usage
    block and a hand-written body; "What it checks" a linking summary; the pretty table a
    ~900-word description; Signing's mechanics out.
16. **DocC**: *Architecture* deleted (a line linking architecture.md); *The build
    pipeline* folded into *Integrating wrappa*; HostMode trimmed to the caller's contract.
17. **glossary.md**: summary table dropped, entries a definition and a link, grouped
    under area H2s if needed; **check-ids.md** one page grouped by area, "Raised by" links.
18. **"Not decided yet"** sections moved to ideas.md word for word; author-facing limits
    become "Not yet supported" callouts.
19. **The bundle of small changes** (the page's last card) agreed as listed.

### Decided since (2026-12-20 to 12-23)

- **store.json and the lock protocol** (Callum): a launcher of one's own takes locks and
  opens stores through WrappaRuntime; the file-level protocol and `store.json` go to
  `docs/internals/building.md` (items 12, 13 above say so).
- **"node" in the plan's format** (Callum): formats/plan.md keeps the format's term and
  links it to its definition (architecture.md § "Terms", the architecture glossary folded
  in); AGENTS.md § "Words" gets that exception.
- **Docs that promise what the code lacks** (Callum, from verify-c.md):
  - the lint warning for a launch `ON` reading a state above the `ON` that sets it:
    **implemented** (check id, check-ids.md section, test), in a `feat(lint)` commit;
  - an unread `PARAM` warning: **dropped** from cli.md and value-expressions.md;
  - a file needing a newer wrappa: the docs say an older wrappa can't know which version
    added something, so it reports it can't support the file and wrappa needs updating
    (the error's wording checked against that, fixed in code if needed).
- **A custom instruction named like a core one** (Callum, 2026-12-23): an **error** wherever
  the core instruction would be used (so an update adding a core instruction never quietly
  runs different steps); a warning (`name-of-another-context`) only where the core one
  isn't taken. Code, REGISTER INSTRUCTION's rules and check-ids change; a `feat(lint)` commit.
- **`APP --icon` not an `.icns`** (Callum, 2026-12-23): a **warning**, never an error; the
  docs say when the icon is checked (on the Mac: when planned; in the app: at build).
- Mine: `file-missing` added to ADD's and APP's Errors tables
  and check-ids.md's "Reported for"; LOCK gains `bad-store-key` and
  `store-key-no-dot`; REGISTER's page says it can't sit inside `IF`, a loop or `TRY`;
  cli/lint.md keeps `lint`'s own behaviours (both Macs, inputs, handler phases, unchecked
  uses, the `.wap` suffix warning); glossary's "Run key" entry dropped (internals).

### The subplan's review (2026-12-23), folded in

A fresh agent reviewed the subplan (`docs-audit/subplan-review.md`, 15 findings). Taken:
- **Each group leaves the site and tests green**: a group's commit updates the sidebar,
  `sync-docs.mjs`, docs/README.md and the tests that open doc paths (SpecAgreementTests,
  KeywordTableTests, CLIDocAgreementTests, GoldenEventsTests, EventsSchema) for its own
  pages; step 6 only tidies what's left.
- **Launcher, core modules and builder revisions**: each group re-points its citations
  under `Sources/` and `Modules/` in one commit, then runs plain `Scripts/regenerate`
  (not just `grammar`) and the revision staleness tests.
- **Phase 5's forbidden-marker check and check-id agreement run first** (step 0), so the
  moves are checked as they land.
- **An anchor map** from the tables (old page#anchor → new page#anchor) re-points the ~500
  links between docs in each move's commit; `.swiftlint.yml` and `.github/workflows/`
  citations re-pointed with them.
- **Citations by claim, cheaply**: collapse and whole merges count as by table. For a
  trim, a before/after diff of the section flags only citations whose claim, test name or
  fixture `about` matches removed text. A heading kept on two pages (stores.md's lock
  section and its internals copy) gets a distinct name on the internals page, and every
  citation of it is read.
- **Trims never verified** (146 rows): each group's diff is reviewed by a fresh agent for
  lost contract text before it's committed; every trim over 100 words out gets a
  `leaves` from its mover.
- **SpecAgreementTests' synopsis**: an instruction page's synopsis stays its first fenced
  block (INPUT's merge puts input.md's example after it); the wrappa-docs skill's template
  shows the synopsis first.
- **Published URLs**: the schema files keep their URLs (`/building/wrappa-events-1.schema.json`,
  its `$id`); check-ids.md's page and anchors don't change (the v0.2.0 CLI and LSP link them).
- **cli.md § "Progress"** keeps "Reporters" and "Failures in the table" as headings (machine-
  facing promises). The CLI's per-command usage block is generated at site build (as the
  CLI reference is today), not checked in (mine).
- Rows fixed: stores' lock rows follow the WrappaRuntime decision; glossary "Run key"
  dropped; architecture-glossary destinations → architecture.md; "A launch's nodes"
  links "node"; out-of-date "uncommitted"/"after the merge" notes cleared.

## Phases

### 0. Sequencing

Implemented by a session of its own, which starts only on the go-ahead of the session
running the build-output plan, given once `build-output` is merged into `main` (Callum,
2026-12-20). Before starting, check that `main` holds the merge. The instruction-renames
plan isn't a prerequisite (Callum hasn't decided on it); if it lands later, it renames
whatever pages this plan produced.

### 1. The rules: done (f2e41f59), with leftovers

- [x] AGENTS.md "Docs and code"; tests with the code; writing-docs.md, documentation-tooling.md,
      the fixtures' README; the wrappa-docs skill (local).
- [ ] Leftovers, once decision 4 is answered: AGENTS.md § "Citing the documentation" (cite
      contributor pages for a reason, not "agreed implementation notes"); § "Maintenance"'s
      "an idea goes in implementation-notes, marked idea, leaning or agreed"; the docs
      table's implementation-notes row; writing-docs.md's matching line.

### 1b. The site's structure, from the readers' side (Callum reviews before anything else)

- [ ] **Reader journeys**: for each reader (a `.wap` author, someone running the CLI, an
      extension author, a Swift caller, a contributor), what they look for, in what order,
      and where they'd expect it; where today's pages fail them (too long, split across
      pages, buried, duplicated, misnamed).
- [ ] **A proposed sitemap**: every page with its title, reader, Diátaxis kind and topic;
      the sidebar per topic; what each existing page becomes (kept, split, merged,
      renamed, cut). Starting points, to confirm or drop:
  - `instructions.md` (25k words, 31 instructions) split into a page per instruction
    (`docs/wrapp/instructions/<name>.md`), each its own sidebar entry and search result;
  - `wine.md` (15.5k) as a small wine module section: overview, running programs, drives
    and links, the registry, the prefix;
  - `extension-protocol.md` (14.8k) maybe split into messages, actions and the handler's
    requests;
  - the handlers' three pages titled by reader ("Extension points", "Writing a handler
    program", "The protocol"), or folded;
  - `caching.md` and `layers.md` merged into one page of what a build keeps;
  - `docs/architecture.md` and `docs/internals/` in the Architecture topic;
    implementation-notes unpublished;
  - `check-ids.md` stays one page (reached by anchor from an error).
- [ ] **One home per rule, by where a reader looks**: everything about one instruction on
      its page (options, rules, errors; each Errors table once, there); a topic doc
      (stores, signals, processes, stages) explains how instructions work together and
      links to them, never restating their rules.
- [ ] **Callum reviews the sitemap** on a decision-review page (each page change a card, the
      reader journeys as context) **before phase 2 starts**. The decisions above (handlers,
      caching, wine, implementation-notes) are asked on the same page. Nothing is split,
      merged or cut until he's answered; the audit then moves content into the agreed
      sitemap rather than tidying today's pages.

### 2. Inventory (scripted) and a short audit

- [ ] **Extend `CitationTests`' scan first** to `Modules/` (wine.wap cites wine.md),
      `Scripts/`, `website/scripts/`, `cli/Sources/`, `cli/Tools/` and `editors/`, so
      re-pointing later sees every citation.
- [ ] **A script** (`.local/tools/docs-inventory.py`, kept for phase 4) writes, per doc, a
      machine-readable table of every heading: anchor, words, citation count (JSON-aware:
      fixtures' `case.json` escape quotes, `§ \"ADD\"`; a naive grep finds 390 of
      instructions.md's 844), the citing tests by name, inbound Guide links and inbound doc
      links. Output: `.local/plans/in-progress/docs-audit/<doc>.json`.
- [ ] **Subagents fill in only fate and destination** for the targeted docs (instructions.md
      and its topic docs, the handlers' three, implementation-notes, wine, isolation,
      layers, caching, stores, app-runtime, documentation-tooling, cli's build section,
      planning's JSON). Fates: keep, collapse, move (where), merge (into what), cut. Each
      records which Guide sentences lean on a rule it collapses or cuts (a Guide page never
      states a rule the Reference doesn't).
- [ ] For each duplicated rule, the winning copy is the one where a reader looks for it
      (citation counts don't decide).
- [ ] Not in the mandate: checking every sentence against the code. Stale text found along
      the way is listed and fixed in separate `fix:`/`docs:` commits after the moves.
- [ ] Verification: a script confirms every heading appears in its table; a second agent
      checks every cut/move/merge row and ~10% of keep/collapse rows against the docs and
      code; a word ledger per doc (removed = moved + collapsed + cut).

### 3. The subplan, its review, decisions

- [ ] From the tables, a subplan of every change (`.local/plans/in-progress/docs-contract-changes.md`):
      per section its fate, its citations and how each is re-pointed by claim (trimming or
      de-duplicating leaves citations resolving to text that no longer states the claim,
      which `CitationTests` can't see).
- [ ] A critical review of the subplan by a fresh agent (given the subplan, the tables and
      the docs, not my conclusions). Sensible findings folded in; the rest answered.
- [ ] A decision-review page only for what meets Callum's bar and wasn't asked above.

### 3a. The architecture overview and diagrams (any time)

- [ ] **`docs/architecture.md`** (Architecture topic; explanation; ~1,500–2,500 words):
      who uses wrappa (CLI user, Swift caller, handler author, the person opening an app);
      the monorepo's parts; the processes (the CLI or a caller, sandboxed steps, the handler
      pool, the launcher); the targets by half (builder, launcher, both); two sequences, a
      build (parser → planner → plan JSON → builder and its events → the app) and a launch
      (`launch.json` → launcher → handlers); what's on disk where (layer cache, download
      cache, stores, sessions, the app); a "to change X, start in Y" table. Links to code,
      to DocC for the public libraries, and to `docs/internals/` pages.
- [ ] **The target diagram generated**: a `Scripts/rebuild-…` turns `swift package
      dump-package` into the page's Mermaid block, with a staleness test (as the launcher's);
      at least a test that every `Package.swift` target is named on the page. Then the
      other lists of targets shrink to links: AGENTS.md's `Sources/` row,
      implementation-notes § "The package's layers" (folded in), `Wrappa.docc`'s
      *Architecture* (its diagram already stale) and *The build pipeline*, which keep only
      the library's own view.
- [ ] **Mermaid**: check `astro-mermaid` against Astro 7.5 and Starlight 0.43 first (it isn't
      installed); listed before Starlight in `astro.config.mjs`; follows light and dark.
      GitHub renders ```` ```mermaid ```` natively; DocC doesn't (a DocC article links to the
      page). Client-side rendering can't be checked statically, so a Node check parses every
      `mermaid` block (mermaid under jsdom) in `Scripts/build-website`; fallback
      `rehype-mermaid` at build time. Small trees and file layouts stay `text`.
- [ ] **Where diagrams help most**: the two sequences and the process model (overview);
      registry layers' stack, compose and split (wine.md); who shares a store; signal arming
      and the run order; what goes into a layer key. The Guide's concept pages (layers,
      stores, signals) too, where a picture teaches more than in the Reference.
- [ ] writing-docs.md § "Diagrams" and the wrappa-docs skill: when to draw one, Mermaid only.
- [ ] Row in docs/README.md's docs table; documentation-tooling.md § "Single sources";
      `sync-docs.mjs`; `astro.config.mjs`.

### 4. The refactor

First:

- [ ] **Freeze a copy of implementation-notes.md** in `docs/historical-plans/` (exempt, costs
      nothing), then move its notes, never delete: the package's layers → the overview;
      testing notes → a testing page; spike findings (sandbox profile, process containment,
      disk images, Wine shutdown, the handler socket, the launcher's windows) →
      `docs/internals/`; open ideas stay. Notes a plan settled still move where they're the
      only record: § "Risks the spec review found" (process containment's design;
      `sandbox-exec` can't run inside a sandbox), § "Run keys" (how `unchanged` is
      computed), § "`wrappa replay`" (the only spec of a hidden command).
- [ ] **A caller-facing limitation found only there goes into swift-api.md**: a sandboxed app
      using the library can't build (`sandbox-exec` can't run inside a sandbox).

Then doc by doc, in groups, each a commit (`docs: …` or `docs(spec): …`):

- [ ] Collapse, move, merge or cut per the subplan. A trimmed or merged section keeps the
      Reference shape (what it does, example, options, "Good to know", "Full rules",
      "Errors"); an instruction's synopsis stays its first fenced block (`SpecAgreementTests`).
- [ ] De-duplicate: `STORE`'s Full rules and Errors (9 of 11 rows repeat stores.md),
      `SIGNAL`'s (repeat states-and-signals § "Declaring a signal" and § "Arming a signal"),
      `START`/processes-and-mounts, executable-handlers against the protocol.
- [ ] Re-point citations by claim, by script from the tables where 1:1.
- [ ] Moved text keeps the rules where it lands: `wrapp` blocks parse; nothing internal
      (names, dates) in a published page; the spec reads as if always so.
- [ ] The Guide: each sentence the tables flagged dropped or reworded; links re-pointed.
- [ ] Glossary: terms only internals use move to architecture-glossary.md.
- [ ] A page added, renamed, merged or removed: docs/README.md's docs table,
      documentation-tooling.md § "Single sources", `sync-docs.mjs`, `astro.config.mjs`.
- [ ] `wrappa-plan-1.schema.json`, and every `plan/` fixture checked against it.

Each commit: the humanizer pass on prose changed; `Scripts/rebuild-grammar` (the expected
spans are keyed by each doc example's heading, so moving a `wrapp` block makes them stale);
`swift test --filter 'CitationTests|DocExampleTests|HighlightSpansTests'`;
`Scripts/check-docs`. Each group: `Scripts/build-website` (its `check-links.mjs` is the only
check of links between docs, e.g. the Guide's `wine.md#shadows`). DocC changed:
`Scripts/build-api-docs`. At the end: `Scripts/check --record-signals`.

### 5. Checks that keep it so

- [ ] **Prose–schema coverage**: every property in `wrappa-plan-1`/`wrappa-events-1` is named
      in backticks in its prose section, and every backticked field there is in the schema.
- [ ] **Check-id agreement**: every id in an Errors table has a check-ids.md section.
- [ ] **`check-docs`**: forbid `Agreed\.`, `Idea\.`, `Leaning` and `Callum` in published pages.
- [ ] **AGENTS.md's links** into docs anchors checked (by `CitationTests` or `check-docs`).

### 6. Finishing

- [ ] A read-through by fresh agents, one per site topic, of the pages that changed
      substantially only (see "Cost"), reading as that topic's reader, for gaps the
      changes left.
- [ ] The plan copied to `docs/historical-plans/2026-12-20-docs-contract-review.md`, with what
      was decided while doing it.

## Not in this plan

- Rewriting the Guide, beyond what the changes require.
- Historical plans (frozen).
- Checking every sentence of the Reference against the code.
- New features or behaviour changes, beyond fixing what's found wrong.

## Risks

- **Citations that resolve but no longer say the claim.** Re-point by claim, from the tables.
- **Cutting what an author needed.** Judged from an author's view, every cut row checked by
  a second agent (phase 2), and phase 6's read-through.
- **Losing a decision's only record.** implementation-notes is frozen before it's split.
- **Drift where the code is the truth.** Accepted for internals; contracts keep their schema,
  coverage and agreement tests.

## Review record (2026-12-20)

A fresh agent reviewed the first version (kept at the scratchpad's
docs-contract-review-v1.md for this session). Taken: DocC not a home for internals;
collapse as the default (overruled by Callum: cut is the default); freeze implementation-notes; citation staleness by claim,
JSON-aware; checks the first version missed (HighlightSpansTests, CitationTests' scan,
links per group); phase 1's leftovers; early decisions; a scripted inventory; no "stale"
mandate; the overview first; the generated target diagram; prose–schema coverage; Mermaid
caveats; a proportionate scope. Corrected first-look guesses: wine.md is 10–15% internal,
not half; isolation.md's program resolution is mostly contract (collapse, don't cut);
layers.md's key details collapse.

## Decided while doing it (2026-12-23 to 12-24)

- **Wine's page is `docs/modules/wine.md` still**, with `docs/modules/wine/` beside it, as
  `wrapp/instructions.md` is with its folder: its URL and citations stay.
- **The plan has a JSON Schema**, `docs/formats/wrappa-plan-1.schema.json`. The events'
  stays under `docs/building/`, where its URL was published.
- **Code found behind the docs was fixed, with tests**: `caller-is-sandboxed` is thrown (it
  was documented, never thrown); `wrappa plan` prints warnings on stderr; the space estimate
  counts `ON BUILD END`'s steps and `ADD --unpack stage://`; `module-top-level-step` is
  given inside a top-level `FOR` and `ON BUILD END`; a mount's `alive` target is its target;
  an unpacker's calls decided when built fail the step rather than vanish; a build's own
  warning ends with its check id in the table.
- **`WINE::WINETRICKS` was broken**, its pin a branch's URL that moved: pinned to a commit,
  and a test refuses a branch's URL.
- **New checks**: `name-taken-by-wrappa`, `on-reads-state-set-below`, `icon-not-icns`.
- **`lint` plans for this Mac only**, as the code does. The spec had said both kinds of Mac
  since 2026-11-21; whether it should is left open.
- **Ids that belong to no one instruction** (syntax, values, handlers in general) have no
  Errors table, only their section in check-ids.md.
- **Handlers killed before their hello** came from hard links to one file under several
  names, which macOS then names wrongly: `placeExecutable` makes a copy for each name
  (docs/testing.md).
- **A last read of every page against the code**, by five fresh readers, found about 80
  things, mostly examples that failed as written and links to a page's old home. All that
  held up were fixed.
