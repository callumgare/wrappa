# The rosetta module

A [core module](../glossary.md#core-module) for apps that run x86_64 code
on Apple silicon, through Rosetta. It has one instruction,
`ROSETTA::REQUIRE`, which says that what follows it needs Rosetta: it
checks the Mac that builds, and makes sure the Mac that opens the app has
it, asking macOS to offer it there if it hasn't.

```dockerfile
USE rosetta

STAGE game
  ADD --checksum=sha256:… --unpack https://example.com/drift-x86_64.zip Resources/game/
  ROSETTA::REQUIRE
  RUN Resources/game/make-index        # an x86_64 program, run at build
  LAUNCH
    ROSETTA::REQUIRE
    RUN Resources/game/drift
  END
END
```

> **Status: draft spec, nothing implemented yet.**

The [wine module](wine.md) uses it, so a Wrappfile never writes it for
Wine. One that runs some other x86_64 program writes it itself.

## Why a module, and not an x86_64 app

macOS offers to install Rosetta only when Launch Services opens an app
whose code is all x86_64. An app with any native code is never offered it.
Building every app that might need Rosetta as x86_64, as Second Chance
does, makes each need Rosetta whether it runs x86_64 code or not, and runs
its launcher translated.

- **The app stays native**: its launcher is universal, as wrappa's release
  builds it
  ([implementation-notes.md § "The package's layers"](../implementation-notes.md#the-packages-layers)),
  so an app that runs no x86_64 code never needs Rosetta.
- **Starting an x86_64 program from a native one doesn't offer Rosetta**:
  it fails with "Bad CPU type in executable" (`EBADARCH`). So the module
  puts a tiny x86_64-only app in the app, its helper, which it opens
  through Launch Services when Rosetta is missing, to have macOS offer it.
- **It's a module of its own**, not the wine module's, so any module that
  runs x86_64 code asks for Rosetta the same way.

## ROSETTA::REQUIRE

```dockerfile
ROSETTA::REQUIRE
```

"What follows needs Rosetta." A [code instruction](../glossary.md#code-instruction),
usable in a build and a launch, doing different things in each.

- **In a build**, it puts the helper in the tree, at
  `Contents/Helpers/Install Rosetta.app`, unless it's there already, so any
  number of modules can require it. On Apple silicon it also checks that
  the Mac that builds has Rosetta (`arch -x86_64 /usr/bin/true`, which
  fails without it), as the steps after it may run x86_64 code. The check
  is the step's work, run when the build reaches it: planning reads only
  the Mac's listed facts (`${platform.…}`), and Rosetta isn't one
  ([execution-model.md § "When a value is known"](../execution-model.md#when-a-value-is-known)).
  A build never asks anything
  ([cli.md § "wrappa build"](../cli.md#wrappa-build)), so without
  Rosetta the step fails, saying that
  `softwareupdate --install-rosetta --agree-to-license` installs it.
- **In a launch**, on Apple silicon, it checks for Rosetta. Without it:
  1. it opens the helper through Launch Services (`NSWorkspace`), which
     shows macOS's own prompt to install Rosetta, asking for an
     administrator's password itself;
  2. the loading window says it's waiting for Rosetta, and the step waits
     until the check passes, with no time limit, as other launch waits;
  3. if the person declines (opening the helper fails), the launch fails,
     saying the app needs Rosetta and how to get it.

  Used in a launch whose app has no helper (no `ROSETTA::REQUIRE` in its
  build), it fails the plan.
- **On an Intel Mac** it checks nothing, and does nothing at launch. The
  helper is still added, as the app may be opened on Apple silicon.

## The helper

- **It's built in wrappa's CI** and ships prebuilt in the module: a few
  hundred bytes of x86_64 code that exits, and an `Info.plist`. Nothing on
  the Mac that builds compiles it
  ([goals-and-principles.md § "Works on a standard macOS install"](../goals-and-principles.md#works-on-a-standard-macos-install)).
- **It's signed with the rest of the app**, from the inside out
  ([cli.md § "Signing"](../cli.md#signing)).
- **It isn't a slice of a system program** such as `/usr/bin/true`, as
  that's Apple's to distribute.

## A caller's own launcher

An app with `APP --executable` has no launch of wrappa's
([app-runtime.md § "Another executable"](../app-runtime.md#another-executable)),
so its own launcher does the launch half: it checks for Rosetta, and opens
the helper the build put in the app. The module's library offers both.

## Deviations from Second Chance

| Deviation | Decided |
| --- | --- |
| An app is native, and asks for Rosetta only when it's about to run x86_64 code, by opening a tiny x86_64 helper app through Launch Services. In Second Chance, an app that uses Wine is built as x86_64, so opening it has macOS offer Rosetta, and its launcher runs translated. | Callum, 2026-11-15: an app that never runs Wine never needs Rosetta. |
| Rosetta is a core module of its own (`USE rosetta`, `ROSETTA::REQUIRE`), which the wine module uses. In Second Chance, Rosetta is the wine module's concern. | Callum, 2026-11-15: any module running x86_64 code asks for it the same way. |
| The check of the Mac that builds is made when the build reaches `ROSETTA::REQUIRE`, not when it's planned. | Callum, 2026-12-04: planning reads only listed facts of the Mac. |

## Not decided yet

- **To check on a Mac without Rosetta** (a VM): that starting an x86_64
  program from a native one fails with `EBADARCH` rather than offering
  Rosetta, and that opening the helper does offer it.
