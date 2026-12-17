# Proposal: refactoring wrappa's docs

Date: 2026-12-17. Status: decided 2026-12-17. Callum accepted every recommendation except D6, which is
answered in §3.5 instead, and asked that all of the docs' Second Chance material move
out of `docs/` into `.local/second-chance/` (§3.9). Nothing in `docs/` has changed yet.

> **Post-implementation note (2026-12-17, Claude, at the end of the implementation run).**
> Implemented in full, with these deviations:
>
> - The Swift quick start isn't a DocC snippet: `Scripts/build-api-docs` doesn't use the
>   DocC plugin, so it's `Tests/WrappaTests/QuickStart.swift`, quoted whole in
>   `docs/swift-api.md` under `<!-- quick-start -->`, built and run by `QuickStartTests`,
>   which also checks the page against the file (§3.4, §3.5).
> - The own-launcher article, `OwnLauncher.md`, is in `WineKit`'s DocC catalog, not
>   `WrappaWine`'s: it describes `WineKit`'s symbols (D8).
> - Of §3.5's markers, `lint-clean`, `expect:` and `example:` are implemented, and
>   `quick-start` was added. `setup:`, `parse-only`, `plan` and `run` aren't: CLI examples
>   (such as `docs/cli.md` § "A typical workflow") show real output but aren't run by a test.
> - Second Chance material went to `.local/second-chance/` as §3.9 says, and
>   `Scripts/check-docs` fails on its name in a published page.

## Summary

- **The docs are an excellent specification and a poor introduction.** Every published
  page is written as the contract the code is tested against: precise, complete and
  consistent, but in one voice for every reader. A newcomer lands on "Wrapp reference",
  which calls itself "the specification", and meets 85 glossary terms, the execution
  model's phase table and a 200-line `ADD` before they've built anything.
- **There is no on-ramp at all.** No page says how to install wrappa, no tutorial
  builds a first app, and no how-to guide answers a task ("keep a game's saves"). The
  README is two lines.
- **Detail isn't layered.** Day-to-day use and edge-case contract sit side by side at
  the same level. Using `ADD` takes three lines; the same section also documents the
  NAR hash format, why SWHID wasn't chosen, and the dates archive formats were
  tested.
- **Contributor material leaks onto the public site**: 277 "(clarified 2026-12-11)"
  markers, 159 mentions of Second Chance, local paths (`~/repos/second-chance/…`),
  decision attributions, milestone status notes and implementation algorithms
  (`ENOENT`/`EEXIST`).
- **Proposal: keep today's files as the Reference layer**, which is cleaned up and
  restructured *in place* so its headings (and the ~2,900 test citations into them)
  survive. Then **add a Guide layer on top**, following Diátaxis: install, tutorials,
  concepts, how-to guides, troubleshooting and an examples gallery. Within reference
  pages, put the everyday material first and the full rules in collapsible
  `<details>` sections. Make tested, complete examples the backbone of both layers.

## 1. What makes good docs (research)

