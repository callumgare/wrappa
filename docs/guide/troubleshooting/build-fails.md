# A build fails

When `wrappa build` fails, find its message below, with the cause and the
fix.

## Read the error

A problem in the `.wap` file is found before any step runs. It's reported at
its place, as `file:line:column: error[<check id>]:` and the reason:

```text
app.wap:2:1: error[unknown-instruction]: CMD isn't an instruction this wrappa knows: if it's a newer wrappa's, this one can't support it and needs updating
```

The word in brackets, `unknown-instruction`, is the problem's *check id*.
The [VS Code extension](../../language-support.md) shows it too, as a link
([the CLI's check ids](../../cli.md#check-ids)).
[Check ids](../../check-ids.md) shows each id's mistake, then the fix.

A step that fails is marked `failed`, and the line under it says what went
wrong, in full. What the step printed is kept above that line. The step is
shown as `wrappa fmt` writes it, a checksum shortened only when its row
wouldn't otherwise fit. These examples are from a Terminal window 100
columns wide:

```text
   failed │  RUN ls /Applications
          │    │ ls: /Applications: Operation not permitted
          │    ╰─ Exited with status 1
          │
──────────┴─ Failed after 0.4s (0 steps ran, 0 restored from cache, 1 failed)
```

## Run `wrappa lint` first

`wrappa lint` checks the file and plans the build without running a step.
Give it the same `--allow-path`, `--input` and `--target` as the build:

```sh
wrappa lint app.wap --allow-path stay-awake.sh
```

It prints nothing when it finds no problem. Fix what it reports and run it
again, as another problem may show up once the first is fixed. `lint` can't
find a problem that only running a step shows, such as a command that fails.

## "is outside the app, and nothing allows reading it"

```text
app.wap:4:1: error[path-not-allowed]: /Users/you/stay-awake/stay-awake.sh is outside the app, and nothing allows reading it: allow it (--allow-path), pin it with --checksum, or give it as an input
```

**A build reads only the files you allow, even the ones beside the `.wap`
file.** Allow the file or its folder when you build, as in
`wrappa build app.wap --out "Stay Awake.app" --allow-path stay-awake.sh`.
Or pin the file with `ADD --checksum=sha256:…`, which `wrappa hash <path>`
prints. Or take its path as an `INPUT`, given with `--input`
([Paths outside the app](../../isolation.md#paths-outside-the-app)). A URL
with no `--checksum` needs `--allow-net-req` or an input in the same way
([`request-not-allowed`](../../check-ids.md#request-not-allowed)).

## "doesn't match its checksum"

A file pinned with `--checksum` holds something else, so its `ADD` fails:

```text
   failed │  ADD --checksum=sha256:00000000…0000 stay-awake.sh MacOS/stay-awake.sh
          │    ╰─ /Users/you/stay-awake/stay-awake.sh doesn't match its checksum: expected sha256:0000000000000000000000000000000000000000000000000000000000000000, found sha256:0800e54a4c341875934107144fba689cf69a830839991ab089ff4fcb0c5d02da
```

For a download, the message names each URL wrappa tried:

```text
   failed │  ADD --checksum=sha256:5614527f…4598 \
          │    │ --unpack=ScummVM.app \
          │    │ https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg \
          │    │ Resources/ScummVM.app
          │    ╰─ Couldn't download: https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg: it doesn't match the checksum: it's sha256:9b1e0c7d24a3f5e6b8c9d0a1f2e3d4c5b6a7980112233445566778899aabbccd, not sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598
```

If you changed the file on purpose, paste the checksum `wrappa hash` prints
for it into the `ADD`. Otherwise it isn't the file the `.wap` file expects:
a download may have been replaced on its server, so check before you trust it.

## "Operation not permitted" or "Could not resolve host" in a `RUN`

A `RUN` command runs in a sandbox. It can read and write the app, and read
macOS's own files and the paths you allowed. Anything else fails as if it
had no permission:

```text
   failed │  RUN ls /Applications
          │    │ ls: /Applications: Operation not permitted
          │    ╰─ Exited with status 1
```

**A `RUN` also has no network**, unless the statement asks for it:

```text
   failed │  RUN curl -fsSLO https://www.scummvm.org/
          │    │ curl: (6) Could not resolve host: www.scummvm.org
          │    ╰─ Exited with status 6
```

- **For a file on your Mac**, allow it with `--allow-path`, or take its path
  as an input. A `RUN`'s `HOME` is a temporary folder, so `~` isn't yours
  ([RUN's sandbox](../../isolation.md#runs-sandbox)).
- **For a download**, prefer `ADD` with `--checksum`. wrappa downloads the
  file itself, and the checksum keeps the build repeatable.
- **For a command that must reach the network**, write
  `RUN --network=default …`, which gives it all of the network
  ([Programs' own requests](../../isolation.md#programs-own-requests)).

## "Exited with status …"

A step's command exited with a status other than 0. The build stops there:

```text
   failed │  RUN echo "making the folder" && false
          │    │ making the folder
          │    ╰─ Exited with status 1
```

The lines under the step are what the command printed, its last 200 at
most, so look there for its own error. To see the statements before it,
build again with `-v`.
`wrappa plan` prints every step without running any.

## "isn't on the search path"

A `RUN` names a program the build can't find:

```text
app.wap:2:1: error[program-not-found]: stay-awake: stay-awake isn't on the search path (/usr/bin:/bin:…)
```

Name a program in the app by its path from `Contents/`, as in
`RUN Resources/ScummVM.app/Contents/MacOS/scummvm --version`
([`program-not-found`](../../check-ids.md#program-not-found)).

## "is one of Apple's developer tools"

```text
app.wap:1:1: error[needs-command-line-tools]: git is one of Apple's developer tools, which needs Xcode's Command Line Tools, and this Mac has none
```

On a Mac without Xcode or its Command Line Tools, `git` and `python3` in
`/usr/bin` are only stubs. A step that uses one needs those tools on the Mac
that builds
([`needs-command-line-tools`](../../check-ids.md#needs-command-line-tools)).
Install them, or use a program macOS has. Name the tool bare (`git`), as its
path (`/usr/bin/git`) can't run in the sandbox.

## A rebuild doesn't pick up a change

wrappa restores a step from its layer when nothing the step reads has
changed. A `RUN`'s layer is keyed on its text, so a `RUN --network=default` isn't run
again when what it downloads changes ([Layers](../../building/what-builds-keep.md#layers)).
To build without restoring or keeping layers:

```sh
wrappa build app.wap --out "Stay Awake.app" --allow-path stay-awake.sh --cache off
```

[`wrappa clean layers`](../../cli/clean.md) empties the layer
cache, and leaves stores and downloads alone.

## The app's id, or the app at `--out`

- **"the app has no id"**: give it one with `APP --default-id=com.example.…`
  or `wrappa build --app-id`.
- **Something else is at `--out`**: a build replaces only an app with the same
  id. Choose another `--out`, or add `--force`.
- **The app at `--out` is running**: the build fails as it puts the new app
  in place, leaving the old one. Quit the app, then build again
  ([`wrappa build`](../../cli/build.md)).

If the build works and the app doesn't, see
[An app won't open](app-wont-open.md).
