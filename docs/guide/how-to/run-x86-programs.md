# Run x86_64 programs (Rosetta)

Make an app that runs a program built only for Intel Macs, so it works on
Apple silicon through Rosetta.

You don't need this page for a Windows program run through the
[wine module](../../modules/wine.md). The module asks for Rosetta itself.

## 1. Import the rosetta module

Add `USE rosetta` near the top of the `.wap` file. It gives you one
instruction, `ROSETTA::REQUIRE`, which says that what follows it needs
Rosetta ([The rosetta module](../../modules/rosetta.md)).

## 2. Require Rosetta in the build

Write `ROSETTA::REQUIRE` in the build, before the first step that runs x86_64
code. If no build step runs any, write it anyway: it also puts the helper
in the app that the launch needs.

```wrapp
ADD --chmod=755 my-program MacOS/my-program
ROSETTA::REQUIRE            # puts the helper in the app, and checks this Mac
RUN MacOS/my-program --version
```

On Apple silicon, the step checks that the Mac you build on has Rosetta. A
build never asks anything, so without Rosetta the step fails. Its error
says how to install it from Terminal:

```sh
softwareupdate --install-rosetta --agree-to-license
```

## 3. Require Rosetta in the launch

Write `ROSETTA::REQUIRE` again in the `LAUNCH` block, before the program
runs:

```wrapp
LAUNCH
  ROSETTA::REQUIRE          # checks the Mac that opens the app
  RUN MacOS/my-program
END
```

A launch's `ROSETTA::REQUIRE` needs a build's to come before it. Without
one, `wrappa plan` fails:

```text
app.wap:5:3: error[rosetta-helper-missing]: ROSETTA::REQUIRE in a launch needs the Rosetta helper in the app, and no ROSETTA::REQUIRE in the build comes before the launch to put it there: add one to the build, before the steps that run x86_64 code
```

## What the person opening the app sees

On a Mac with Rosetta, or an Intel Mac, nothing: the check passes and the
program starts.

On Apple silicon without Rosetta, the launch opens the helper. **macOS then
shows its own prompt to install Rosetta**, which asks for an
administrator's password. The launch waits, with no time limit, and its log
says "waiting for Rosetta to be installed". Once Rosetta is installed, the
program starts.

If the person declines, the launch may fail, saying the app needs Rosetta
and how to get it. Or it may wait until they quit the app from its Dock
menu. Which one happens isn't known yet
([`ROSETTA::REQUIRE`](../../modules/rosetta.md#rosettarequire)).

Without the launch's `ROSETTA::REQUIRE`, macOS
[never offers Rosetta](../../modules/rosetta.md#why-a-module-and-not-an-x86_64-app). The
program fails with "Bad CPU type in executable" instead
([An app won't open](../troubleshooting/app-wont-open.md#bad-cpu-type-in-executable-or-the-app-needs-rosetta)).

## A complete example

`my-program` stands for your own x86_64 program, beside the `.wap` file:

```wrapp
# An app whose program is built only for Intel Macs.
USE rosetta

APP --name="My Program" --default-id=com.example.my-program

ADD --chmod=755 my-program MacOS/my-program
ROSETTA::REQUIRE            # puts the helper in the app, and checks this Mac
RUN MacOS/my-program --version

LAUNCH
  ROSETTA::REQUIRE          # checks the Mac that opens the app
  RUN MacOS/my-program
END
```

Check it with `wrappa plan app.wap --allow-path my-program`. The plan shows
both uses of `ROSETTA::REQUIRE`: the build's with `require: require Rosetta`
under it, the launch's with `› rosetta::require: require Rosetta`.

## If your app has its own launcher

An app with `APP --executable` has no launch of wrappa's, so its launcher
checks for Rosetta and opens the helper itself, with the `RosettaKit`
library ([A caller's own launcher](../../modules/rosetta.md#a-callers-own-launcher)).
The build's `ROSETTA::REQUIRE` still puts the helper in the app.

## See also

- [`ROSETTA::REQUIRE`](../../modules/rosetta.md#rosettarequire): every rule
  at build and at launch
- [The helper](../../modules/rosetta.md#the-helper): what's put in the app
- [An app won't open](../troubleshooting/app-wont-open.md)
