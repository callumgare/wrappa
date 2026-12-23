# An app won't open

The build worked, but the app fails when you open it, or seems to do
nothing. Find what you see below. Each section gives the cause and the fix.

## An error window appears

When a launch fails, the app shows an error window rather than vanishing. It
says what failed:

- **A step or the program**, with its exit status or the signal that ended
  it: `RUN at app.wap:12 failed: its command exited with status 3`.
- **Something wrappa checked before starting it**, such as a program that
  isn't on this Mac, or a store it refused.

Press **Show Log** to see the launch's log in the Finder. The log has
everything the program printed, which may say why it stopped
([The error window](../../app-runtime.md#the-error-window)).

If you quit the app yourself, no error window appears. A quit isn't a
failure.

## Find the launch's log

Every launch keeps its log in a folder named by the app's id:

```text
~/Library/Logs/wrappa/<bundle id>/launch-<time>.log
```

For Stay Awake, that's `~/Library/Logs/wrappa/com.example.stay-awake/`. Each
log is named for when the launch started (`launch-20261210-143005.log`), and
the newest 10 are kept.

wrappa's own lines start with `[wrappa]` and the time. They record each step
starting and ending (`RUN at app.wap:12 started`), each store, any wait, any
failure, and the exit status. Everything else is what the launch's programs
wrote ([Logs](../../app-runtime.md#logs)).

### What the exit status means

The log records the launch's exit status:

| Exit status | The launch |
| --- | --- |
| 0 | ran without failing, or you quit it |
| 1 | its program exited with 1, or wrappa failed it, such as for a store refused or a program missing: the log says which |
| 128 + n | a signal ended its program: 137 is 128 + 9, `SIGKILL` |
| any other | its program, or a failed step's command, exited with it |

The full table is in
[When a launch ends](../../app-runtime.md#when-a-launch-ends).

## macOS says the app can't be opened

By default a build signs the app ad hoc. **An ad hoc signed app opens on the
Mac that built it, and another Mac refuses it** as from an unidentified
developer. The person on that Mac can still allow it, as Apple's
[Open a Mac app from an unknown developer](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac)
describes.

To share an app, sign it with your Developer ID, then notarise it:

```sh
wrappa build app.wap --out "Stay Awake.app" --allow-path stay-awake.sh \
    --sign "Developer ID Application: …"
```

Signing alone isn't enough: until the app is notarised, another Mac refuses
it as it does an ad hoc signed one. wrappa doesn't notarise it. That's left
to you, before you share it ([Signing](../../cli/build.md#signing)).

## Only the Dock icon appears, and nothing happens

The launcher shows its Dock icon from the moment the app opens. A program
with no window of its own shows nothing else, by design: an app that runs
`LAUNCH /usr/bin/caffeinate -d` keeps the Mac awake with only its Dock icon.
Choose **Quit** from the Dock menu to end it.

If the program should show a window, the launch may be waiting. Open the
newest log to see what for:

- **A store's lock.** Another copy of the app, or a build, holds the lock
  of a store the launch reads. The log names the holder. The launch waits
  for the lock with no time limit.
- **Rosetta.** The app needs Rosetta and macOS is offering to install it.
  The log says "waiting for Rosetta to be installed" (see below).

To stop waiting, choose **Quit** from the app's Dock menu
([Before the first step](../../app-runtime.md#before-the-first-step)).
Close the other copy of the app, or let the build finish, then open it again.

## "Bad CPU type in executable", or the app needs Rosetta

An x86_64 program can't start on Apple silicon without Rosetta. Started from
a native app, it fails with "Bad CPU type in executable", and macOS
[doesn't offer Rosetta](../../modules/rosetta.md#why-a-module-and-not-an-x86_64-app).

`ROSETTA::REQUIRE`, from the rosetta module, fixes this. Write it in the
build and in the `LAUNCH` block, before the program runs. At launch it asks
macOS to offer Rosetta and waits for it. If the person declines, the launch
may fail, saying the app needs Rosetta, or wait until they quit the app from
its Dock menu. To install Rosetta from Terminal, run
`softwareupdate --install-rosetta --agree-to-license`
([`ROSETTA::REQUIRE`](../../modules/rosetta.md#rosettarequire)).

An app that uses the wine module needn't write it: the module does.

## A program isn't on this Mac

The launch fails, naming the program and the step that uses it. Before the
first step, the launcher checks for each program the launch is sure to use,
such as the first word of a `RUN`. The Mac that opens an app may not be the
one that built it.

Put the program in the app with `ADD`, and run it by its path there, such as
`Resources/ScummVM.app/Contents/MacOS/scummvm`. macOS's own programs, such
as `caffeinate` and `osascript`, are on every Mac.

## The program can't save its files

The app is signed, so a launch must never write to it. The program starts
in the app's `Contents/` folder. One that saves beside itself, or in the
folder it starts in, would write into the app. Keep its files in a store,
and pass the store's folder in a `LAUNCH` block, as the Beneath a Steel Sky
example does:

```wrapp
STORE saves --key=com.example.beneath-a-steel-sky.saves
LAUNCH
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 \
      --savepath=${store.saves} --auto-detect
END
```

[Stores](../../wrapp/stores.md#at-launch) has the details.

## The launch refuses a store

The launch fails, naming a store's key, what the store records, and what the
launch declares. This happens after you change a `STORE`'s retention,
sharing or lock, and rebuild. The store on the Mac was made the old way.

Give the changed store a new `--key`. Or remove the old store, which
deletes what's in it:

```sh
wrappa store remove com.example.beneath-a-steel-sky.saves --app com.example.beneath-a-steel-sky
```

`wrappa store list` shows the stores on this Mac
([`wrappa store`](../../cli/store.md)).

## Still stuck

[The app at runtime](../../app-runtime.md) says everything the launcher
does when an app opens. If the build itself fails, see
[A build fails](build-fails.md).
