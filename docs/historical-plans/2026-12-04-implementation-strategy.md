# Plan: implementation strategy

Date: 2026-12-04. Status: agreed 2026-12-09 (see "Decisions"); revised
2026-12-09 after review; M0 next.
Callum and Claude.

## Goal

Move from a spec to code without losing the spec as the source of truth.
This plan sets how the implementation is ordered, tested and planned. It
replaces the "Phases" section of
[the foundation plan](2026-11-10-wrappa-foundation.md). The layout and
decisions recorded there stand, except where a decision below changes them.

## Agreed so far

- **The spec stays the source of truth.** When code has to disagree with it,
  the doc is fixed in the same commit (AGENTS.md § "Maintenance").
  *Agreed, Callum, 2026-12-04.*
- **Second Chance is not a test oracle.** wrappa's spec differs from it
  enough that comparing outputs would mostly report deliberate deviations.
  Moving Second Chance onto wrappa is its own piece of work, after wrappa
  is ready. *Agreed, Callum, 2026-12-04.*
- **Signing with only a stock Mac's tools works.** Callum has confirmed
  it, so it needs no spike. *2026-12-04.*
- **The no-Xcode goal is tested later, on a Mac without the tools.** No
  test harness hides the developer tools: a build can't run inside such a
  sandbox, as a `RUN`'s own sandbox can't nest in it, and each step's
  deny-default profile already refuses the tools. Until then, a cheap
  check that the launcher links only `/System` and `/usr/lib` runs from
  M1. *Agreed, Callum, 2026-12-09.*
- **Lint check ids are assigned as each milestone needs them**, not
  enumerated ahead. *Agreed, Callum, 2026-12-09.* See "Lint diagnostics".

## Testing

### Spec-first fixtures

Tests for behaviour the spec pins down exactly are written **before** the
code, as data. They need no knowledge of the code's functions, because
they test the boundaries the spec defines:

| Boundary | Spec | A case holds |
| --- | --- | --- |
| Wrappfile → plan | building/planning.md § "The plan as JSON" (`wrappa-plan/1`) | `Wrappfile` (+ modules, inputs), `plan.json` |
| Wrappfile → lint diagnostics | cli.md § "What it checks" | `Wrappfile`, `diagnostics.json` (check ids and positions, not message text) |
| `fmt` | cli.md § "The style" | `input.wrappfile`, `expected.wrappfile` |
| Build → events | states-and-signals.md (`wrappa-events/1`) | `Wrappfile`, `events.json` |
| `launch.json` → the launcher | app-runtime.md § "Launching" | `launch.json`, what the launch did (files written, exit code) |
| Stores and locks | stores.md, swift-api.md § "WrappaRuntime" | a store's folder and lock as a build leaves them, read back by `WrappaRuntime` |
| Executable handler messages | extensions/extension-protocol.md | a scripted fake handler and the transcript it expects |
| CLI | cli.md | arguments, exit code, and JSON output (never plain-text wording) |

- **Layout**: `Tests/Fixtures/<area>/<case>/`, one folder per case, with a
  `case.json` holding its citations (`docs/<file>.md § "<heading>"`), and
  where useful a sentence saying what it shows. A small runner
  (parameterised Swift Testing) finds and runs every case.
- **The Mac's facts are given, not read.** A plan reads the Mac it's made on
  (`${platform.arch}`, `${platform.macos}`, volumes, full paths). The
  planner takes these as an input, which the library fills from the real
  Mac; `case.json` gives them for a case. Expected files may use
  placeholders (`$CASE_DIR`, `$HOME`) that the runner substitutes before
  comparing.
- **Comparing** (D4): a spec-first case is a **subset match**. Every key in
  the expected JSON must be in the output with a matching value; other keys
  are ignored. Arrays match element by element and by length. `null` means
  present and null; `{"$absent": true}` means the key mustn't be there. An
  "in order, among others" marker (`{"$inOrder": […]}`) is added in M3 for
  events. Full golden files, with paths normalised, come later as
  regression tests generated from working code, once the output settles
  (around M3).
