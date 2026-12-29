# The rosetta module

A [core module](../glossary.md#core-module) for apps that run x86_64 code
on Apple silicon, through Rosetta. It has one instruction,
`ROSETTA::REQUIRE`, which says that what follows it needs Rosetta: it
checks the Mac that builds, and makes sure the Mac that opens the app has
it, asking macOS to offer it there if it hasn't.

```wrapp
USE rosetta

STAGE game
  ADD --checksum=sha256:… --unpack https://example.com/openttd-x86_64.zip Resources/game/
  ROSETTA::REQUIRE
  RUN Resources/game/make-index        # an x86_64 program, run at build
  LAUNCH
    ROSETTA::REQUIRE
    RUN Resources/game/openttd
  END
END
```

The [wine module](wine.md) uses it, so a `.wap` file never writes it for
Wine. One that runs some other x86_64 program writes it itself.

## Why a module, and not an x86_64 app

An app that runs no x86_64 code never needs Rosetta, as wrappa's launcher is
universal. One that does says so with `ROSETTA::REQUIRE`, which puts a small
helper app in it, to have macOS offer Rosetta when it's missing.

<details>
<summary>Why the app isn't x86_64 itself, and what the helper is for</summary>

- **macOS offers to install Rosetta only when Launch Services opens an app
  whose code is all x86_64.** An app with any native code is never offered it.
- **Building every app that might need Rosetta as x86_64** would make each need
  Rosetta whether it runs x86_64 code or not, and run its launcher translated.
- **Starting an x86_64 program from a native one doesn't offer Rosetta**:
  it fails with "Bad CPU type in executable" (`EBADARCH`). So the module
  puts a tiny x86_64-only app in the app, its helper, which it opens
  through Launch Services when Rosetta is missing, to have macOS offer it.
- **It's a module of its own**, not the wine module's, so any module that
  runs x86_64 code asks for Rosetta the same way.

</details>

## ROSETTA::REQUIRE

```wrapp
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
  ([cli/build.md § "wrappa build"](../cli/build.md)), so without
  Rosetta the step fails, saying that
  `softwareupdate --install-rosetta --agree-to-license` installs it. Its
  step keeps a layer as any step does, so a build that restores it makes
  no check, as a restored step runs nothing.
- **In a launch**, on Apple silicon, it checks for Rosetta, as a build
  does. Without it:
  1. it opens the helper through Launch Services, which shows macOS's
     own prompt to install Rosetta, asking for an administrator's password
     itself;
  2. the launch's log says it's waiting for Rosetta ("waiting for
     Rosetta to be installed"), and the step waits until the check
     passes, looking again every second, with no time limit, as other
     launch waits;
  3. if opening the helper fails, it checks for Rosetta once more, as an
     open can fail after Rosetta got installed: there, the launch goes
     on; if it still isn't, the person counts as having declined, and the
     launch fails, saying the app needs Rosetta and how to get it.
     Whether declining fails the open at all isn't
     known yet. When it doesn't, the wait lasts until the person quits the app from its Dock menu,
     which ends it as it ends any launch.

  Used in a launch whose app has no helper (no `ROSETTA::REQUIRE` in its
  build), it fails the plan (`rosetta-helper-missing`). The build's use
  sets a variable of the module's, which the launch's use reads when it's
  planned, so the helper counts as in the app once a
  build's use comes before the launch in the run order. Without Rosetta,
  an app whose helper is gone when it's opened (one taken out of it, or a use in a stage
  the app isn't built `FROM`) fails the launch, naming the helper's path.
- **On an Intel Mac** it checks nothing, and does nothing at launch. The
  helper is still added, as the app may be opened on Apple silicon.

## The helper

- **It ships prebuilt with wrappa**: a small x86_64-only program that exits, and
  an `Info.plist`. Nothing on the Mac that builds an app compiles it
  ([goals-and-principles.md § "Works on a standard macOS install"](../goals-and-principles.md#works-on-a-standard-macos-install)).
- **It's a background app** (`LSUIElement`), so opening it never shows a
  Dock icon, and its program exits at once when it runs.
- **It's signed with the rest of the app**, from the inside out, but with
  no entitlements: the app's are for the app's own programs, and the
  helper needs none
  ([cli/build.md § "Signing"](../cli/build.md#signing)).

## A caller's own launcher

An app with `APP --executable` has no launch of wrappa's, so its own launcher
checks for Rosetta and opens the helper the build put in the app
([A launcher of your own](../own-launcher.md)). The module's library,
`RosettaKit`, does both, and waits until Rosetta is there. Its article
[*RosettaKit*](../../Sources/RosettaKit/RosettaKit.docc/RosettaKit.md) has an
example.
