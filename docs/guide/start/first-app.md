# Tutorial: your first app

In this tutorial you'll turn a small shell script into a Mac app called
*Stay Awake*. When you open it, it keeps your Mac from sleeping and shows a
dialog. When you press **Stop**, your Mac can sleep again and the app quits.

It takes about ten minutes. You'll need [wrappa installed](install.md) and a
Terminal window. You don't need to know Docker or Swift.

## Write the script

Make a folder for the app and go into it:

```sh
mkdir stay-awake
cd stay-awake
```

Make a file named `stay-awake.sh` in that folder, holding this:

```sh
#!/bin/sh
# Keeps the Mac awake until you press Stop.

# caffeinate stops on its own when this script ends (-w).
caffeinate -d -i -w $$ &

osascript -e 'display dialog "Your Mac will stay awake until you press Stop." buttons {"Stop"} default button "Stop" with title "Stay Awake"' >/dev/null
```

Both programs it uses come with macOS. `caffeinate` keeps the Mac awake and
`osascript` shows the dialog.

Make the script runnable, then try it:

```sh
chmod 755 stay-awake.sh
./stay-awake.sh
```

A dialog titled *Stay Awake* appears. Press **Stop**, and the script ends.
Now you'll make it an app.

## Write the `.wap` file

A `.wap` file is the recipe wrappa builds an app from. Make a file named
`app.wap`, next to the script:

```wrapp
APP --name="Stay Awake" --default-id=com.example.stay-awake

ADD stay-awake.sh MacOS/stay-awake.sh
LAUNCH MacOS/stay-awake.sh
```

Each of these is a statement, and the word it starts with is its instruction:

- `APP` names the app. Every Mac app also needs a unique id, written backwards
  like a web address. `com.example.stay-awake` will do for now.
- `ADD` copies your script into the app, at `MacOS/stay-awake.sh`. Paths in
  the app start from its `Contents` folder.
- `LAUNCH` says what to run when someone opens the app.

## Check it

Before building, ask wrappa to check the file:

```sh
wrappa lint app.wap
```

wrappa refuses:

```text
app.wap:3:1: error[path-not-allowed]: /Users/you/stay-awake/stay-awake.sh is outside the app, and nothing allows reading it: allow it (--allow-path), pin it with --checksum, or give it as an input
```

That's expected. A build reads only the files you allow, even ones beside the
`.wap` file, so a build can't read your files by accident. Allow the script by
naming it with `--allow-path`:

```sh
wrappa lint app.wap --allow-path stay-awake.sh
```

This time wrappa prints nothing, which means the file is fine.

## Build it

Now build the app:

```sh
wrappa build app.wap --out "Stay Awake.app" --allow-path stay-awake.sh
```

wrappa shows each step as it runs, then how long it took:

```text
──────────┬─ Building app.wap
          │
     0.0s │  ADD stay-awake.sh MacOS/stay-awake.sh
          │
     0.1s │  Signed (ad hoc)
     0.0s │  Moved to ~/"stay-awake/Stay Awake.app"
          │
──────────┴─ Built in 0.2s (1 step ran, 0 restored from cache)
```

Only `ADD` has a row: it's the one step that changes the app. `APP` and
`LAUNCH` are worked out before the build starts, rather than run, so they
aren't shown. `wrappa build -v` shows every statement. wrappa also signed
the app, so macOS will open it.

Build it again with the same command, and the step's row becomes
`cached │ 1 step`: nothing it reads has changed, so wrappa restored what it
made last time instead of running it.

## Open it

```sh
open "Stay Awake.app"
```

The *Stay Awake* dialog appears, and the app's icon is in the Dock:

![The Stay Awake dialog, saying "Your Mac will stay awake until you press Stop.", with a Stop button](images/stay-awake-dialog.png)

While the dialog is open, your Mac won't sleep. Press **Stop**, and the app quits.

You can also find `Stay Awake.app` in Finder and double-click it, or drag it to
your Applications folder.

## Look inside

An app is a folder. List what's in yours:

```sh
find "Stay Awake.app" -type f
```

Among the files are the two that matter here:

```text
Stay Awake.app/Contents/MacOS/stay-awake.sh
Stay Awake.app/Contents/MacOS/wrappa-launcher
```

Your script is where `ADD` put it. Beside it is wrappa's launcher, the
program macOS starts when the app opens. The launcher runs what `LAUNCH`
named.

## Change it and rebuild

Change the dialog's text in `stay-awake.sh`, for example to "Staying awake.
Press Stop to let your Mac sleep.", then build again:

```sh
wrappa build app.wap --out "Stay Awake.app" --allow-path stay-awake.sh
```

wrappa replaces the app with the new build. Open it again and you'll see the
new text.

## What you built

You've built a signed Mac app from a three-line `.wap` file. Along the way
you've used the instructions most apps start with (`APP`, `ADD` and
`LAUNCH`), checked a file with `wrappa lint`, and met the sandbox that
decides what a build may read.

The finished files are in
[examples/stay-awake/](../../../examples/stay-awake/) in wrappa's
repository.

Next:

- [How wrappa works](../concepts/how-wrappa-works.md): what happens between
  the `.wap` file and the app.
- [The instructions](../../wrapp/instructions.md): everything `APP`, `ADD` and
  `LAUNCH` can do.