- **Writing the fixtures is a spec review.** A case whose expected output
  can't be written with confidence marks a gap in the spec, which is fixed
  in the spec before the case is written. Known gaps for M2's pass, in
  `wrappa-plan/1`: whether declarations (`STATE`, `SET`, `CONST`, `ON`,
  `TRIGGER`) and decided `IF`s stay as nodes in a build's `steps`, how a
  handle is encoded as a value, and what `at.file` is relative to.
- **Fixtures are written in a separate pass from the code**, before each
  milestone, so they reflect the spec rather than the implementation.

### Lint diagnostics

- **Each check has an id**: kebab-case, like `WrappaError`'s codes
  (`unknown-instruction`, `state-read-before-set`), in a column of cli.md
  § "What it checks", so the doc stays the one list. A problem carries its
  check's id.
- **Ids are given per milestone**: its fixture pass gives ids to the checks
  it covers. An error the spec doesn't list, found while coding, gets an id
  and a line in cli.md in the same commit. Ids may be renamed freely until
  v1 ships.

### Unit and integration tests

- Unit tests for internals are written alongside the code, as usual,
  citing the docs where they test a stated requirement.
- Integration tests build real apps into a temporary folder. They are
  kept small (no large downloads; a local HTTP server stands in for the
  network) because disk space is short.
- **"Opens" is checked without the GUI**: a test runs the built app's
  launcher executable directly, the launched program writes a marker
  file, and the launcher exits 0. Opening through LaunchServices needs a
  login session, so it's a manual check per milestone.

## Planning depth

- **Up front (this plan)**: the milestone order, what each milestone
  delivers and when it's done, the test approach and the package's targets.
- **Before each milestone**: its own plan, under `.local/plans/in-progress/`,
  covering module structure, key types and the data passed between
  targets. It's moved to `docs/historical-plans/` when done.
- **Not planned ahead**: individual functions. The fixtures constrain
  behaviour; the code's shape is decided as it's written.

## Risks, spiked first

The macOS-hard items from implementation-notes.md § "Risks the spec review
found" are tried with throwaway code before the fixtures assume them. A
result that makes part of the spec infeasible changes the spec first.

