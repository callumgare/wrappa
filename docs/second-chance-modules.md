# Second Chance's module features (set aside)

Second Chance's modules are more than imported `.wap` files: each is a folder
with a `module.yaml`, Swift engines that run programs (Wine, ScummVM, DOSBox,
Basilisk II), and syntax of its own. wrappa's modules are `.wap` files imported
with `USE` ([modules/overview.md](modules/overview.md)). Everything else Second Chance's modules
do is collected here, set aside to come back to. None of it is part of
wrappa's spec, and a `.wap` file using any of it fails to parse.

> **Status: set aside, 2026-11-13 (Callum).** Nothing here is decided for
> wrappa. It records what Second Chance has, and what was found while looking
> at it.

## The syntax

| Syntax | Is, in Second Chance |
| --- | --- |
| `USE <module>[@<constraint>] [AS <name>]` | Adds a module by id and version, and what it depends on: its instructions, functions, path types, options and mount fields become the stage's. |
| `FROM --module=<module>[@<constraint>] <stage>` | Starts a stage from a module's stage. A stage built from another keeps its modules. The older `FROM <module>@<v>/<stage>` is refused, and `fmt --migrate` rewrites it. |
| `<MODULE>.<INSTRUCTION>` (`WINE.REGISTRY`), and `MODULE.<MODULE>.<INSTRUCTION>` | A module's instruction. A module's name can match a core instruction, and the core always wins. |
| `DO <module>.<function>` | A module's function. |
| `--<module>.<option>=…` on a core instruction | A module's option: `LAUNCH --wine.graphics=direct-draw`, `RUN --wine.colors=256`, `--wine.display-mode`. |
| `<module>.<field>` in a `--mount=` | A module's mount field: `dosbox.overlay`. |
| `<type>:<path>`, and a short form a type claims (`C:/…`) | A module's path type, naming the engine that handles it: `wine:`, `dosbox:`, `scummvm:`, `basilisk:`, `steam:`, `big-fish:`. |
| `module:<id>:/<path>` | A module's file. The older `module:<id>/<path>` is refused, and `fmt --migrate` rewrites it. |
| `${module.<name>.…}`, `${self.…}`, `${<module>.…}` | A module's version and data. |
| `WATCH --<module>.<watch>` | A module's watch (`--wine.busy`). |
| An option whose value is a store (`--sign-in-store=sign-in`), and module stores (`steam:sign-in`) | A module's own executor working with its stores. |
| A module option holding a file (`--answer-file=assets/disc.iss`) | A file of the bundle's folder, read only if allowed. |

## Engines

> **Path types have come back as path schemes**: a `.wap` file or module
> registers one with `REGISTER PATH-SCHEME`, its handler a block or a
> program, not an engine. Its full form is URL-style (`wine://C:\…`), not
> `wine:C:/…`, as `::` now names a module's things; a short form (`C:\…`)
> works as here ([extensions/extension-points.md § "REGISTER PATH-SCHEME"](extensions/extension-points.md#register-path-scheme)).
> It only resolves and downloads: a `RUN` is handed to a command runner
> (`REGISTER COMMAND-RUNNER`) instead of a scheme, and `LAUNCH <program>`
> to nothing ([extensions/extension-points.md § "REGISTER COMMAND-RUNNER"](extensions/extension-points.md#register-command-runner)).

- **A `RUN` whose first word is a program of a module's path type** goes to
  that module's engine, with the rest as its arguments, and no shell is
  involved. Only a `RUN` no module of the stage takes is a shell command.
- **A `LAUNCH` whose program has a module's path type** is started by that
  module: Wine's desktop, Steam, DOSBox. `LAUNCH --fallback=<program>` is for
  these, offering the person a run without the launch's launcher.
- **`${program.…}`** is known once the engine says which program it ran, and
  a module's watches (`--wine.busy`) are there only in a step its engine runs.
- **At runtime**, a module can start services before the program, ask for a
  save warning, notice a launch that stalls, and collect a diagnostics
  bundle. The core does none of it.

## Isolation in an engine

An engine shows its program only its own world. In Second Chance, the wine
module's prefix has a C: drive and no other (`WINE.DRIVES --only=C:`, Z:
included), and its user folders aren't linked to the person's
(`isolate_home`). A Windows program can still name a Mac path through Wine
(`\\?\unix\`), so this only guards against accidents.

A sandbox can refuse what Wine's drives can't. Tried 2026-11-13, with Wine
11.0:

- **Wine runs under a deny-by-default `sandbox-exec` profile** once it may use
  local sockets (`network-bind`, `network-inbound` and `network-outbound` for
  Unix sockets, for `wineserver`) and `mach-register`, as well as
  `mach-lookup`, `ipc-posix-shm`, `iokit-open` and `file-ioctl`.
- **A write through `Z:` to the home folder was refused** ("Access denied"),
  and a ping failed.
- **Its one distributed notification is refused.** `WineAppWillActivateNotification`,
  posted with its PID, prefix and config folder, asks other Wine processes of
  the prefix to give up the front on macOS 14 and later. A sandboxed process
  may post only a bare name, so it's dropped: one program is unaffected, but
  Wine programs passing focus to each other may not. `distributed-notification-post`
  can be allowed, but takes no name filter: allowing it allows every
  notification, to any listener.
- **Not tried**: a program with a window, audio, controllers, or the network.

## Left out of the CLI

Second Chance's `wrapp-builder` has `--modules`, `module` and `engine`
commands, and `build --template`. `wrappa` has none of them ([cli.md](cli.md)).
