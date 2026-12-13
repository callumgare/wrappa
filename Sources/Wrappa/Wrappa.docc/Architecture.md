# Architecture

The package's targets, split by who needs them, so a built app carries only
what runs a launch.

## Overview

wrappa has two halves. The *builder* reads `.wap` files, plans them and builds
apps: it's what this module, the `wrappa` CLI and a caller run. The
*launcher* is the program laid into every app wrappa builds: it carries out
the launch the build recorded, each time someone opens the app. The launcher
never contains the parser or the planner.

```text
WrappaSyntax    the parser                                ┐
WrappaPlanner   values, IF, scopes, checks, the plan      ├─ the builder
WrappaValues    operators, tagged expressions             ┤
WrappaExecutor  RUN's sandbox, mounts,                    ┤
                running executable handlers               ├─ the launcher, in every app
WrappaRuntime   stores' folders, declarations, locks      ┤  (public: a caller's own launcher links it too)
core modules' instruction code                            ┤
WrappaLaunch    a launch's logic, no AppKit               ┘
core modules' .wap files, embedded                        ── the builder only
```

### The public products

- term `Wrappa`: this module, the builder's API. It re-exports the planner's
  public types (``Plan``, ``LintReport``, ``Inspection``) and ships the
  compiled launcher and the generic app icon as resources.
- term `WrappaRuntime`: stores and their locks, which a build and a running
  app must agree on, and which a caller's own launcher uses.
- term `WrappaExtensionKit`: the extension points' protocols, the steps'
  context, signatures, `JSONValue`, and the extension protocol's messages
  and server. It depends on Foundation alone, as a third party's handler
  links it and nothing else.
- term `WrappaRosetta`, `WrappaWine`: the core modules, each a
  ``CoreModule`` a caller gives in ``Configuration/coreModules``.
- term `RosettaKit`, `WineKit`, `WineHostKit`: plain Swift libraries the
  core modules are built on, which know nothing of `.wap` files, for a
  caller's own launcher. Only `WineHostKit` uses AppKit.

### Where the work happens

- **Parsing** knows nothing about any instruction but each line's shape,
  which a signature gives, so a custom instruction or a module's is read
  the same way as `RUN`.
- **Planning** works out everything that can be known before anything
  runs: it binds names across stages and modules, expands custom
  instructions, decides `IF`s, and records each step with the values it
  reads. Planning is deterministic.
- **Building** carries out the plan's steps in a fixed order, each `RUN` in
  its own sandbox, restoring what it can from the layer cache, then signs
  the app in a staging folder and installs it.
- **Launching** runs what the build recorded in the app's `launch.json`,
  with the stores and locks it declared.

Handlers, the code behind custom instructions and the other extension
points, are asked the same questions in each phase, whether they're
programs (answered over the extension protocol) or types a caller answers
in-process.

## See Also

- <doc:BuildPipeline>
- <doc:IntegratingWrappa>
