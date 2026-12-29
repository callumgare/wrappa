# Show progress while an installer runs

Report what a long step is doing, so whoever runs the build sees it move.
Each report is a trigger of a named [signal](../concepts/signals.md),
carrying data such as a file name or a size.

## 1. Pick what shows progress

Choose what to watch, from whatever moves as the step runs:

- For the step's output, `ON OUTPUT MATCHES` in the step's `WITH` finds each
  line that fits a regex. Each named group in the regex is a field of what it
  found.
- For a folder filling up, `ON GROWS` triggers each time the folder's size
  changes, with the size in bytes as `size`.
- For a file appearing, `ON FILE` triggers once the file is there, with its
  path.

Then name a signal to report it with. Here unzip names each file as it
unpacks Beneath a Steel Sky's data, so the signal carries a file's name:

```wrapp
SIGNAL unpacking
  ON MANUAL TRIGGER
  FIELD file --kind=text
END
```

## 2. Report what the step prints

Write the command on a line of its own, and an `ON` in the step's `WITH`.
The `ON` hears only this step's output, and passes on each file's name with
a `TRIGGER`:

```wrapp
RUN
  unzip bass.zip -d Resources/
WITH
  ON OUTPUT MATCHES "inflating: (?<file>.+)" THEN TRIGGER unpacking --file=${event.file}
  MOUNT fetch --url=https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip --sha256=53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 --target=bass.zip
END
```

A signal watching a folder or a file needs no `WITH`. Give it its watcher
where you declare it, inside the stage and above the step. It watches while
that stage, and any stage built `FROM` it, is built
([When a signal listens](../../wrapp/variables-and-signals.md#when-a-signal-listens)).
For an installer run through the wine module, watch the prefix's
`Program Files`:

```wrapp
SIGNAL installing ON GROWS "SharedSupport/wine-prefix/drive_c/Program Files"
```

## 3. Report phases, if the steps don't show progress

If nothing a step writes shows how far it has got, report each phase
yourself. Declare a signal with the watcher `MANUAL TRIGGER`, then write a
`TRIGGER` between steps. To pass on news from a watcher, trigger it from an
`ON` body:

```wrapp
SIGNAL phase
  ON MANUAL TRIGGER
  FIELD name --kind=text --one-of=downloading,installing,installed
END

# In the stage that installs Notepad++, above its installer's RUN:
ON FILE "SharedSupport/wine-prefix/drive_c/Program Files/Notepad++/notepad++.exe"
  TRIGGER phase --name=installed
END
```

In a build, an `ON` body may only trigger signals
([Where `ON` can be written](../../wrapp/variables-and-signals.md#where-on-can-be-written)).
`--one-of` lists the phases, so a program following the build can check
them before it starts.

## 4. Follow the build

While a step runs, `wrappa build` shows each trigger among the step's
output, with its data. Triggers of one signal with no output between them
share a line, counted (`×312`). Once the step succeeds, its output and
triggers are cleared. To keep them, run the build with `-vv`, or with
`--reporter plain`, which writes a log that's never redrawn. Here's the
start of the step in such a log, which never cuts a row:

```text
          │  RUN unzip bass.zip -d Resources/
          │    │ Archive:  bass.zip
          │    │   inflating: Resources/bass-cd-1.2/readme.txt
          │    ├ unpacking signal triggered (file = "Resources/bass-cd-1.2/readme.txt")
          │    │   inflating: Resources/bass-cd-1.2/sky.cpt
          │    ├ unpacking signal triggered (file = "Resources/bass-cd-1.2/sky.cpt")
```

For a program that reads the build, use `--reporter json`. Each trigger is
then a JSON object on a line of its own: an event of kind
`signal-triggered`, with the signal's name as `signal` and its fields as
`data`.

An app that builds with wrappa's Swift library reads the same events
([The builder's events](../../formats/events.md)).

`wrappa plan app.wap --format json` lists, under `signals`, every signal
you can follow, with its data's schema.

A step restored from a layer runs nothing, so its watchers find nothing.
Only the triggers that follow the run order, such as a `TRIGGER` between
steps, are reported again
([Its signals](../../wrapp/variables-and-signals.md#its-signals)).

## A complete example

Beneath a Steel Sky in ScummVM, reporting each file as the game's zip is
unpacked:

<!-- lint-clean -->
```wrapp
# Beneath a Steel Sky in ScummVM, reporting each file as its zip is unpacked.
APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky

STORE saves --key=com.example.beneath-a-steel-sky.saves

ADD --checksum=sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598 \
    --unpack=ScummVM.app \
    https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
    Resources/ScummVM.app

# Each file unzip names is one trigger of unpacking, with the file in its data.
SIGNAL unpacking
  ON MANUAL TRIGGER
  FIELD file --kind=text
END

RUN
  unzip bass.zip -d Resources/
WITH
  ON OUTPUT MATCHES "inflating: (?<file>.+)" THEN TRIGGER unpacking --file=${event.file}
  MOUNT fetch --url=https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip --sha256=53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 --target=bass.zip
END

LAUNCH
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 \
      --savepath=${store.saves} --auto-detect
END
```

## See also

- [Signals](../concepts/signals.md): what a signal and a trigger are
- [Stop an installer that hangs](stop-a-hanging-installer.md)
- [Variables and signals](../../wrapp/variables-and-signals.md): every watcher,
  when a signal listens, and a trigger's data
- [Progress](../../cli/build.md#progress): every reporter and detail level of
  `wrappa build`
