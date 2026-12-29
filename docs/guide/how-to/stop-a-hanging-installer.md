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
is often better than a limit on time. Write the installer's command on a
line of its own, and watch a folder it fills with `STALLED` in its `WITH`:

```wrapp
RUN
  wine 'C:\setup\npp-installer.exe' /S
WITH
  ON STALLED "SharedSupport/wine-prefix/drive_c/Program Files" --for=10m
    FAIL "The installer has stopped making progress"
  END
END
```

`STALLED` triggers when the folder's size hasn't changed for ten minutes.
[`FAIL`](../../wrapp/instructions/fail.md) then ends the installer, and the
step fails with your message. An `ON` in a `WITH` listens only while its step
runs, so later steps that write nothing to the folder never set it off.

If progress shows in more than one way, such as a log and a folder, name a
signal for each, and watch them together with `QUIET`. It triggers once
none of them has triggered for that long
([`QUIET`](../../wrapp/variables-and-signals.md#quiet-nothing-for-a-while)).

## Fail when a Windows installer goes idle

An installer run through the wine module may stop to ask a question that
nobody will answer. `WINE::CPU-IDLE` triggers once Wine has used no CPU for a
while ([Signals](../../modules/wine/running-programs.md#signals)). Listen for it
in the `RUN`'s `WITH`:

```wrapp
RUN
  wine 'C:\setup\npp-installer.exe' /S
WITH
  ON WINE::CPU-IDLE 1m THEN FAIL "The installer is waiting for something"
END
```

## Move on when it finishes but never exits

Some installers finish their work, then never exit. In place of `FAIL`,
give [`STOP`](../../wrapp/instructions/stop.md) once the work is done.
wrappa ends the installer and the step succeeds. For an installer that writes a line when it's finished,
match that line in its output. Here `./install-data.sh` stands for your own
installer:

```wrapp
RUN
  ./install-data.sh
WITH
  # the line your installer writes
  ON OUTPUT CONTAINS "Installation complete" THEN STOP
END
```

`RUN --detach` takes a `WITH` too, for a process that runs beside other steps
([`RUN --detach`](../../wrapp/instructions/run.md#run---detach)).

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

  RUN --timeout=30m
    wine 'C:\setup\npp-installer.exe' /S
  WITH
    # Program Files hasn't grown for ten minutes.
    ON STALLED "SharedSupport/wine-prefix/drive_c/Program Files" --for=10m
      FAIL "The installer has stopped making progress"
    END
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

`FAIL` and `STOP` act on the step whose `WITH` they're in. An `ON` written
after the step belongs to no step, so there's nothing for them to end:

```wrapp
RUN wine 'C:\setup\npp-installer.exe' /S
ON STALLED "SharedSupport/wine-prefix/drive_c/Program Files" --for=10m
  FAIL "The installer has stopped making progress"
END
```

```text
app.wap:3:3: error[wrong-context]: FAIL isn't taken in a build's ON body: it's taken in an ON's body in a build's WITH, an ON's body in a launch's WITH.
```

Move the `ON` into the `RUN`'s `WITH`, with the command on a line of its own.

## See also

- [Show progress while an installer runs](show-progress.md)
- [Signals](../concepts/signals.md): what a signal and a trigger are
- [RUN](../../wrapp/instructions/run.md): its `WITH`, and `--timeout`
- [When a signal listens](../../wrapp/variables-and-signals.md#when-a-signal-listens)
