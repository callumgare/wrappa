# Signals: following and steering a build

A long build is easier to live with when you can see what it's doing, and
when it stops by itself if an installer gets stuck. Signals give a `.wap`
file both. A *signal* is something happening while the build runs: a file
appearing, a line in a log, a process ending. Each time it happens is a
*trigger*.

```text
 what's watched                   signal      each trigger reaches
 TRIGGER phase …            ───▶ phase  ───▶ the build's output (wrappa build)
 FILE …/notepad++.exe       ───▶ copied ───▶ ON SIGNAL copied, the build's output
 STALLED …/drive_c --for=10m ──▶ stuck  ───▶ ON SIGNAL stuck THEN FAIL
```

## Reporting progress with `TRIGGER`

The simplest signal is one you trigger yourself. Declare it with `SIGNAL`,
give it the watcher `MANUAL TRIGGER`, and list the fields each trigger
carries. Then write a `TRIGGER` wherever the build reaches a new phase:

<!-- lint-clean -->
```wrapp
# Beneath a Steel Sky in ScummVM, reporting which part it's downloading.
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky

SIGNAL phase
  ON MANUAL TRIGGER
  FIELD name --kind=text
END

TRIGGER phase --name=engine
ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app

TRIGGER phase --name=game-data
ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \
    --unpack \
    "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
    Resources/

LAUNCH Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 --auto-detect
```

`wrappa build -v` shows each `TRIGGER` with the trigger it made, and its
data, under it:

```text
          │  TRIGGER phase --name=engine
          │    ├ phase signal triggered (name = "engine")
          │    ╰─
```

`--reporter json` gives each trigger as an event of kind
`signal-triggered` ([Progress](../../cli/build.md#progress)). An app that builds with wrappa's
Swift library reads the same events, so it can show a progress bar
([The builder's events](../../formats/events.md)).

No step reads a signal, so adding a `TRIGGER` never makes a cached layer
stale. When a layer is restored, its `TRIGGER`s are reported again, so a
program following the build hears the same phases whether the steps ran or
not.

## Watching what happens

Other signals have a *watcher* that finds things for you. Here a Notepad++
install, run through the [wine module](../../modules/wine.md), watches for
its program to appear and for the prefix to stop growing:

```wrapp
USE wine

SIGNAL phase
  ON MANUAL TRIGGER
  FIELD name --kind=text
END

STAGE notepad-plus-plus FROM wine::macfixes-11.23-build4
  WINE::PREFIX --create
  ADD --checksum=sha256:ce3267f5c4e7e42f847e00f4b20234da6150647203033cdde34a69593efc3152 \
      https://github.com/notepad-plus-plus/notepad-plus-plus/releases/download/v8.9.9.1/npp.8.9.9.1.Installer.x64.exe \
      "C:\setup\npp-installer.exe"

  # A file appearing: Notepad++'s program is in place.
  SIGNAL copied ON FILE "SharedSupport/wine-prefix/drive_c/Program Files/Notepad++/notepad++.exe"
  # A folder that stops growing: nothing written to C:\ for ten minutes.
  SIGNAL stuck ON STALLED "SharedSupport/wine-prefix/drive_c" --for=10m

  ON SIGNAL copied
    TRIGGER phase --name=copied
  END

  RUN
    wine 'C:\setup\npp-installer.exe' /S
  WITH
    ON SIGNAL stuck THEN FAIL "The installer has stopped making progress"
  END
END
```

`ON SIGNAL copied` runs its body each time `copied` triggers, and passes the
news on as a `phase`. The `ON` in the installer's `WITH` steers the build: if
`C:\` stops growing for ten minutes, `FAIL` ends the installer and the step
fails, in place of waiting for ever. `STOP` is its partner, for an installer
that finishes and never exits
([Ending a process early](../../wrapp/processes-and-mounts.md#ending-a-process-early)).

Other watchers find a line in a log (`LOG … MATCHES`), a folder growing
(`GROWS`), or a process starting, ending or opening a window (`PROCESS`).
In a step's own `WITH`, `ON OUTPUT` and `ON EXIT` hear that step's process
alone. The full list is in
[Signals](../../wrapp/variables-and-signals.md#signals), and watching a
process in [Watching a process](../../wrapp/variables-and-signals.md#watching-a-process).

## Why a build's `ON` only triggers

**In a build, an `ON` body may only trigger signals.** It can't set a variable
or run a step. A watcher's triggers come whenever the installer gets there,
and that differs from one build to the next. If a step could depend on
them, two builds of the same `.wap` file could make different apps. So a
build's signals report and steer, and never change what's built
([Where `ON` can be written](../../wrapp/variables-and-signals.md#where-on-can-be-written)).

A `LAUNCH` block has no such limit: an `ON` there may set variables and run
steps. A launch follows the person using the app, so it needn't do the same
thing every time.

## A common mistake

Setting a variable from a build's `ON` fails `lint`:

```wrapp
VAR phase = "starting"

STAGE game
  SIGNAL unpacked ON FILE "Resources/bass-cd-1.2/sky.dsk"
  ON SIGNAL unpacked
    SET phase = "unpacked"
  END
END
```

```text
app.wap:6:5: error[wrong-context]: SET isn't taken in a build's ON body: it's taken in the top level, a stage, a REGISTER block, ON BUILD END's body, a LAUNCH block, a launch's ON body.
```

Trigger a signal there instead, and let whoever runs the build follow it.

## Where to go next

- [Show progress while an installer runs](../how-to/show-progress.md) and
  [Stop an installer that hangs](../how-to/stop-a-hanging-installer.md).
- [Variables and signals](../../wrapp/variables-and-signals.md): when a
  signal listens, a trigger's data, `QUIET`, and the run order.
- [SIGNAL](../../wrapp/instructions/signal.md),
  [ON](../../wrapp/instructions/on.md) and
  [TRIGGER](../../wrapp/instructions/trigger.md).
- [Signals](../../modules/wine/running-programs.md#signals) in the wine module: a signal for
  when Wine has gone idle.
