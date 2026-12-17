# Stay Awake

A shell script as a Mac app. Opened, it keeps the Mac awake (`caffeinate`)
and shows a dialog (`osascript`) until you press **Stop**. It uses only
macOS's own programs and downloads nothing.

It's the app [Tutorial: your first app](../../docs/guide/start/first-app.md)
builds, step by step.

## Build it

From this folder:

```sh
wrappa build app.wap --out "Stay Awake.app" --allow-path stay-awake.sh
```

`--allow-path` lets the build read the script, which is outside the app.

## What it shows

- `ADD` of a file beside the `.wap` file
- `APP --name` and `--default-id`
- `LAUNCH` of a program in the app
