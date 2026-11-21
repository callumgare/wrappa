# Applying the spec review's decisions

> **Status: implemented in the spec, 2026-11-21.** All phases done.

The 2026-11-21 review of `docs/` found 57 items. Callum recorded a decision for
each (kept locally, in `.local/notes/review-answers.md`, the source of
truth; the full problem text and option wording are on the review page,
https://claude.ai/artifact/CaathNMqUQX9DbPChnrpaU). This plan applies them.

Spec only: no code exists, so there are no tests to add. Each phase ends with
the link and anchor check (every relative link and `#anchor` in `docs/`,
`AGENTS.md` and `README.md` resolves) and a grep for the old wording.

Deviations from Second Chance land as rows dated "Callum, 2026-11-21", in the
affected doc's table, or second-chance.md's for the Wrappfile language. New
terms get a glossary row and section.

## Phase 0: repo hygiene (items 1, 2B part one) — done

- [x] `.gitignore`: `.DS_Store`, `.local/`.
- [x] `assets/GenericWrappIcon copy.icon` moved out of the repo, to
  `.local/attic/` (it isn't an exact copy: its layers are placed differently).
- [x] Index: `docs/wrappfile.md` (deleted) and the foundation plan (now
  local-only) unstaged.
- [x] Initial commit.

## Phase 1: mechanical fixes (C, D, 2B, 3, 24, 25) — done

| Item | Change | Files |
| --- | --- | --- |
| 2B | Move `2026-11-16-language-core.md` and `done/2026-11-14-states-and-signals.md` to `docs/historical-plans/`, with a status line "Implemented in the spec, 2026-11-21". Remove `.local/plans/done/`. Links from committed docs into `.local/` become prose (AGENTS.md:7 foundation plan, implementation-notes.md:251 and :296 the language review). Links in frozen plans into `.local/` are marked inline as post-implementation edits, dated, with who and why. | AGENTS.md, implementation-notes.md, historical-plans/* |
| 3 | "Don't consult Second Chance's code" moves out of AGENTS.md into implementation-notes.md, as an agreed rule beside its Wine-shutdown exception (:239). AGENTS.md keeps a one-line pointer. | AGENTS.md, implementation-notes.md |
| 18 | `START --ready-when=server-up Resources/server/run --port=8123 AS server`; declare `SIGNAL server-up ON NET::PORT-OPEN 8123` in instructions.md's example. | instructions.md:924, extension-points.md:598 |
| 19 | Add `USE wine` (or a comment saying it's assumed) to the `RUN wine C:\…` examples. syntax.md § "A raw command" gains a bullet: `\` reaches the shell, which removes it, unless a command runner reads the command first. | syntax.md:21, instructions.md:617/1285/1286, processes-and-mounts.md:16/18/36, extension-points.md:547 |
| 20a | `STATE answer`. | types.md:196 |
| 20b | `"value": ["arial", "times"]`. | extension-protocol.md:601 |
| 20c | Drop "as `remove` is on a `LAUNCH`'s". | stores.md:39 |
| 20d | STORE: "which steps below it can mount, and a launch reaches by its folder, `${store.<name>}`". | instructions.md:1397 |
| 20e | `ON CPU-IDLE` inside the module. | instructions.md:919 |
| 20f | Fetch mount: `unpack=true` or `unpack=<path in archive>`; `member=` goes. | instructions.md:1105 (+ grep) |
| 20g | `RUN mkdir -p drive_c && echo ${state.arch} > drive_c/arch.txt`; `mkdir -p some && …`. | execution-model.md:199, states-and-signals.md:181 |
| 20h | `STATE foo --kind=object = {bar: 4}`. | syntax.md:147 |
| 20i | `${input.edition}`. | states-and-signals.md:82 |
| 20j | `CONST patches` becomes an object keyed by id. | syntax.md:175, value-expressions.md:67, input.md:75 |
| 21a | Options come before `=`, and before a raw command or a LAUNCH program. | syntax.md:99/133/145–150 |
| 21b | "work there as anywhere" (drop "`--when=` and `--latest` stay"). | execution-model.md:253 |
| 21c | Armed: add `--fail-when`/`--done-when`, and "until first trigger". Step: "Every step is keyed, and a layer is kept after some". | glossary.md |
| 21d | "Without FROM, the stage starts from an empty tree, and, with a target, from what the top level recorded." | instructions.md:1244/1249 |
| 21e | Updates: `previous` is the old app's `Contents/` folder; "a clone of the old app's files; its launch is the update stage's own, or the top level's". | second-chance.md:117/120 |
| 21f | Confirm the three proposed deviations as Callum's, 2026-11-21. | second-chance.md:81/82, app-runtime.md:125 |
| 21g | "the top level as a stage sees it" in instructions.md too. | instructions.md:829 |
| 22a | AGENTS.md table: `::` not `:`, scope blocks include `SIGNAL`; overview.md "from `ADD` to `WHILE`". | AGENTS.md, wrappfile/overview.md:11 |
| 22b | AGENTS.md uses the goals doc's principle-1 heading. | AGENTS.md |
| 22c | Typos. | AGENTS.md:12/47/89/141, goals-and-principles.md:44–80 |
| 22d | Principle 2: "A program run in an environment of its own sees only that environment. A Wine prefix has no links to the Mac's file system unless the Wrappfile makes them." | goals-and-principles.md:93, AGENTS.md |
| 24 | Publish list gains execution-model.md, glossary.md, extensions/*.md. | documentation-tooling.md:101 |
| 25a | `wrappa build --lock-wait <duration>` (default 30 min), and the Swift API's equivalent. | cli.md, stores.md:31 |
| 25b | `--out` onto an existing app replaces it when the bundle id is the same; otherwise fails unless `--force`. | cli.md:205 |
| 25c | Exit codes: 0 success; 1 failure (`lint` on errors only, `fmt --check` when unformatted); 2 bad arguments. | cli.md:23 |
| 25d | `fmt` finds `Wrappfile` and `*.wrappfile`, and takes `--allow-path`. | cli.md:242 |

## Phase 2: design changes (B, 23) — done

| Item | Decision | What changes | Files |
| --- | --- | --- | --- |
| 4A | Each `${…}` in a raw command becomes one shell-quoted word; a list, one quoted word per item. `$${HOME}` still reaches a shell variable. | Rewrite § "A raw command"'s substitution rule; RUN's description of `/bin/sh -c`; check examples that relied on splitting. Deviation row. | syntax.md:190–213, instructions.md:988, second-chance.md |
| 5B | Docker's rule: a comment is only a line of its own; a later `#` is the shell's. | § "A raw command", § comments; `AS` after a raw command reads the same way. Deviation row if Second Chance differs. | syntax.md, second-chance.md |
| 6A | `REGISTER` and `USE` may not be inside `IF`, loops or `TRY`. A `FROM` given a value must be a path. | Make the "a line's structure never depends on a value" claim true; lint errors listed. | execution-model.md:125, blocks-and-scope.md, instructions.md (REGISTER, USE, FROM), cli.md lint list |
| 7B | Records hold values only. `REGISTER KIND` takes value kinds. Wine's `session` drops `server`; the process is passed as its own `PARAM`. | types.md handle/value rules; REGISTER KIND; the session example. | types.md:46/259, instructions.md:862, extension-points.md (if used) |
| 8B | `APP --entitlement=<key>`, accumulating through `FROM` as a set. `wine::prefix` declares Wine's. The plan lists the combined set; a build fails early on a symlink leaving the bundle. | APP option; signing section; plan output; isolation. Deviation row. | instructions.md (APP), cli.md:225–233, planning.md, isolation.md, second-chance.md |
| 9A | In a launch, `platform.*` is the Mac the app is opened on (known when reached); in a build, the building Mac. | value-expressions namespace table; LAUNCH. | value-expressions.md, instructions.md:527, execution-model.md |
| 10B | Both launch forms start in `Contents/`. A program that writes to its working folder needs a launch block that starts it from a store. | LAUNCH; app-runtime launching; isolation. Deviation row in app-runtime.md. | instructions.md:457/562, app-runtime.md:46/72, isolation.md:375–377 |
| 11A | `ADD --chmod=<mode>` (octal), as Docker's. | ADD option; fix blocks-and-scope's simplest Wrappfile. Layer key includes the mode. | instructions.md (ADD), blocks-and-scope.md:493, layers.md |
| 12A | A module states its own id (`MODULE com.example.wine`), which owns its stores. Cross-app sharing names a group: `--shared-by=group:com.example.sign-in`. | New `MODULE` instruction; store ownership; CLI store commands; principle 2's wording. New glossary terms (owner, group). Deviation row. | stores.md:19, modules/overview.md:119/123, instructions.md (STORE, new MODULE), cli.md, goals-and-principles.md, glossary.md, second-chance.md |
| 13A | Key every input: a store mount adds a fingerprint of the store's contents; a `FROM <path>` stage's keys start from the folder's fingerprint; every executable handler's implementation is in the key. | Layer key list. | layers.md:7, executable-handlers.md, stores.md |
| 15A | Protocol on fd 3 (`WRAPPA_PROTOCOL_FD`); stdout joins stderr as the log. A repeatable option is `"type": "array"` with `"wrappa:repeat": true`. | Transport section; options schema; WrappaExtensionKit notes. | extension-protocol.md:15/188, executable-handlers.md |
| 16A | Risks noted as ideas (process containment, App Sandbox can't do per-step profiles, `sandbox-exec` can't nest). RUN's wait for leftover processes is limited to ten seconds, as STOP's. The download cache clones a shared file before hashing it. | | implementation-notes.md, instructions.md:1051, processes-and-mounts.md, caching.md:44, isolation.md:236 |
| 17a | "JSON without escapes". A quoted text uses `""` and has no other escapes; lint points at `\"` in an expression. | | syntax.md:161, cli.md lint list |
| 17b | `--one-of` comma form: split at commas, each part read by the slot's kind; otherwise a list. | | types.md:92 |
| 17c | `APP --icon` is a `path`. | | types.md:59, instructions.md:216 |
| 17d | `{"$ref": "#/$defs/wine::session"}`; kinds live in `$defs`. | | types.md:152, extension-protocol.md |
| 17e | `--kind=integer` ↔ `"type": "integer"`. | | types.md, executable-handlers.md:562 |
| 17f | `--plist=<key>:<type>=<value>` for a new key (`bool`, `int`, `real`, `string`); fix the example. | | instructions.md:307/332–347 |
| 17g | INI sections and keys match ignoring case. Line endings and encoding (UTF-8, or UTF-16 with a BOM) are kept, and added lines follow them. | | instructions.md (EDIT --ini) |
| 23B | Followed values, elements, choices and `--bind` leave the core docs until the ui module lands. The execution model has two timings: known when planned, known when reached. | Remove from execution-model.md, glossary.md, and any other core doc; the ui plan keeps them. | execution-model.md:91 etc., glossary.md, AGENTS.md table row, grep for `followed`/`--bind`/`element`/`choice` |

## Phase 3: open questions decided (E) — done

| Item | Decision | Files |
| --- | --- | --- |
| E1A | A stage built FROM a module's stage inherits its declarations under the module's name (`${wine::state.drives}`, `WINE::INSTALL`). Replaces "Not decided yet". | blocks-and-scope.md:484, extension-protocol.md:661, modules/overview.md |
| E2A | A `watchable` provider: `signature` for arguments and fields, then a `watch` request that streams `trigger` messages while armed, ended when disarmed. | extension-protocol.md, extension-points.md:617, executable-handlers.md |
| E3A | The builder's events and `--events json`'s shape are specced before the builder. Recorded as a decision and a to-do in the docs; the spec itself is a later plan. | states-and-signals.md:107, cli.md |
| E4A | The plan's JSON schema (at least `launch`) is specced before the planner. Recorded the same way. | planning.md:61 |
| E5A | Launches are unsandboxed in the first version: a decision, stated plainly. | isolation.md, instructions.md (LAUNCH), app-runtime.md |

## Finishing

- [x] Link and anchor check passes; no stale wording left (grep).
- [x] AGENTS.md's table matches `docs/` (rows for the two moved plans aren't
  needed: the folder has one row).
- [x] This plan copied to `docs/historical-plans/2026-11-21-spec-review-decisions.md`,
  with links into `.local/` as prose.

## What was interpreted

- **8B**: a symlink leading out of the app fails the build at the step that
  made it (the plan can't see the tree), not at planning.
- **10B**: the store example starts the program with
  `cd ${store.data} && exec "$$OLDPWD/…"`.
- **12A**: `MODULE <id>` is required only of a module that declares a store
  or lock; a group store is owned by the group (`<group>::<name>`); module
  names may no longer be `all`, still not `app`.
- **13A**: a `FROM <path>` stage's clone isn't a layer, but its steps are,
  keyed from the folder's fingerprint.
- **17f**: a new plist key without `:<type>` is still a string.
- **E2**: the watchable's needs come with its `signature`; `unwatch` is a
  request of wrappa's, answered before the `watch` is; a block handler for
  a watchable stays undecided.
- **E3, E4**: recorded as decisions to specify first, not specified here.
