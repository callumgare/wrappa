# Stop an installer that hangs

Make a build fail, or move on, when an installer gets stuck, in place of
waiting for ever. Each way below is written on the installer's `RUN`
([Ending a process early](../../wrapp/processes-and-mounts.md#ending-a-process-early)).

## Set a time limit

If the installer should never take longer than some time, give its `RUN` a
`--timeout`. Once the step has run that long, wrappa ends it and the step
fails, whether or not it was still making progress:

```wrapp
RUN --timeout=30m wine 'C:\setup\npp-installer.exe' /S
```

A duration is written as Docker writes one, such as `90s`, `30m` or
`1h30m` ([Text with a meaning](../../wrapp/types.md#text-with-a-meaning)).

## Fail when it stops making progress

A slow installer can take longer than you'd guess, so a limit on progress
is often better than a limit on time. Watch a folder the installer fills
with a `STALLED` signal, and give the signal to `--fail-when`:

```wrapp
SIGNAL stuck ON STALLED "SharedSupport/wine-prefix/drive_c/Program Files" --for=10m
RUN --fail-when=stuck wine 'C:\setup\npp-installer.exe' /S
```

`stuck` triggers when the folder's size hasn't changed for ten minutes.
wrappa then ends the installer, and the step fails, naming the trigger.
Declare the signal in a stage, above the `RUN`. It's armed while that
stage, and any stage built `FROM` it, is built. It can't go at the top
level, even one with a `FROM`: built with a target, the top level has no
tree to watch
([`top-level-watcher-reads-tree`](../../check-ids.md#top-level-watcher-reads-tree)).

If progress shows in more than one way, such as a log and a folder, name a
signal for each, and watch them together with `QUIET`. It triggers once
none of them has triggered for that long
([`QUIET`](../../wrapp/states-and-signals.md#quiet-nothing-for-a-while)).

## Fail when a Windows installer goes idle

An installer run through the wine module may stop to ask a question that
nobody will answer. `WINE::CPU-IDLE` triggers once Wine has used no CPU for a
while ([Signals](../../modules/wine/running-programs.md#signals)). Listen for it
in the `RUN`'s `WITH`, with the command on a line of its own:

```wrapp
RUN
  wine 'C:\setup\npp-installer.exe' /S
WITH
  ON WINE::CPU-IDLE 1m THEN FAIL "The installer is waiting for something"
END
```

## Move on when it finishes but never exits

Some installers finish their work, then never exit. Give `--done-when` a
signal that triggers once the work is done. wrappa ends the installer and
the step succeeds. For an installer that writes a line when it's finished,
match that line in its output. Here `./install-data.sh` stands for your own
installer:

```wrapp
SIGNAL finished
  PARAM installer --kind=process
  ON LOG "${param.installer.output}" CONTAINS "Installation complete"   # the line your installer writes
END
RUN --done-when=finished ./install-data.sh
```

`START` takes `--fail-when` too, for a process that runs beside other steps
([START](../../wrapp/instructions/start.md)).

## A complete example

Notepad++, installed by its own installer through the wine module. Its
`RUN` combines a time limit with two things to watch:

```wrapp
# Notepad++, installed by its own installer, failing the build if it hangs.
USE wine

STAGE notepad-plus-plus FROM wine::macfixes-11.23-build4
  WINE::PREFIX --create

  ADD --checksum=sha256:ce3267f5c4e7e42f847e00f4b20234da6150647203033cdde34a69593efc3152 \
      https://github.com/notepad-plus-plus/notepad-plus-plus/releases/download/v8.9.9.1/npp.8.9.9.1.Installer.x64.exe \
      "C:\setup\npp-installer.exe"

  # Triggers when Program Files hasn't grown for ten minutes.
  SIGNAL stuck ON STALLED "SharedSupport/wine-prefix/drive_c/Program Files" --for=10m

  RUN --fail-when=stuck --timeout=30m
    wine 'C:\setup\npp-installer.exe' /S
  WITH
    # No CPU used for a minute: a dialog waiting for an answer.
    ON WINE::CPU-IDLE 1m THEN FAIL "The installer is waiting for something"
  END

  APP --name=Notepad++ --default-id=com.example.notepad-plus-plus
  LAUNCH
    RUN wine 'C:\Program Files\Notepad++\notepad++.exe'
  END
END

# The app is the stage: its signal watches the tree, so its steps stay in it.
FROM notepad-plus-plus
```

## A common mistake

`--monitor-process` gives a signal the step's process. A `STALLED` signal
takes none, as it's watching already, so giving it one is an error:

```wrapp
SIGNAL stuck ON STALLED "SharedSupport/wine-prefix/drive_c/Program Files" --for=10m
RUN --monitor-process=stuck wine 'C:\setup\npp-installer.exe' /S
```

```text
app.wap:6:3: error[not-a-process-signal]: RUN --monitor-process=stuck: the flag gives stuck one process, and stuck takes none, being armed already
```

`lint` reports it only once it plans the stage. It does by default when
the top level's `FROM` names the stage, as in the complete example; check
another stage with `wrappa lint app.wap --target <stage>`. Give the signal
to `--fail-when` instead.

## See also

- [Show progress while an installer runs](show-progress.md)
- [Signals](../concepts/signals.md): what a signal and a trigger are
- [RUN](../../wrapp/instructions/run.md): `--fail-when`, `--done-when` and
  `--timeout`
- [Arming a signal](../../wrapp/states-and-signals.md#arming-a-signal)
