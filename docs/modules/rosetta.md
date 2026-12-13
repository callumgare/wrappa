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

> **Status: built (M6c, 2026-12-11)**, but for what only a Mac without
> Rosetta can show: macOS's prompt, declining it and installing
> ([Not decided yet](#not-decided-yet)).

The [wine module](wine.md) uses it, so a `.wap` file never writes it for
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
  `softwareupdate --install-rosetta --agree-to-license` installs it. Its
  step keeps a layer as any step does, so a build that restores it makes
  no check, as a restored step runs nothing (clarified 2026-12-11).
- **In a launch**, on Apple silicon, it checks for Rosetta, as a build
  does. Without it:
  1. it opens the helper through Launch Services (its CoreServices call,
     `LSOpenFromURLSpec`, so no AppKit is needed: clarified 2026-12-11),
     which shows macOS's own prompt to install Rosetta, asking for an
     administrator's password itself;
  2. the launch's log says it's waiting for Rosetta ("waiting for
     Rosetta to be installed"), and the step waits until the check
     passes, looking again every second, with no time limit, as other
     launch waits;
  3. if opening the helper fails, it checks for Rosetta once more, as an
     open can fail after Rosetta got installed: there, the launch goes
     on; if it still isn't, the person counts as having declined, and the
     launch fails, saying the app needs Rosetta and how to get it
     (clarified 2026-12-11). Whether declining fails the open at all isn't
     known yet ([Not decided yet](#not-decided-yet)): when it doesn't,
     the wait lasts until the person quits the app from its Dock menu,
     which ends it as it ends any launch.

  Used in a launch whose app has no helper (no `ROSETTA::REQUIRE` in its
  build), it fails the plan (`rosetta-helper-missing`). The build's use
  sets a state of the module's, which the launch's use reads when it's
  planned (clarified 2026-12-11), so the helper counts as in the app once a
  build's use comes before the launch in the run order. Without Rosetta,
  an app whose helper is gone when it's opened (one taken out of it, or a use in a stage
  the app isn't built `FROM`) fails the launch, naming the helper's path.
- **On an Intel Mac** it checks nothing, and does nothing at launch. The
  helper is still added, as the app may be opened on Apple silicon.

## The helper

- **It's built by a script when wrappa is**, `Scripts/rebuild-rosetta-helper`
  with Xcode's tools, and ships prebuilt in the module, compiled into
  wrappa: a small x86_64-only program that exits, and an `Info.plist`.
  Nothing on the Mac that builds an app compiles it
  ([goals-and-principles.md § "Works on a standard macOS install"](../goals-and-principles.md#works-on-a-standard-macos-install);
  clarified 2026-12-11).
- **It's a background app** (`LSUIElement`), so opening it never shows a
  Dock icon, and its program exits at once when it runs (clarified
  2026-12-11).
- **It's signed with the rest of the app**, from the inside out, but with
  no entitlements: the app's are for the app's own programs, and the
  helper needs none
  ([cli.md § "Signing"](../cli.md#signing); clarified 2026-12-11).
- **It isn't a slice of a system program** such as `/usr/bin/true`, as
  that's Apple's to distribute.

## A caller's own launcher

An app with `APP --executable` has no launch of wrappa's
([app-runtime.md § "Another executable"](../app-runtime.md#another-executable)),
so its own launcher does the launch half: it checks for Rosetta, and opens
the helper the build put in the app. The module's library, `RosettaKit`,
offers both, and the wait until Rosetta is there, which cancelling its
task ends at once, as quitting ends a launch's (clarified 2026-12-11): plain Swift, with no
AppKit, depending on none of wrappa's other targets and named without
"wrappa", as `WineKit` is. It's a product of its own, as is the module,
`WrappaRosetta`, whose `Rosetta` a caller gives in `coreModules:`
([swift-api.md § "Where it lives"](../swift-api.md#where-it-lives);
clarified 2026-12-11).

```swift
import RosettaKit

let rosetta = RosettaInstaller()
if await !rosetta.isInstalled() {
  let helper = Bundle.main.bundleURL.appending(path: "Contents/" + RosettaInstaller.helperPath)
  try await rosetta.waitUntilInstalled(openingHelper: helper) { showWaitingForRosetta() }
}
```

Exactly (clarified 2026-12-12): `isInstalled()` is the check
`ROSETTA::REQUIRE` makes (true on an Intel Mac), `openHelper(at:)` opens
the helper the build put at `Contents/Helpers/Install Rosetta.app`
(`RosettaInstaller.helperPath`), failing when it isn't there, and
`waitUntilInstalled(openingHelper:)` does both, then waits, telling the
caller once that it's waiting, so it can say so, as wrappa's launcher
does in its log. Opening a [Wine session](../glossary.md#wine-session) (`WineKit`) doesn't check for Rosetta itself:
a caller's own launcher does this first
([wine.md § "A caller's own launcher"](wine.md#a-callers-own-launcher)).

## Deviations from Second Chance

| Deviation | Decided |
| --- | --- |
| An app is native, and asks for Rosetta only when it's about to run x86_64 code, by opening a tiny x86_64 helper app through Launch Services. In Second Chance, an app that uses Wine is built as x86_64, so opening it has macOS offer Rosetta, and its launcher runs translated. | Callum, 2026-11-15: an app that never runs Wine never needs Rosetta. |
| Rosetta is a core module of its own (`USE rosetta`, `ROSETTA::REQUIRE`), which the wine module uses. In Second Chance, Rosetta is the wine module's concern. | Callum, 2026-11-15: any module running x86_64 code asks for it the same way. |
| The check of the Mac that builds is made when the build reaches `ROSETTA::REQUIRE`, not when it's planned. | Callum, 2026-12-04: planning reads only listed facts of the Mac. |

## Not decided yet

- **To check on a Mac without Rosetta** (a VM): that starting an x86_64
  program from a native one fails with `EBADARCH` rather than offering
  Rosetta, that opening the helper does offer it, and what
  `LSOpenFromURLSpec` returns while macOS's prompt is up. It's asked to
  open the helper without waiting for it (`kLSLaunchDefaults`), so it may
  return before the person answers, and declining can't be told from the
  open. Either:
  - **it succeeds, with nothing installed**: a person who declines or
    ignores the prompt waits until they quit the app from its Dock menu,
    as a launch's wait has no time limit; or
  - **it fails at once**, with `kLSNoRosettaEnvironmentErr` (-10665), say,
    while the prompt is still up: the check once more finds no Rosetta,
    and the launch fails wrongly, while the person may still accept.

  A check in a VM decides which, and so whether a failed open should wait
  as a successful one does (clarified 2026-12-11). Not yet checked: M6c
  had no VM to check in.