| Spike | When | Question | Result |
| --- | --- | --- | --- |
| Per-step `sandbox-exec` | done | A generated profile per step: paths, network, children, nesting, Rosetta, hiding the developer tools | **Works** (2026-12-04). Deny-default per step, paths, network on/off, children and daemons kept in, Rosetta, `-f`/`-D`. Nesting fails, confirming a sandboxed caller can't build. Findings in implementation-notes.md § "A step's sandbox profile"; code: `.local/spikes/2026-12-04-sandbox/` |
| Containing a step's processes | done | Finding and stopping what a `RUN` started, including a daemon that calls `setsid()` | **Works when sandboxed** (2026-12-04): a per-step marker rule checked with `sandbox_check`; best effort unsandboxed. Findings in implementation-notes.md § "Risks the spec review found"; code: `.local/spikes/2026-12-04-processes/` |
| Signing | done | Ad-hoc signing with a stock Mac's tools | Works (Callum) |
| The launcher as a resource | done | Shipping a universal launcher binary as a resource of the `Wrappa` product, with a revision the library checks | **Works** (2026-12-09): a checked-in universal binary as a `.copy` resource, its revision a hash of its sources, two tests keeping them in step; wrappa finds the resource bundle itself. Findings in implementation-notes.md § "The package's layers"; code: `.local/spikes/2026-12-09-launcher-resource/` |
| The launcher's windows | done | Finding a launched program's first window (a grandchild's, as Wine's), and handing it the front under macOS 14+'s cooperative activation | **Works, with no permission prompt** (2026-12-10). Poll `CGWindowListCopyWindowInfo` (pid, bounds, layer without Screen Recording; only titles need it); the window's owner is the launcher's by responsible pid (private SPI, survives double fork, `setsid` and an emptied environment), then the launch's environment variable, then the parent chain; `NSRunningApplication.activate(from:)` hands it the front while the launcher is active (refused, rightly, when the person has gone elsewhere); Dock click and ⌘-Tab forward via reopen and did-become-active; a bare AppKit program shows a Dock icon of its own the launcher can't hide; loading and error windows are plain AppKit, still only `/System` and `/usr/lib`. app-runtime.md clarified (which windows count, "if the app is still in front", which ⌘Q quits, the program's own Dock icon). Findings in implementation-notes.md § "The launcher's windows"; code: `.local/spikes/2026-12-10-launcher-windows/` |
| A handler's socket on fd 3 | done | Does a socketpair end handed to a handler as descriptor 3 work both ways under `sandbox-exec` (build and planning profiles), for a Swift program and `/bin/sh`/`/bin/zsh` scripts? | **Works, no extra sandbox rules** (2026-12-10): 9/9 cases, 1 MiB messages, full duplex (wrappa reads on its own thread; the buffer is 8 KiB). Grandchildren inherit fd 3 and wrappa can't stop that, so the handler's exit (not EOF) ends it: drain, `shutdown(SHUT_RDWR)`, ignore the rest. wrappa's end close-on-exec (`fcntl`; no `SOCK_CLOEXEC`) and `SO_NOSIGPIPE`; spawn with `SETSIGDEF`. Code: `.local/spikes/2026-12-10-handler-fd3/` |
| Testing Wine | done | Testing the wine module within "no large downloads", and attaching a disk image for the prefix | **Works, with a local build and the null driver** (2026-12-11). Tests get Wine from a local `wine-mac-builds` archive through a test-only version-table entry served by the test HTTP server, skipped (saying so) without one: 15 s to unpack (960 MB), clones ~25 MB, but Rosetta translates again at each new path (+4-14 s), and a prefix is ~330 MB of copies and 7-25 s of `wineboot`, so few real-Wine tests sharing one cache. Headless and sandboxed with Wine's null driver (`Graphics=null` seeded in `user.reg`), no window; the mac driver shows `wineboot`'s dialog, and in a step's sandbox needs WindowServer's services or hangs. wineserver needs five sandbox rules (`/tmp/.wine-<uid>`, its socket and Mach name). `wineserver -k` 0.2-0.4 s. The disk image is quick and reliable (attach ~1 s, ULFO 115 MB), but only unsandboxed; detaching with Wine alive needs `-force` and orphans Wine; `.fseventsd/no_log` must be in the source folder; a shadow starts at ~150 MB. Findings in implementation-notes.md § "Testing Wine"; code: `.local/spikes/2026-12-11-testing-wine/` |

## Milestones

Each milestone ends with its fixtures and tests passing, its docs current,
its plan moved to `docs/historical-plans/`, and a manual check that a
built app opens. The order is a walking skeleton first, then each layer
widened. A milestone's lint, plan and fmt are complete **for what it
covers**: later milestones add fixtures to the same areas.

Sizes are rough and relative (S, M, L, XL).

