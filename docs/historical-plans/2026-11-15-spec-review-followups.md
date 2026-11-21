# Spec review: follow-ups

Draft, Claude, 2026-11-15. The spec review
(https://claude.ai/artifact/LLMWvRUc5xRanJA4HWoTHZ) gave 50 items. Callum
answered them on 2026-11-15. The items he accepted, or answered with a clear
alternative, are in the docs. This file recorded the ones that needed another
decision; all are now in the docs.

## Applied 2026-11-15

- **Accepted as recommended:** 3, 5, 8, 9, 11, 15, 16, 18, 19, 20, 22, 23, 26,
  and the fixes 30, 31, 33 to 50.
- **With Callum's notes:**
  - 2: ad hoc signing, `--sign <identity>`.
  - 4 and 29: no `--env`.
  - 12: a body reads the using stage's copy of a state.
  - 13: a process is started once in a target.
  - 14: `FROM <path>` copies a folder.
  - 17: nesting table.
  - 21: the download cache stays shared, re-checked by each other account.
  - 27: an input that's given but not read is a warning.
  - 28: the stale launch notes are rewritten.
  - 32: the Wrappfile's `$` rules come first.
  - 34: the icon is in `assets/`.
  - 43: `--shared-by=app|all`.
- **Left alone:** 25.

## Applied after the second round

- 7: a launch-only value is marked unknown when its use is planned, and the
  launcher fills it into the execute step's input.
- 1: a launch mounts nothing. `${store.<name>}` is a store's folder, read
  only in a `LAUNCH` block; the launcher makes the stores a launch reads and
  holds their locks; seeding at launch is a step. Real mounts (disk-image
  stores via `hdiutil attach -mountpoint`) are set aside for later.
- 6: `REGISTER COMMAND-RUNNER` (Callum's name). Path schemes only resolve
  and download.
- 24: a script's interpreter is found from the key before its step: the
  interpreter record, then that key's layer, then an `ADD`'s source, and
  only otherwise when the build reaches the step.

- 10: a process a handler runs (a code instruction's use, or a command a
  runner runs itself) is told its name (`as`), answers with one execute step
  marked `process`, and sends `started` (`path`, `pid`) from its work; its
  standard error is the process's `.stderr`.

Every item is now applied or left alone.
