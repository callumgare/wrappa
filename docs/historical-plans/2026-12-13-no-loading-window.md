# No loading window

> *Post-implementation, 2026-12-20, Claude (moving it from `.local/plans/in-progress/`): implemented 2026-12-13 in d3c034df, whose changes cover each step below (whether the GUI checks were run in a slot isn't recorded).*

*2026-12-13.* The launcher stops showing a loading window and stops waiting for
the launch's first window. Callum's decision: the behaviour comes back later as
something an app opts into, through the ui module
(`.local/plans/in-progress/2026-11-16-ui-module.md`, whose `UI::STATUS` and C7
assumed the core's loading window; that plan needs revising when it's picked
up).

## Decisions (Callum, 2026-12-13)

| # | Question | Decision |
| --- | --- | --- |
| N1 | The loading window | **Gone.** Nothing is shown while a launch starts, and nothing waits for or watches for its first window. |
| N2 | The error window | **Shown only for a failure**: a step that fails, a program that exits non-zero or is ended by a signal (not a quit), or the launcher's own failure (a launch it can't read, a store refused, a program missing). A launch that succeeds just ends, whether or not it opened a window. As nothing watches for a window, a failure after a window appeared shows it too. |
| N3 | The Dock | **The launcher stays a regular app in the Dock**, with Quit in its Dock menu and ⌘Q; clicked, or chosen in ⌘-Tab, it brings forward the newest process of the launch with a window on screen. It no longer brings a program forward when its first window appears; a program's window comes forward as macOS brings it. |
| N4 | Rosetta's wait | **Only macOS's own prompt.** The wait is written to the launch's log; Quit in the Dock menu (or ⌘Q) ends a wait that never finishes. The hook a core module says it's waiting through stays, and its text goes to the log. |

## Risk

- **A program that exits non-zero when it's done** (many Windows games under
  Wine) now shows the error window as it quits, where before only a failure
  before its window appeared did. If that turns out to be common, narrow N2:
  e.g. no error window for the program's own exit status, only for steps and
  the launcher's failures, or a per-app option.

## Changes

- [x] Spec: `docs/app-runtime.md` (Launching steps 1 and 4, the block form,
      "The loading and error windows" → "The error window", Quitting, When a
      launch ends, The Dock, a deviation from Second Chance), `docs/glossary.md`
      (Loading window removed, Error window), `docs/modules/rosetta.md`,
      `docs/modules/wine.md`, `docs/wrapp/instructions.md`,
      `docs/wrapp/stores.md`, `docs/isolation.md`,
      `docs/implementation-notes.md` (the launcher's windows), the fixtures'
      README.
- [x] Fixtures: `loading-shown`, `window-appeared` and `waiting` no longer
      recorded; `ended-before-window-exit-0` becomes a launch that ends with 0
      and shows nothing; citations updated.
- [x] Code: `LaunchUI` loses `showLoading`, `windowAppeared` and
      `showWaiting`; `LaunchSession` loses the first-window watch, keeps
      `newestWindowOwner` for the Dock; the error window only for a failure;
      `AppKitUI` loses the loading window, its alert says the app ended with
      an error; the rosetta handler's wait logged.
- [x] Tests: `LaunchWindowTests` and the session tests; the launcher's GUI
      checks (`Tests/LauncherGUI`, `Scripts/check-launcher-gui`), run in a
      slot.
- [x] The launcher and the revisions rebuilt; `Scripts/check`.