| Finding | Source | What it means for us |
| --- | --- | --- |
| Docs serve four different needs, best kept apart: **tutorials** (learning by doing), **how-to guides** (getting a task done), **reference** (looking something up), **explanation** (understanding why). The most common failure is mixing them, such as explanation inside a tutorial, or rationale inside reference. | [Diátaxis](https://diataxis.fr/), adopted by [Canonical](https://ubuntu.com/blog/diataxis-a-new-foundation-for-canonical-documentation), Cloudflare, Gatsby, Python | We have only reference, with explanation and history woven into it. We need the other three, and to move the woven-in material out. |
| Reference structure should mirror the thing it describes, and be consulted, not read through. | [Diátaxis](https://www.diataxis.fr/start-here/) | `instructions.md` (one section per instruction, A–Z) already has the right shape. Keep it; fix the inside of each section. |
| **Progressive disclosure**: show the essentials first and defer the rest. Keep to 2–3 levels, label what's hidden by what it holds (not "More"), and never hide what's critical (security, prerequisites). | [Nielsen Norman Group](https://www.nngroup.com/articles/progressive-disclosure/), [Google: Organizing large documents](https://developers.google.com/tech-writing/two/large-docs) | Each instruction: what most people need, then labelled collapsible "Full rules". Defaults like "`RUN` has no network" stay visible. |
| Many developers are **opportunistic learners**: they skip overviews, grab an example and modify it. Main barriers: navigation, high-level structure, and examples that are hard to reuse. Recommended: clean, working examples, plus links between concepts and code. | [Meng, Steinhardt & Schubert, *How developers use API documentation*](https://sigdoc.acm.org/cdq/how-developers-use-api-documentation-an-observation-study/) | Examples must be complete and copyable, with real checksums, and say what they do. A gallery of whole apps is as important as the prose. |
| Examples for the **common cases**, not for everything, and separated from dense reference so pages stay skimmable. | [Write the Docs: docs principles](https://writethedocs-www.readthedocs.io/guide/writing/docs-principles/) | Lead each section with one or two common-case examples; edge cases go in the collapsed rules. |
| **Assume beginners** unless you know otherwise; explanations cost experts a skim, and their absence costs beginners the whole task. Define jargon in place, or with a glossary or background sections. | [The New Stack](https://thenewstack.io/an-engineers-best-tips-for-writing-documentation-devs-love/), [OpenAI cookbook: What makes documentation good](https://developers.openai.com/cookbook/articles/what_makes_documentation_good), [I'd Rather Be Writing](https://idratherbewriting.com/simplifying-complexity/reducing-the-complexity-of-technical-language.html) | The Guide introduces about ten terms, each where it's first needed. The glossary stays, for reference. |
| **Short sentences**, the subject and verb near the start, a condition before the instruction it governs, plain words. Longer sentences hurt understanding, especially for non-native readers. | [Google developer style guide: Write for a global audience](https://developers.google.com/style/translation) | Our average sentence runs 21–31 words, and on several pages 15–24% of sentences pass 40 words (§2.3). |

What we already do well, which the research also backs: docs-as-code with tests
(examples parsed, the CLI and the spec checked against the code, link checking), one
meaning per term, and Docker comparisons for readers who know Docker.

## 2. What we have: the review

### 2.1 Strengths to keep

- **Accuracy and completeness.** The behaviour is all written down, and tests keep it
  true. Nothing below proposes losing any of it, only placing it better.
- **The per-instruction shape** (synopsis, example, description, rule bullets) and the
  A–Z index table in `instructions.md`.
- **Good pages and passages to copy:**
  - [input.md](../../../docs/wrapp/input.md): a definition, a Docker analogy and an
    example in the first ten lines.
  - [states-and-signals.md](../../../docs/wrapp/states-and-signals.md)'s opening: state
    and signal defined side by side.
  - [modules/rosetta.md](../../../docs/modules/rosetta.md): short, with the example
    first.
  - [caching.md](../../../docs/building/caching.md)'s three-cache table.
  - [app-runtime.md](../../../docs/app-runtime.md)'s folder diagram of the person's files.
  - [isolation.md](../../../docs/isolation.md)'s opening ("accidents, not attacks").
  - The CLI→API mapping table in [swift-api.md](../../../docs/swift-api.md).
- **Annotated examples whose comments state the result**, as in
  [blocks-and-scope.md](../../../docs/wrapp/blocks-and-scope.md):
  `RUN echo ${state.mode}  # "b", built with --target=s: the top level runs first`.
  [types.md](../../../docs/wrapp/types.md) also shows an *error*
  (`SET attempt = "three"  # an error: attempt is a number`). Both should be the
  house style.
- **`.local/examples/putty/app.wap`**: a real, pinned, commented, complete app. It's
  the best example in the repo, and it isn't published.

### 2.2 Problems in the overall structure

**1. No on-ramp.**
- **Install:** no page says how to get `wrappa`. Searches for "install wrappa",
  "getting started", "quick start" and "tutorial" find nothing.
- **Home page:** its main button, "Read about `.wap` files", goes to the spec. Its
  example uses a fake checksum (`4c13…`), so it can't be run.
- **Guide sidebar:** "Start here" holds the spec overview, the execution model (rules
  "the rest of the spec is checked against") and the 85-term glossary.

**2. One voice for every reader.** Every page is reference, and often one bullet holds
all four Diátaxis types at once: a rule, its exceptions, the rationale, a cross-reference
and sometimes history. Two typical cases:
- [layers.md](../../../docs/building/layers.md)'s first bullet runs about 60 lines and
  182 words in its lead sentence, with five "clarified" markers.
- `instructions.md`'s "Each archive is unpacked by the newest unpacker" is 156 words,
  with a format list and test dates inside.

**3. Contributor material on the public site.**

| What | Count, or example | Where it belongs |
| --- | --- | --- |
| `(clarified YYYY-MM-DD)` markers | 277: wine 99, extension-protocol 50, cli 17, extension-points 15, executable-handlers 15, types 13 | Nowhere. Git history has them, and AGENTS.md § "Updating the spec" already says the spec shouldn't read as a reaction to what it said before. |
| "Second Chance" | 159 mentions in published pages: a "Second Chance's" column in the CLI's command table, "Unlike Second Chance's…" callouts in `LAUNCH`, a "Deviations" section in 6 pages | `.local/second-chance/` (§3.9) |
| Local paths | `~/repos/second-chance/docs/…` in `wrapp/overview.md`, `app-runtime.md`, `cli.md` | Removed |
| Decision attributions | "(Callum, 2026-11-21)" in `isolation.md` | Historical plans and implementation notes |
| Milestone status notes | "Status: built (M6d–M6i…)", with links to historical plans | Removed once shipped, as documentation-tooling.md already says |
| Test evidence | "Tried on macOS 15, 2026-11-13: …" in `ADD` and `APP` | Implementation notes, or the test that proves it |
| How it's built | `stores.md`'s algorithm for making a store (`ENOENT`, `EEXIST`); wine's Mach service (`bootstrap_check_in`, audit tokens) | Implementation notes and DocC, per AGENTS.md ("the spec docs say what wrappa does, not how it's built") |
| Open design sketches | `states-and-signals.md § "Not decided yet"` designs the unspecified ui module (`NSPopUpButton` semantics) | Implementation notes |
| Contributor-only pages | `implementation-notes.md` (ideas and leanings) and `documentation-tooling.md` are published | Unpublished, or a clearly marked "Contributing" topic |

**4. Pages in the wrong topic.**
- **Syntax:** the basics a beginner trips on, such as `=` needing spaces,
  `$${HOME}`, `\` in `RUN wine C:\setup.exe`, and the `START … as …` trap, are
  only in `syntax.md`, which is in Architecture. The Guide has only the overview's
  dense summary bullets.
- **Event schema:** the builder's event schema (`wrappa-events/1`, about 150 lines)
  is on a language page (`states-and-signals.md`). Its readers are the CLI's
  `--progress json` users and Swift API callers.
- **Wine internals:** about 370 lines of `WineHostKit` contract (a program's windows
  in the app's own) and about 150 lines on "a caller's own launcher" are in the wine
  module's Guide page. Their readers are library integrators.

**5. Examples.**
- **Spread:** 157 Wrapp examples, 58 of them in `instructions.md` and 21 in
  `extension-points.md`. Seven Guide pages have none: layers, caching, isolation,
  planning, the CLI (shell only), the Swift API (Swift only) and the glossary.
- **Fragments:** nearly all are pieces of a file. No page but the overview shows a
  whole app, and none shows the commands to build it or what comes out.
- **Wine first:** the first example on `syntax.md`, `processes-and-mounts.md`,
  `MOUNT` and `START` needs `USE wine` and `wineserver`, so a reader must learn the
  wine module to read a core page.
- **The most complex form first:** `RUN`'s first example is a fetch mount piped into
  `unzip`. The wine page's first example is a two-disc commercial game with registry
  overrides, registry layers and links.
- **Mixed names:** examples mix a fictional game (Drift) with real commercial ones
  (Nancy Drew and Her Interactive, Steam, Big Fish).
- **A bug:** [modules/overview.md](../../../docs/modules/overview.md)'s example module
  defines `STAGE v10`, but the importing file builds
  `FROM wine::macfixes-11.23-build4`, a stage that module doesn't have. The local
  module is also named `wine`, which clashes with the core module.

**6. Duplication** (one home, others link):
- **Handles and values:** the table and its bullets are in `syntax.md`,
  `value-expressions.md` and `types.md`, and summarised in `overview.md`.
- **`START … as …`:** the trap is explained four times: three places in `syntax.md`
  and once in `START`.
- **Top-level `APP`/`LAUNCH`:** "run and kept, not applied" is in `APP`, `LAUNCH`,
  `execution-model.md` and `STAGE`.
- **Comparison:** "comparison is by value, `"0" == 0` is false" is on three pages.

**7. Missing pages:**
- install;
- tutorials;
- task-oriented how-tos;
- a "how wrappa works" picture of the pipeline (`.wap` → lint → plan → build with
  layers → signed `.app` → launcher);
- what an `.app` bundle is (`Contents/`, `MacOS/`, `Resources/`, `Info.plist`),
  which every path rule assumes;
- a "for Docker users" mapping;
- troubleshooting (a sandbox refusal, a failed launch, where the log is);
- an index of check ids, each with an example and a fix;
- an examples gallery;
- for extension authors, a first-handler tutorial (the `WrappaExtensionKit` section
  is last on its page, at line 653);
- for library users, a minimal "build an app" snippet (the first Swift sample is the
  maximal configuration, with fictional types).

### 2.3 Problems at the line level

Measured over every published page, with code, tables and headings stripped
(`scratchpad/readability.py`):

| Page | Avg words per sentence | Sentences over 40 words |
| --- | --- | --- |
| building/layers.md | 31.3 | 23.5% |
| cli.md | 30.0 | 17.2% |
| building/planning.md | 29.7 | 23.3% |
| modules/rosetta.md | 29.5 | 17.5% |
| extensions/extension-protocol.md | 27.4 | 19.1% |
| wrapp/stores.md | 25.9 | 17.7% |
| modules/wine.md | 25.8 | 16.3% |
| wrapp/instructions.md | 21.9 | 7.9% |
| wrapp/value-expressions.md (best) | 17.1 | 0% |

The longest single sentences run to 690 words in `cli.md`'s list of what `lint` checks,
346 words in wine's features (a table run into prose) and 182 words in `layers.md`.
The patterns behind the numbers, each with a typical case and a rewrite:

**a. Appositive chains.** A noun is followed by comma-separated explanations of itself,
then the sentence carries on.

> Before (`ADD`): "Puts a file or folder in the tree: one of the `.wap` file's folder,
> another stage's, the Mac's or an input's, or a download. **One source and one
> destination**, the destination in the app."
>
> After: "Copies a file or folder into the app. The source can be a file beside your
> `.wap` file, a file elsewhere on your Mac, a download, or a file from another stage.
> Each `ADD` has one source and one destination, and the destination is always inside
> the app."

**b. "but" for "except", and trailing qualifiers.** These make the reader re-parse:
"`#` … starts a comment, but in a raw command, where only a line of its own is one";
"its body may only hold `TRIGGER`s, and `IF`s around them, but for `ON BUILD END`'s".

> Before (`APP`): "**For each other value, the last `APP` a stage reaches wins**
> (`--icon` and `--icon-checksum` together, as one, and `--executable` and its
> `--store`s together, as one), inherited through `FROM`."
>
> After: "When a stage has more than one `APP`, counting those it inherits through
> `FROM`, the last value of each option wins. Two pairs of options are replaced
> together: `--icon` with `--icon-checksum`, and `--executable` with its `--store`s.
> `--entitlement` is the exception: every one is kept."

**c. Elliptical possessives** stand for a noun the reader has to supply: "a stage it
adds from at the step that adds from it, the stage needing it waiting there".

> After (`execution-model.md`, the run order): "A stage that another stage copies
> files from (`ADD stage://…`) is built when that `ADD` is reached, and the copying
> stage waits for it. A stage needed in two places is built at the first."

**d. The answer buried mid-bullet.** The everyday question comes after edge cases.

> Before (`LAUNCH`, bullet 3 of 9): "…It takes no environment and no stores of its own,
> but through `/usr/bin/env` as above, which sets variables before starting the
> program: a program that needs a store's folder, or that writes to the folder it
> starts in, is started by a `LAUNCH` block's `RUN`…"
>
> After (in "Common uses", near the top): "`LAUNCH <program>` can't set environment
> variables or give the program a store. To set variables, launch through
> `/usr/bin/env`: `LAUNCH /usr/bin/env GAME_MODE=1 MacOS/tool`. If the program needs a
> store's folder, or writes files where it starts, use the block form and start it
> with `RUN` ([The block form](#the-block-form))."

**e. Equal weight for everything.** Nearly every bullet opens with a bold sentence, so
bold stops meaning "important". `RUN`'s "the network is off by default", the most
surprising fact for a Docker user, is styled exactly like `--monitor-process`.

> Before (`ADD --chmod`): "Without it, a file from the Mac, an input or a stage keeps
> its mode, an unpacked file the one its archive gives, and a download is `644`, so a
> downloaded program needs `--chmod=755` to run."
>
> After: "A download is saved without permission to run (`644`), so a downloaded
> program needs `--chmod=755`. Files from your Mac, an input or another stage keep
> their permissions, and unpacked files keep the ones their archive gives them."

**f. Definitions qualified in their first sentence.**

> Before (`stores.md`): "A store is a named folder kept outside any app, which a
> launch reads by its path and build steps mount, a kept one never: a game's saves, a
> cache a build keeps, a sign-in several apps share."
>
> After: "A store is a folder outside the app, so what's in it survives when the app
> is rebuilt or replaced. Use one for whatever the app writes: a game's saves, its
> settings, a download cache. Stores come in three kinds, by how long they last
> (§ Retention)."

**g. Link density.** The "link a term where it's first used" rule, applied to every
term at once, gives `planning.md` a 170-word opening sentence with 15 glossary links.
Read on the site, it's a wall of underlines.

**h. Inline check ids.** About 600 inline kebab-case parentheticals, mostly check ids
such as `(launch-edit-outside-stores)` or `(rebuild-without-store)`, sit mid-sentence.
They help tool authors and interrupt everyone else.

## 3. The proposal

### 3.1 Two layers: a new Guide, and today's spec as Reference

The deciding constraint is that about 2,900 citations in tests and code point at
`docs/<file>.md § "<heading>"`, led by extension-protocol (341), wine (320) and
instructions (278). Rewriting the spec into a beginner guide would move most of them,
and the spec would lose its precision where tests depend on it.

So:

- **Reference** is today's files, at today's paths. It's restructured *inside* each
  section, keeping its headings (§3.3). It stays the spec, and tests keep citing it.
  Its voice gets plainer (§3.6), but it stays complete.
- **Guide** is new, under `docs/guide/`: install, tutorials, concepts, how-tos,
  troubleshooting and examples. It's written for beginners in the second person, and
  says *less* than the Reference. Each page links to the Reference for the full rules.
  Tests don't cite it, since it states no requirement the Reference doesn't.
- **Examples** are real `.wap` files under `examples/` at the repo root, tested and
  quoted into both layers (§3.5).

### 3.2 The new site map

```text
Home: what wrappa is, a 3-line app, a screenshot of the result, [Install] [Tutorial]

Guide topic
  Get started
    Install wrappa
    Tutorial 1: your first app (Stay Awake: a shell script as a Mac app)
    Tutorial 2: a classic game with saves (Beneath a Steel Sky in ScummVM)
    Tutorial 3: a Windows program (PuTTY, through the wine module)
  Concepts (short explanations, a diagram each)
    How wrappa works: the pipeline, from .wap file to signed app to launch
    What's in an app bundle, and the two kinds of path
    Stages and FROM
    Values: inputs, constants and states
    Stores: data outside the app
    The sandbox: what a build can reach, and why
    Layers: why rebuilds are fast
    Signals: following and steering a build
    Modules
    For Docker users: Dockerfile ↔ .wap file, side by side
  How-to guides
    Download a file safely (wrappa hash, --checksum, mirrors)
    Unpack archives, disk images and installers
    Change .ini and plist settings
    Give a build files from your Mac (inputs, --allow-path)
    Keep a game's saves and settings
    Run x86_64 programs (Rosetta)
    Install a Windows game from its discs
    Show progress while an installer runs
    Stop an installer that hangs
    Share steps between apps with modules
    Write your own instruction
    Make builds faster
    Sign an app for distribution
  Troubleshooting
    A build fails: reading errors, check ids, the sandbox
    An app won't open: the error window and the log
  Examples: a gallery of whole apps, each with its .wap file, the command to build it, and notes

Reference topic (today's spec pages, restructured in place)
  Instructions A–Z · Syntax · Paths · Inputs · Values and expressions · Types
  Blocks and scope · Stores · States and signals · Processes and mounts
  Execution model · Layers · Caching · The app at runtime · Isolation
  Modules: overview, wine, rosetta · Check ids · Glossary

CLI Reference: unchanged, plus a "typical workflow" section; gains the events schema
Library API: gains "Quick start"; gains the WineHostKit and own-launcher material as DocC articles
Creating Modules & Extensions: gains "Tutorial: your first executable handler"
Architecture: goals, the syntax grammar, planning schema, documentation tooling
  (Second Chance and its deviations leave the site for .local/second-chance/, §3.9)
  (implementation notes unpublished, or under a "Contributing" heading: decision D5)
```

### 3.3 A reference section's shape

Each instruction (and, with small changes, each section of the other Reference pages)
follows one template. The existing rule bullets move, nearly word for word, into the
collapsed "Full rules", so no requirement is lost and no heading changes. Applied to
`ADD`:

````markdown
## ADD

Copies a file or folder into the app: from beside your `.wap` file, from your Mac, from
another stage, or from a download, which it can unpack.

```dockerfile
ADD assets/drift.icns Resources/drift.icns            # a file beside the .wap file
ADD stage://prefix/SharedSupport/wine SharedSupport/  # a folder from another stage
ADD --checksum=sha256:16cb…f28ad --chmod=755 \
    https://example.com/tool MacOS/tool               # a download, pinned and made runnable
ADD --checksum=sha256:9a1f…0c2e --unpack \
    https://example.com/drift.zip Resources/game/     # unpacked into the folder
```

| Option | Does |
| --- | --- |
| `--checksum=sha256:<hash>` | Pins the source; the build fails if it differs. Get one with `wrappa hash`. |
| `--unpack[=<path in archive>]` | Unpacks an archive (zip, 7z, tar, .dmg, …), or one file from it. |
| `--chmod=<mode>` | Sets permissions. Downloads arrive as `644`, so a program needs `755`. |
| `--mirror=<url>` | Another URL for the same pinned download. |
| `--accept-license` | Accepts a disk image's licence agreement. |
| `--rebuild-on-contents-change=false` | For a store's file: don't rebuild when the store changes. |

**Good to know**

- A destination ending in `/` is a folder, and the file keeps its name inside it.
- A download without `--checksum` is fetched again on every build and never cached.
- Files from your Mac are read only when allowed: pinned, inside an input, or given
  with `--allow-path` ([The sandbox](…)).

> **Coming from Docker?** `ADD` never unpacks unless asked, so there's no `COPY`; and
> `COPY --from=stage` is `ADD stage://stage/…`.

<details>
<summary>Full rules: sources, destinations and checksums</summary>

…today's bullets, as they are…

</details>

<details>
<summary>Archive formats wrappa unpacks itself</summary>
…
</details>

<details>
<summary>How a folder is hashed (NAR)</summary>
…
</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `download-needs-a-name` | … |
</details>
````

- **Why `<details>`:** it renders on GitHub and in Starlight without MDX, which
  documentation-tooling.md § "Single sources" requires.
- **Headings inside:** a heading inside a `<details>` block keeps its anchor, so
  citations and links still resolve.
- **Opening on a link:** one small script on the site opens the enclosing
  `<details>` when a link's `#hash` targets something inside it. Without it, a deep
  link lands on a closed box.
- **Search:** Pagefind indexes collapsed text. Browser find-in-page doesn't search a
  closed `<details>` in every browser, so the script can also offer "expand all".
- **Never collapse a default that surprises:** `RUN` has no network, the sandbox,
  downloads aren't executable. These go in "Good to know".
- **At most two levels**: the visible part, then collapsed sections, never nested.
- **Summaries say what's inside** ("Archive formats wrappa unpacks itself"), never
  "More" or "Details".

### 3.4 What changes where, page by page

| Page | Change |
| --- | --- |
| `wrapp/overview.md` | Retitle "Language overview". Drop the Second Chance paragraph and its local path. Lead with a small complete file, then the page map. Move the dense syntax bullets to the Guide's syntax basics. |
| `execution-model.md` | Leave Guide › Start here, for Reference. A short concept page ("How wrappa works", with a diagram) takes its place for beginners. Drop "(clarified …)" and the ui-module aside. |
| `glossary.md` | Leave Start here, for Reference. Keep the table and sections; move rules out of definitions (`Context`'s "but `PARAM`"); drop "Second Chance calls one a *wrapp*". |
| `wrapp/instructions.md` | Template §3.3 for all 31 instructions. Explain the "Is" column's categories, or drop it: step and record are defined, but declaration, control, change, event and import aren't, and `START`, `STOP` and `MOUNT` as "declaration" surprise. Move the four context paragraphs above `ADD` into a short "How to read this page" box. `RETURN`'s rules (about 110 lines, 7 markers) go under "Full rules", after one simple example. `EDIT`'s `.ini` dialect and encodings go in a `<details>`. |
| `wrapp/syntax.md` | Split: the Guide's "Syntax basics" (quoting, comments, `\`, options, `${…}`, `$$`, `=` with spaces, the `AS` trap, how the syntax changes); the grammar and "What a signature tells the parser" stay in Architecture. Its first example drops wine. |
| `wrapp/paths.md` | Add an app bundle diagram. The launch-time resolution of code instructions' arguments goes to the Extensions topic. |
| `wrapp/value-expressions.md`, `types.md` | One home for "Handles and values" (value-expressions), and the others link to it. Collapse the expression grammar. |
| `wrapp/stores.md` | Lead with saves (`STORE saves` and `RUN game --saves=${store.saves}`) and a "Which retention do I want?" table. Locks, keys, store.json and fingerprints go under "Full rules". The make-or-open algorithm goes to implementation notes. |
| `wrapp/states-and-signals.md` | Move "The builder's events" to the CLI (`--progress json`) and Swift API pages. Move "Not decided yet"'s ui sketch to implementation notes. Add a motivation line: progress bars, catching a stuck installer. |
| `wrapp/processes-and-mounts.md` | A neutral first example (a local server started, a seed script run, the server stopped), with wine after it. |
| `building/layers.md` | Open with what a user sees: a change reruns that step and every one after, so put what changes least first, and `--cache off` or `wrappa clean layers` clear the cache. The key's full makeup goes under "Full rules", as a list of its own (today it's one 60-line bullet). |
| `building/planning.md` | Open with `wrappa plan`'s output and how to read it. Split the 170-word first sentence. |
| `app-runtime.md` | A standalone opening, without "It is what a Second Chance wrapp does (`~/repos/…`)". "Where's the log?" near the top. Screenshots of the loading and error windows. Deviations go to `.local/second-chance/`. |
| `isolation.md` | Add a "what you'll see, and the fix" table (a refused read → `--allow-path` or an input; a refused request → `--checksum` or `--allow-net-req`). Attributions and the Engines stub go to Architecture. |
| `modules/overview.md` | Fix the example bug, and rename the local module (e.g. `./modules/series.wap`). Drop the Second Chance paragraph. |
| `modules/wine.md` | Lead with a 10-line first example (PuTTY). The current Nancy Drew example becomes "a complete game", further down, with a fictional title. The `WineHostKit` (about 370 lines) and own-launcher (about 150 lines) sections become DocC articles in `WineHostKit`/`WrappaWine`, or Library API pages, with a one-paragraph summary left here. The 99 markers and the status block go. Add how-tos: from an installer, from discs, Direct3D 11, troubleshooting. |
| `cli.md` | Drop the "Second Chance's" column and the local path. Add a typical workflow (`lint` → `plan` → `build` → `open`). Move the check-id table to its own Reference page, "Check ids", with a bad example and the fix for each id. `lint`'s 690-word "What it checks" list becomes grouped bullets. |
| `swift-api.md` | A minimal, compiling quick start before `Configuring`, as a DocC snippet so it can't rot. Deviations go to `.local/second-chance/`. |
| `extensions/*` | Add "Tutorial: your first executable handler" (WrappaExtensionKit, build, register, run), before the protocol. Drop the 80 markers. |
| `implementation-notes.md`, `documentation-tooling.md` | Unpublish, or move under "Contributing" (D5). |
| `second-chance.md`, `second-chance-modules.md` | Leave `docs/` for `.local/second-chance/`, with every other page's Second Chance material (§3.9). |

### 3.5 Examples

1. **`examples/` at the repo root, published as the gallery.** Its apps are chosen
   for what people most want wrappa for (below). Each folder holds the `.wap` file, a
   short README (what it shows, the command, the result) and any small assets.
2. **Tested.** Today `DocExampleTests` parses every `dockerfile` block, but lints only
   those marked `<!-- lint-clean -->`, and only one block in `docs/` has the mark.
   Most blocks are fragments: they name a state or input declared elsewhere, so they
   can't lint alone. The plan makes linting the default:
   - **Every Wrapp block must lint clean unless it says otherwise.** A fragment gets
     hidden setup lines, as Rust's doc tests hide `#` lines: an HTML comment before
     the block holds the declarations it needs, which the test puts before the
     block. GitHub and the site don't show it.

     ````markdown
     <!-- setup: STATE mode = "a" -->
     ```dockerfile
     SET mode = "b"
     ```
     ````
   - **An example that shows a mistake says which**:
     `<!-- expect: wrong-kind -->` passes only when lint reports that check id, so
     the error an example claims is the one wrappa gives.
   - **A synopsis or a deliberately partial block** is fenced as `text`, or marked
     `<!-- parse-only -->`, with no linting. Every such mark is counted, and the
     count may only fall.
   - **Planned, where it matters:** `<!-- plan -->` plans the block against a fixture
     folder (inputs given, files present, downloads pinned but never fetched), for
     examples whose point is what planning decides.
   - **Every gallery file** passes `wrappa lint` and `wrappa plan` with the inputs
     its README gives.
   - **Builds:** gallery apps needing no downloads are built in `swift test`. The
     rest are built in an opt-in check, which also downloads every pinned URL in the
     gallery and checks its checksum, so a release a project removes is found. It
     runs on a schedule, never in pull requests.
   - **Quoted examples stay in step:** a block marked
     `<!-- example: examples/putty/app.wap -->` must equal the file
     (`DocExampleTests`).
   - **Other languages:** Swift examples become DocC snippets, compiled with the
     package. CLI examples marked `<!-- run -->` run against a fixture, and their
     shown output is compared, as `trycmd` and `cram` do.
3. **Annotated with results.** Comments say what a line does or gives
   (`# "b", built with --target=s`). CLI examples show their output, as `cli.md §
   "Progress"` already does. Each concept page shows at least one mistake and the
   error it gives.
4. **Common case first, neutral first.**
   - **Order:** a core page's first example uses no module. Wine examples come after
     a neutral one.
   - **Complexity:** the first example of an instruction is its simplest common use.
5. **One cast of programs.** Fragments use the gallery's programs (ScummVM, PuTTY,
   DOSBox Staging, a script) rather than a made-up game, so a reader meets the same
   names on every page. The fictional "Drift" and the commercial titles (Nancy Drew,
   Her Interactive, Big Fish) are retired.
6. **Coverage, as a rule:** every Reference section has at least one example, and
   every Guide page has a complete one. The pages with none today (§2.2 item 5) come
   first.

#### The gallery: what people want to run

wrappa's likely users, most first:

1. **Old games**, the reason wrappa exists: classic adventure and DOS games, through
   an emulator that runs natively.
2. **Windows programs**, through the wine module: utilities with no Mac version, and
   Windows games.
3. **Scripts and command-line tools as double-click apps**, as Platypus users do
   today.
4. **Open-source games that need data downloaded beside them.**

So the examples are these. Every one downloads from its project's official site at
build time, pinned by checksum, so wrappa hosts nothing and every app is built by its
reader for themselves.

| Example | For | Shows | Status of what it downloads |
| --- | --- | --- | --- |
| **Stay Awake**: a script that keeps the Mac awake (`caffeinate`) while a dialog (`osascript`) is open, until Stop is pressed | 3; Tutorial 1 | `ADD` of a local file, `LAUNCH`, `APP --name`, an icon; only macOS's own tools, and no permission prompts | Nothing downloaded |
| **Beneath a Steel Sky in ScummVM**: Revolution's 1994 adventure, made freeware for ScummVM in 2003 | 1; Tutorial 2 | Two pinned downloads (ScummVM's `.dmg`, the game's zip), `--unpack`, `wrappa hash`, a `keep` store for saves, a `LAUNCH` block passing `--savepath=${store.saves}` | Freeware, from [scummvm.org's games page](https://www.scummvm.org/games), as are Flight of the Amazon Queen and Lure of the Temptress |
| **A DOS game you own, in DOSBox Staging** | 1 | `INPUT --kind=host-relative-path` for the reader's own game folder, a downloaded universal `.dmg`, a config made with `EDIT --ini`, saves in a store | DOSBox Staging is GPL, with universal `.dmg`s and published SHA-256s on [its releases page](https://www.dosbox-staging.org/releases/macos/); the game is the reader's |
| **PuTTY**: today's `.local/examples/putty` | 2; Tutorial 3 | The wine module with no installer: `WINE::PREFIX --create`, one `.exe`, settings kept in a registry layer | Free (MIT licence), from its author's site |
| **Notepad++ from its installer** | 2 | A silent installer run under Wine (`/S`), `ON BUILD END` clean-up, launching the installed `.exe` | GPL, from its official site. Whether it runs well under our Wine builds is still to be checked, and a freeware Windows game is the fallback |
| **OpenTTD with OpenGFX** | 4 | A native universal `.dmg` plus a separate data download put where the game looks for it, saves and settings in stores | Both GPL, from openttd.org |

Rosetta needs no app of its own: its page keeps a fragment. These need checking as
each example is written:

- **Versions:** each version and checksum is pinned when it's written.
- **ScummVM's arguments:** its command-line option names, `--savepath` among them.
- **OpenTTD's data folder:** which folder it reads OpenGFX from.
- **Downloads in tests:** the examples that download are built only in the opt-in
  check (D10).

### 3.6 A style guide, and checks for it

A short `docs/writing-docs.md` (contributor-only), covering both layers. Its rules:

- **Sentences:** one idea per sentence. Guide pages average 20 words or fewer, with
  none over 35. Reference averages 25 or fewer, with none over 50 outside tables.
- **Order:** subject and verb first; a condition before the rule it governs; the
  common case before the exception.
- **Words:** "except", never "but", for an exception. No elliptical possessives (name
  the noun again).
- **Bold:** for the one fact per section a reader mustn't miss, not as every bullet's
  opener.
- **Glossary links:** in the Guide, link a term only where the page hasn't explained
  it. In the Reference, link its first use in each section, never several in one
  sentence.
- **Voice:** "you" in the Guide (D3). Plain third person in the Reference.
- **Kept out of published pages:** "(clarified …)", attributions, milestone status,
  local paths and test-run dates.
- **Check ids:** go in each section's "Errors" table, not mid-sentence.
- **Limits:** stated in one form everywhere: a "Not yet supported" callout. Today
  "for now", "Not decided yet" and "isn't specified yet" all do this job.
- **Analogies:** "Coming from Docker?" callouts in one form. No Second Chance
  comparisons in `docs/` (§3.9).

Checks, in `Scripts/check`: one script (Swift, or zsh with `awk`) that fails on
"clarified 20", a `~/` path or "Second Chance" anywhere in `docs/` but
`historical-plans/`, and
warns on sentences over the limits. A full prose linter (Vale) would need an install
and is optional (D7).

### 3.7 Order of work

1. **Quick wins.** No structure changes:
   - fix the modules example;
   - remove the 277 markers, the local paths, the status notes and the attributions;
   - move the Second Chance material to `.local/second-chance/` (§3.9);
   - write a real README and an Install page. Order decided 2026-12-17: **Homebrew
     first** (`brew install callumgare/tap/wrappa`), **the release download second**
     (`wrappa-X.Y.Z-macos.zip`), **building from source last, as an advanced
     option**. Names as `.local/plans/in-progress/2026-12-13-releasing.md` decides
     (R3, R7, R9). That plan isn't built yet (no tags, no release workflow, no tap),
     so the page must say so until the first release, or wait for it.

   The CitationTests and the site's link check stay green.
2. **The on-ramp:**
   - Tutorial 1, "How wrappa works", syntax basics, "For Docker users";
   - the gallery and its tests;
   - a new home page;
   - the sidebar split into Guide and Reference.
3. **Reference template, instructions first.** `instructions.md` (the most read),
   then stores, layers and signals, applied page by page with its citations checked.
4. **Moves.** The events schema to CLI and API; wine's host and launcher sections to
   DocC; the check-id index; the WineHostKit DocC articles.
5. **How-tos and the remaining tutorials**, ordered by how often each task comes up
   (saves, downloads, Windows games first).
6. **Style pass and checks** over each page, with the sentence check from §3.6 made
   failing once a page meets it.

Each phase updates AGENTS.md's docs table and documentation-tooling.md § "Single
sources". Each ends with `Scripts/check` and `Scripts/build-website` passing, and is
moved to `docs/historical-plans/` when done.

### 3.8 Changes to the repo's conventions

AGENTS.md gains:

- **The two layers.** Tests cite the Reference, never the Guide. A Guide page
  states nothing the Reference doesn't.
- **The `examples/` folder and its rules.**
- **The style guide.**
- **A changed linking rule** (§3.6).

documentation-tooling.md gains:

- the `<details>` convention and its script;
- the new topics;
- the example tests.

### 3.9 Second Chance leaves `docs/`

Second Chance shaped wrappa before it was built. Now the docs describe wrappa as it is,
so every mention moves out of `docs/` into `.local/second-chance/`, a folder git
ignores (as it does all of `.local/`). It's done in phase 1, before the other moves,
so later phases never carry the material around.

**What moves:**

| From | To |
| --- | --- |
| `docs/second-chance.md`, `docs/second-chance-modules.md` | `.local/second-chance/`, whole |
| Each page's "Deviations from Second Chance" section: `app-runtime.md`, `cli.md`, `isolation.md`, `swift-api.md`, `modules/wine.md`, `modules/rosetta.md` | `.local/second-chance/deviations.md`, a section per source page, kept word for word |
| Every other mention in the 17 docs that have one (`wrapp/overview.md`, `instructions.md`, `states-and-signals.md`, `glossary.md`, `goals-and-principles.md`, `documentation-tooling.md`, `implementation-notes.md`, `modules/overview.md`, `extensions/extension-points.md`, …): "Unlike Second Chance's…" callouts, the CLI's "Second Chance's" column, local `~/repos/second-chance/…` paths, "Second Chance calls one a *wrapp*" | `.local/second-chance/mentions.md`, each quoted with the page and heading it came from |

**What the docs say instead.** Each page is rewritten to stand on its own, per
AGENTS.md § "Updating the spec":

- **A deviation that's now just how wrappa works** is stated plainly, with nothing
  about what it differed from.
- **Where Second Chance stood for "an app that embeds wrappa"** (`APP --executable`,
  the Swift API's callers, wine's `HostWindows` example), it becomes that generic
  phrase.
- **Where Second Chance was the rationale** (`goals-and-principles.md`'s "deviation
  from the first draft"), the principle is restated without it.
- **Where a feature was set aside with Second Chance's modules** (engines, path types,
  `isolation.md § "Engines"`), the stub is removed. Its findings go to
  `.local/second-chance/`, or to implementation notes if they're still useful to
  wrappa: for example, what was found sandboxing Wine.

**What else changes:**

- **AGENTS.md:**
  - its docs table loses the two pages' rows;
  - the app-runtime, wine and swift-api rows lose "deviations from Second Chance";
  - one line points at `.local/second-chance/` for history.
- **The website:** `astro.config.mjs` loses the "Second Chance" sidebar group;
  `sync-docs.mjs` and documentation-tooling.md § "Single sources" stop listing the two
  pages.
- **Out of scope:** `docs/historical-plans/` is frozen and keeps its mentions.
  Six Swift comments in `Sources/` mention Second Chance; they aren't docs, so they're
  left for a separate change.

**What it costs:**

- **Citations:** no test or source file cites either page.
- **Links:** they're found by the citation test and the site's link check.
- **Git:** `.local/` is ignored, so the moved text lives in that folder and in git's
  history, never in a future commit. A clone elsewhere won't have it.
- **The check:** the style script (§3.6) fails on "Second Chance" in `docs/`, outside
  the historical plans.

## 4. Decisions (all recommendations accepted 2026-12-17, but D6)

| # | Decision | Recommendation |
| --- | --- | --- |
| D1 | Two layers (a new Guide over today's spec as Reference), or rewrite the spec pages themselves for beginners | Two layers: precision and the ~2,900 citations stay, and the Guide can be as simple as it needs |
| D2 | Collapse detail with `<details>` in reference pages, or split into a basic page plus an "in depth" page per topic | `<details>`: one page per thing, headings stable, works on GitHub and the site |
| D3 | The Guide's voice: "you", or the spec's third person | "you" in the Guide; plain third person in the Reference |
| D4 | Topics: add a sixth, "Reference", or keep five with the Guide holding both layers | Six: beginners never meet the spec by accident, and the Guide's sidebar stays short |
| D5 | Implementation notes and documentation tooling: unpublish, or keep under "Contributing" | A "Contributing" heading in Architecture, as the repo is public anyway |
| D6 | Which programs the examples use | Decided otherwise: the gallery in §3.5, chosen by what people want to run, and the same programs in fragments |
| D7 | Prose checks: a small in-repo script, or Vale | The script first; Vale later if wanted |
| D8 | Where wine's host-mode and own-launcher material goes: DocC articles, or a Library API page | DocC, beside the symbols it describes, where a rename breaks the build |
| D9 | The check-id index: one table with an example per row, or a section per id | A section per id, so an error message can link straight to it, as ShellCheck's wiki and Rust's error index do |
| D10 | What `docs/guide/` pages are called, and whether gallery examples are built in `swift test` or only linted and planned | `docs/guide/{start,concepts,how-to,troubleshooting}/…`; lint and plan in `swift test`, build the offline ones only |
