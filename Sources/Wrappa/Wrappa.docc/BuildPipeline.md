# The build pipeline

How a `.wap` file becomes an app: parsed and checked, planned, built, then
launched each time the app opens.

## Overview

wrappa goes through four *phases*, named as the extension protocol names
them. Each has a call here.

| Phase | Started by | Does |
| --- | --- | --- |
| `lint` | ``Wrappa/Wrappa/lint(_:)`` | Parses and checks every stage and branch, and plans the target when nothing else is wrong. Changes nothing. |
| `plan` | ``Wrappa/Wrappa/plan(_:)``, and every build first | Works the target out into a ``Plan``: its stages in run order, custom instructions expanded, what's known filled in, `IF`s decided. |
| `build` | ``Wrappa/Wrappa/build(_:onEvent:)`` | Runs the plan's steps, in the run order, restoring what layers it can, then signs and installs the app. |
| `launch` | someone opening the app | Runs the launch the build recorded, as the person's app. |

### Planning

A plan is deterministic: the same `.wap` file, inputs, Mac and target give
the same steps, in the same order, reading the same values. Every value a
step reads is in it, so whatever a step reads is the same in every build of
its target. Planning always ends: nothing in it loops without a bound or
recurses. ``Plan`` encodes to the JSON `wrappa plan --format json` prints
(`wrappa-plan/1`), and decodes from it: each statement once, as written and
as `wrappa fmt` lays it out, and each time the build reaches one, in the
run order, with the values worked out there.

### Building

The builder runs each step in a staging folder:

1. A step whose layer is in the cache, keyed by everything it reads, is
   restored rather than run.
2. Otherwise it runs: a `RUN` in a sandbox that allows only what the
   `.wap` file and the request allow, an `ADD` from the download cache or the
   network, a code instruction through its handler.
3. Its result is kept as a layer, unless something it started is still
   running.

The build reports what happens as ``BuildEvent``s, the same events
`wrappa build --reporter json` prints, together with its signals' triggers.
The first after the start carries the plan's JSON, as `wrappa plan --format json`
prints it; each one after it about a statement names the run in that JSON's
run order it's about, so a reader looks the statement, its place and its
values up there.
When the steps are done, the app is signed and staged, then installed at the
request's destination in one swap, so a failed build leaves what was there
as it was.

### Launching

The app's launcher reads the launch the plan recorded, holds the stores'
locks it needs, runs its steps or its program, and shows a loading or error
window when it has to. ``AppInfo`` reads what a built app recorded, without
running it.

## See Also

- <doc:Architecture>
- <doc:IntegratingWrappa>