| # | Milestone | Size | Delivers | Done when |
| --- | --- | --- | --- | --- |
| M0 | Scaffolding | S | The root and `cli/` packages with the targets (D2), the fixture runner, the citation check, `swift format` and SwiftLint, `Scripts/check` | `Scripts/check` passes; see its plan |
| M1 | Walking skeleton | M | A Wrappfile with `APP` (its id from `--default-id`), `ADD` (a local file), `RUN` and `LAUNCH` (a Mac executable) planned, built and signed into an `.app` that opens, through the library's API and `wrappa plan`/`wrappa build`. The parser reads the one line shape generically from the start; only these instructions' signatures exist. `RUN` gets a fixed deny-default profile, with no allowed paths, network or containment. A `launch.json` with the schema's required parts, empty where M1 has nothing. `Info.plist`, ad-hoc signing, the default icon (prebuilt). The build goes to a new destination only. Its plan decides the instruction model (implementation-notes.md § "Code instructions") and which events M1 emits | The marker-file check passes; the launcher links only `/System` and `/usr/lib`; the app opens by hand |
| M2a | Syntax | M | The lossless tree, words and quoting, options, `=`, `AS`, bodies, every instruction's signature, binding. `wrappa fmt` complete | fmt round-trips every fixture; binding checks have ids |
| M2b | Values and types | M | `${…}` and expressions, namespaces, types and schemas, `CONST`, `INPUT`, `PARAM`, `FIELD` | value and type fixtures pass |
| M2c | Stages, scope, modules | M | `STAGE`/`FROM`, both kinds of scope, `USE`, `::` names, `DIRECTLY`, the default build | scope and module fixtures pass |
| M2d | Control flow and registering | M | `IF`, `FOR`, `WHILE`, `REPEAT`, `TRY`, `BREAK`, `REGISTER INSTRUCTION` blocks, `RETURN`. `LAUNCH` blocks planned into the plan's expression JSON (M4 runs them) | `wrappa lint` and `plan` complete for everything above |
| M3 | Building | XL | The layer and download caches, `ADD` from URLs and unpacking, `EDIT`, mounts, stores and locks, states, signals and the builder's events, `ON BUILD END`, `START`/`STOP`/`WAIT`, allowed paths, the network and containment (with the `sandbox_check` C target), `space`. Staging and installing (the atomic swap, refusing a running app or another bundle id), `inspect`/`AppInfo`, `WrappaError`'s codes, `Info.plist` merging, the full signing rules, the folder checksum. `wrappa store`, `clean layers`, `hash`. Its plan may split it | Plan fixtures for stores, signals and `space` pass; build and event fixtures pass |
| M4 | Launching | L | The block form of `LAUNCH` run, the launcher's runtime (app-runtime.md § "Launching": loading and error windows, quitting, logs, Dock and App Nap), stores and locks at launch, `APP --executable`, the public `WrappaRuntime` | `launch.json` and store fixtures pass |
| M5 | Extensions | L | The remaining extension points, executable handlers and `wrappa-extension/1`, `WrappaExtensionKit`, in-process handlers and their transport, lint and fmt asking handlers, unpacker candidates, `wrappa module` | handler-message fixtures pass |
| M6 | Core modules | XL | The core modules' generated Swift (implementation-notes.md § "Core modules: generated Swift"), `rosetta`, then `wine` with `WineKit` and `WineHostKit` | its plan sets this, after the Wine spike |
| M7 | Website | M | Per the foundation plan's former phase 4 (D6); hosted on Cloudflare, deployed with `cf` to `wrappa.cals.cafe` (Callum, 2026-12-11) | the site builds and publishes |

## Decisions

Decided by Callum, 2026-12-09, on the decision page.

| # | Decision | Outcome |
| --- | --- | --- |
| D1 | What v1 includes | **The spec as it stands**: everything in `docs/` as of 2026-12-09 (commit `5e9cb75`), the wine and rosetta core modules included. Nothing from in-progress plans |
| D2 | The package's targets | **The implementation notes' layers**: `WrappaSyntax`, `WrappaPlanner`, `WrappaExecutor`, `WrappaRuntime`, a product per core module, the compiled launcher a resource of `Wrappa` (implementation-notes.md § "The package's layers"). Replaces the foundation plan's layout |
| D3 | When fixtures are written | **Per milestone**, in a separate pass just before its code |
| D4 | How a fixture's output is compared | **Subset now, golden later** (see "Spec-first fixtures") |
| D5 | Changes to the spec during implementation | **Feature freeze for v1**: fixes and clarifications go in freely; new features may be specced but are marked v1.x and not built until v1 ships. **Except** a feature found to be necessary for Second Chance to move onto wrappa, which may join v1 (AGENTS.md § "Maintenance") |
| D6 | When the website is built | **Last**, as M7 |

## Checklist (from AGENTS.md)

- [ ] Each milestone's plan has full tests for its requirements, citing
  their doc sections
- [ ] This plan copied to `docs/historical-plans/2026-12-04-implementation-strategy.md`
  when M7 is done
- [x] `docs/implementation-notes.md` updated with what the spikes found,
  and the notes this plan takes up pointed at it
- [ ] AGENTS.md updated with the build and test commands and the layout,
  in M0
