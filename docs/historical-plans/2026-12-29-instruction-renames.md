# Instruction renames: fewer look-alike S instructions

Date: 2026-12-20. Status: implemented, 2026-12-29.

## Why

Seven instructions started with S and five with ST (`STAGE`, `START`,
`STATE`, `STOP`, `STORE`). `STAGE`, `STATE` and `START` share the same first
three letters and are the same length, so a `.wap` file is slow to skim.

## Decided

| From | To | Notes |
| --- | --- | --- |
| `STATE` | `VAR` | Pairs with `CONST`. Read as `${var.<name>}` (was `${state.<name>}`), modules' as `${<module>::var.<name>}`. `SET` stays. The concept is called a variable (the glossary's "state" changes too). Semantics unchanged. `VAR` was the name before 2026-11-14-states-and-signals.md; its meaning then was different (shadowing), now it's the current meaning. |
| `START <command>` | `RUN --detach <command>` | Callum, 2026-12-29, instead of `SPAWN`: Docker's word with Docker's meaning, and one S word fewer. `START` goes altogether ([below](#run---detach)). Settles processes-and-mounts.md § "Not decided yet"'s naming question. `ON PROCESS … --start` is unchanged. |

Added 2026-12-28, agreed with Callum:

| From | To | Notes |
| --- | --- | --- |
| `${const.<name>}` for a `FOR`'s item | `${loop.<name>}` | Every `FOR`, in a build or a launch. `const` then means only what `CONST` makes. A new namespace, so an item may share a name with a constant or a variable. The ui plan also sets, binds and removes an item as `loop.<name>`, without `${…}`; that part is built with the ui, not here. |

Every other "state" goes too (Callum, 2026-12-29): `ON STATE CHANGE` → `ON VAR CHANGE`,
`PARAM --kind=state` → `--kind=var`, check ids (`state-not-set` → `var-not-set`), and
`state`/`states` in the plan format and the protocol → `var`/`vars`.

## `RUN --detach`

- **It's today's `START`**, with the same options, block form and `WITH`. It isn't a
  step: it keeps no layer, and exiting with an error doesn't fail the build.
- **Only with `--detach`**: `AS <name>`, and `READY` in the `WITH`. `AS` isn't looked for
  without it, so `RUN say Save as draft` is as written.
- **Everything else a `RUN` takes works with it** (Callum, 2026-12-29), which `START`
  refuses today for no reason of its own:
  - **`MOUNT` in the `WITH`** is in place from before the process starts until its
    `STOP`, its `WAIT` or its stage's end. As with a `MOUNT` of its own, steps run meanwhile see it, and no layer is
    kept (none is while the process is alive).
  - **`--timeout`** counts from the process's start, and ends it as a `FAIL` in its `WITH`
    does.
  - **`--stdout`**, when built, sets the state once the process has succeeded, so it's
    read after `WAIT`.
- **`fmt` puts `--detach` first**, so it's seen when skimming.
- **`run.md` takes in `start.md`**, with a section of its own for detached runs.

## Considered, not taken

- `SIGNAL` → `EVENT` (clash with Unix signals): not now.
- `START` → `SPAWN`: decided first, then replaced by `RUN --detach` (2026-12-29).
- `STORE` → `VOLUME`: Docker's `VOLUME` is an anonymous mount point in the image, not a named folder outside the app.
- `STAGE`, `SET`, `STOP`: kept.

## To do

- [x] Spec: docs/wrapp/instructions.md (sections and anchors), states-and-signals.md, value-expressions.md, processes-and-mounts.md, syntax.md, blocks-and-scope.md, types.md, paths.md, check-ids.md, glossary.md, the Guide, examples/, and any other doc mentioning them. Cited headings that change need their citations updated.
- [x] Parser, planner, values (the `state` namespace), launcher and core modules' `.wap` files (Modules/), then `Scripts/rebuild-core-modules`.
- [x] The `loop` namespace: for.md, value-expressions.md, blocks-and-scope.md § "In a `FOR`", the `.wap` files with a `FOR`, the grammar and the language server.
- [x] Check ids whose names mention state/start.
- [x] Grammar (editors/grammar YAML), `Scripts/rebuild-grammar`, language server, highlighting.
- [x] Tests and fixtures; `Scripts/check --record-signals`.
- [x] AGENTS.md if it names either instruction.
- [x] Move this plan to docs/historical-plans/ when done.
