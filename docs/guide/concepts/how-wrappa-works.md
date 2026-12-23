# How wrappa works

You write a `.wap` file. wrappa checks it, works out a plan from it, and runs
the plan's steps to build a signed Mac app. When someone opens the app, it
runs what the `.wap` file said to launch. This page follows a `.wap` file
through each of those stages.

```text
             wrappa lint                wrappa plan
 app.wap ──────────────────▶ checked ─────────────────▶ plan
                                                          │
                                           wrappa build   │  each step run in a sandbox,
                                                          ▼  some kept as layers
                                                     Your App.app  (signed)
                                                          │
                                       someone opens it   │
                                                          ▼
                                             the launcher runs the launch
```

## Checking: `wrappa lint`

`wrappa lint` reads the `.wap` file and reports every problem it finds, each
at its line. It changes nothing on your Mac. It checks names in every branch,
so a misspelt name in a stage you aren't building still shows up.

```text
app.wap:3:1: error[path-not-allowed]: /Users/you/stay-awake/stay-awake.sh is outside the app, and nothing allows reading it: allow it (--allow-path), pin it with --checksum, or give it as an input
```

## Planning: `wrappa plan`

Before anything runs, wrappa works out a *plan*: every step the build will
run, in order, with each value filled in. An `IF` is decided here, and a
custom instruction is expanded into the steps it's made of. `wrappa plan`
prints the plan, so you can see what a build will do before it does it.

Planning never runs a step, and the same `.wap` file, inputs, Mac and target
always give the same plan. Every build plans first.

## Building: `wrappa build`

A build runs the plan's steps in order. Each one changes the app's files:

- `ADD` copies a file in, or downloads one.
- `RUN` runs a command, such as an installer or a script.
- `EDIT` changes a settings file.

Other statements don't change files. `APP` sets the app's name, id and
icon, and `LAUNCH` says what to run when the app opens. The build records
them in the app.

Each step runs in a sandbox. It can read the app it's building, macOS's own
files, and only the files you allowed, pinned by checksum or gave as an
input. A `RUN` command has no network
unless it asks for it. This stops a build from reading or changing your files
by accident ([The sandbox](../../isolation.md)).

When every step has run, wrappa signs the app, so macOS will open it, and
puts it where `--out` says.

### Layers make rebuilds fast

After a step that's worth keeping, such as a `RUN`, wrappa saves the app's
files as they are then, as a *layer*. Next time you build, wrappa looks for
the last step whose layer it already has, puts that layer in place, and runs
only the steps after it. A step that's changed, along with every step after
it, runs again.

So it pays to put what changes least at the top of a `.wap` file: a big
download first, the small script you keep editing last
([Layers](../../building/what-builds-keep.md#layers)).

> **Familiar with Docker?** Docker caches its builds the same way.

### Stages

A `.wap` file can split its build into named *stages*, as a Dockerfile can.
A stage can start from another (`STAGE game FROM engine`), and copy files
from another (`ADD stage://engine/…`). The statements outside any stage are
the file's own build, which can start from a stage too (`FROM engine`).
[Stages](stages.md) explains them.

## Launching: opening the app

The app holds wrappa's *launcher*, the program macOS starts when someone
opens it. The launcher reads what the build recorded and runs the launch:
the program `LAUNCH` named, or the steps in a `LAUNCH` block.

A `.wap` file is for building first: it reads as a list of steps, in the
order they run. A `LAUNCH` block can do more than start one program, but for
anything complicated, write a script and launch that
([A build language first](../../execution-model.md#a-build-language-first)).

The launch runs as the person who opened the app, outside any sandbox. It
can keep their data, such as a game's saves, in a *store*: a folder outside
the app that survives a rebuild ([Stores](../../wrapp/stores.md)).

If the launch fails, the app shows an error window and keeps a log
([The app at runtime](../../app-runtime.md)).

## A common mistake

A build that doesn't know the app's id stops before running anything:

```text
   failed │  The app has no id: give it one with APP --default-id, or the build's app id [no-app-id]
```

Every Mac app needs an id. Give it one in the `.wap` file with
`APP --default-id=com.example.my-app`, or when you build with
`wrappa build --app-id com.example.my-app`.

## Where to go next

- [Syntax basics](syntax-basics.md): how a `.wap` file is written.
- [The execution model](../../execution-model.md): the full rules for each
  phase, and when each value is known.
- [The instructions](../../wrapp/instructions.md): every instruction, A to Z.
