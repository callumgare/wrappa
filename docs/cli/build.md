# wrappa build

```text
wrappa build <file> --out <app> [--target <stage>] [--input <name>=<value>]… [--app-id <id>] [--icon <path>] [--sign <identity>] [--cache all|off] [--lock-wait <duration>] [--force] [--allow-path <path>]… [--allow-net-req <url>]… [--reporter auto|pretty|plain|json|none] [-v|-vv]
```

Builds a stage into an app with the runner, then signs it, showing its
progress on stderr as it goes ([Progress](#progress)).

| Option | Meaning |
| --- | --- |
| `--out <app>` | Where the app is written. An app already there is replaced if its bundle id is the one being built; otherwise the build fails before it starts, naming both ids, unless `--force` is given. Anything else there (a file, a folder that isn't an app) fails it too. A failed build leaves what was there as it was. An app there that's running fails the build at the swap, naming its processes ([swift-api.md § "Installing"](../swift-api.md#installing)) |
| `--force` | Replaces whatever is at `--out`, whatever its id |
| `--target`, `--input`, `--allow-path`, `--allow-net-req` | As for [`plan`](plan.md) |
| `--app-id <id>` | The app's id, over the `.wap` file's `APP --default-id`; never `wrappa` ([APP](../wrapp/instructions/app.md)) |
| `--icon <path>` | The app's icon, an `.icns` (any other file is a warning), over the `.wap` file's `APP --icon`. A relative path is from the current directory, not the app. It's copied in to the app's `Resources/` ([APP](../wrapp/instructions/app.md)), and is allowed by being given, as an input's path is. |
| `--sign <identity>` | Signs the app with this code-signing identity from the person's keychain (`Developer ID Application: …`, or its SHA-1 hash), with the hardened runtime, rather than ad hoc ([Signing](#signing)) |
| `--cache all\|off` | Which layers the build uses: `all` (the default) restores and keeps them; `off` restores none and keeps none ([building/what-builds-keep.md](../building/what-builds-keep.md#layers)) |
| `--lock-wait <duration>` | How long a step waits for a store's [lock](../glossary.md#lock) another build or app holds before failing, as `30s` or `1h30m` ([wrapp/types.md](../wrapp/types.md)); 30 minutes by default ([wrapp/stores.md § "How a lock is held"](../wrapp/stores.md#how-a-lock-is-held)) |
| `--reporter <reporter>` | How it shows its progress: `auto` (the default), `pretty`, `plain`, `json` or `none` ([Reporters](#reporters)) |
| `-v`, `--verbose` | Shows more of the build: `-v` every statement it reaches, `-vv` (`--verbose` twice) that and what only debugging needs. `json` and `none` ignore it ([Detail levels](#detail-levels)) |

A build never asks anything: what it needs is given before it starts.

## Progress

`wrappa build` shows its progress on stderr, and writes nothing to stdout. By
default that's a table: a row for each [step](../glossary.md#step) the build
reaches, in the [run order](../glossary.md#run-order), beside a column of
statuses and times. `--reporter` chooses how it's written, and `-v` how much
of the build it shows.

**The table's layout isn't specified**, and may change between versions. A
program reads `--reporter json` instead, or the same
[events](../glossary.md#event) from the Swift API. The table is drawn from
those alone ([formats/events.md § "The builder's events"](../formats/events.md)).

Here a version of the gallery's Beneath a Steel Sky
(`examples/beneath-a-steel-sky/`) is built. ScummVM is in a stage `scummvm`,
and the game in a stage `game` built `FROM` it. Only the icon changed since
the last build:

```text
$ wrappa build app.wap --target game --input edition=cd --out ~/Games/"Beneath a Steel Sky.app" --allow-path .
──────────┬─ Building app.wap
          │  Target game
          │  Input  edition = "cd"
          │
   cached │  scummvm › 1 step
     3.0s │  game › ADD --checksum=sha256:53209b94…4593 --unpack "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-c…
     0.1s │  game › ADD icon.icns Resources/icon.icns
     0.1s │  game › ADD patches/subtitles.diff Resources/patches/
     1.4s │  game › RUN patch -d Resources/bass-cd-1.2 -p1 -i ../patches/subtitles.diff
     0.1s │  game › ADD patches/music-fix.diff Resources/patches/
     1.4s │  game › RUN patch -d Resources/bass-cd-1.2 -p1 -i ../patches/music-fix.diff
     0.1s │  game › ADD patches/widescreen.diff Resources/patches/
     1.4s │  game › RUN patch -d Resources/bass-cd-1.2 -p1 -i ../patches/widescreen.diff
     0.2s │  game › ADD /Users/you/beneath-a-steel-sky/fonts/ Resources/fonts/
     2.4s │  game › RUN fc-cache Resources/fonts
     0.3s │  game › RUN ./verify.sh Resources/bass-cd-1.2
          │
     2.2s │  Signed (ad hoc)
     0.1s │  Moved to ~/"Games/Beneath a Steel Sky.app"
          │
──────────┴─ Built in 17.7s (11 steps ran, 1 restored from cache)
```

<details>
<summary>The same build with <code>-v</code>, showing every statement and value</summary>

```text
──────────┬─ Building app.wap
          │  Target game
          │  Input  edition = "cd"
          │
          │  INPUT edition --default=cd
          │  INPUT patches --kind=list --of=text --default=["subtitles", "music-fix", "widescreen"]
          │  APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky
          │  STORE saves --key=com.example.beneath-a-steel-sky.saves
          │  SIGNAL patched
          │    ON MANUAL TRIGGER
          │    FIELD patch --kind=text
          │  END
          │  SIGNAL announced
          │    ON MANUAL TRIGGER
          │    FIELD patch --kind=text
          │  END
          │  LAUNCH
          │    RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 \
          │        --savepath=${store.saves} --auto-detect
          │  END
          │  USE ./modules/fonts.wap
          │    REGISTER INSTRUCTION install-fonts
          │      PARAM source --kind=host-relative-path
          │      ADD ${param.source} Resources/fonts/
          │      RUN fc-cache Resources/fonts
          │    END
          │  REGISTER INSTRUCTION verify handlers/verify
          │  STAGE scummvm
          │    CONST scummvm-version = "2026.4.0"
          │    CONST scummvm-checksum = "sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598"
   cached │    ADD --checksum=${const.scummvm-checksum} \
          │                   └ "sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598"
          │        --unpack=ScummVM.app \
          │        https://downloads.scummvm.org/frs/scummvm/${const.scummvm-version}/scummvm-${const.scummvm-version}-macosx.dmg \
          │                                                  └ "2026.4.0"                     └ "2026.4.0"
          │        Resources/ScummVM.app
   cached │  END
          │  STAGE game FROM scummvm
     3.0s │    ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \
          │        --unpack \
          │        "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
          │        Resources/
          │    IF ${input.edition} == "floppy"
          │       └ "cd"
          │      (Not taken)
          │    ELSE IF ${input.edition} == "cd"
          │            └ "cd"
     0.1s │      ADD icon.icns Resources/icon.icns
          │          (Changed: icon.icns)
          │    ELSE
          │      (Not taken)
     0.1s │    END
          │    ON SIGNAL patched
          │      TRIGGER announced --patch=${event.patch}
          │    END
          │    FOR patch IN ${input.patches}
          │                 └ ["subtitles", "music-fix", "widescreen"]
          │      (Loop 1/3, patch = "subtitles")
     0.1s │      ADD patches/${loop.patch}.diff Resources/patches/
          │                  └ "subtitles"
     1.4s │      RUN patch -d Resources/bass-cd-1.2 -p1 \
          │          -i ../patches/${loop.patch}.diff
          │                        └ "subtitles"
          │      TRIGGER patched --patch=${loop.patch}
          │        │                     └ "subtitles"
          │        ├ patched signal triggered (patch = "subtitles")
          │        ├ announced signal triggered (patch = "subtitles")
          │        ╰─
          │      (Loop 2/3, patch = "music-fix")
     0.1s │      ADD patches/${loop.patch}.diff Resources/patches/
          │                  └ "music-fix"
     1.4s │      RUN patch -d Resources/bass-cd-1.2 -p1 \
          │          -i ../patches/${loop.patch}.diff
          │                        └ "music-fix"
          │      TRIGGER patched --patch=${loop.patch}
          │        │                     └ "music-fix"
          │        ├ patched signal triggered (patch = "music-fix")
          │        ├ announced signal triggered (patch = "music-fix")
          │        ╰─
          │      (Loop 3/3, patch = "widescreen")
     0.1s │      ADD patches/${loop.patch}.diff Resources/patches/
          │                  └ "widescreen"
     1.4s │      RUN patch -d Resources/bass-cd-1.2 -p1 \
          │          -i ../patches/${loop.patch}.diff
          │                        └ "widescreen"
          │      TRIGGER patched --patch=${loop.patch}
          │        │                     └ "widescreen"
          │        ├ patched signal triggered (patch = "widescreen")
          │        ├ announced signal triggered (patch = "widescreen")
          │        ╰─
     7.0s │    END (of FOR patch)
          │    FONTS::INSTALL-FONTS fonts/
          │      (From modules/fonts.wap:3)
          │      PARAM source --kind=host-relative-path
     0.2s │      ADD ${param.source} Resources/fonts/
          │          └ "/Users/you/beneath-a-steel-sky/fonts/"
     2.4s │      RUN fc-cache Resources/fonts
          │    VERIFY Resources/bass-cd-1.2
          │      (From handlers/verify)
     0.3s │      RUN ./verify.sh Resources/bass-cd-1.2
    14.8s │  END (of stage game)
          │
     2.2s │  Signed (ad hoc)
     0.1s │  Moved to ~/"Games/Beneath a Steel Sky.app"
          │
──────────┴─ Built in 17.7s (11 steps ran, 1 restored from cache)
```

</details>

- **The first rows** name the file, the `--target` and each
  [input](../glossary.md#input) given with `--input`.
- **A finished row never changes.** Only the rows of what's running are redrawn.
- **After the last statement**, signing and installing have a row each.
- **The last row** gives the outcome, its time, and how many steps ran, were
  restored, failed or were cancelled, each counted once.

| Status | For |
| --- | --- |
| `cached` | A step restored from a [layer](../glossary.md#layer), or a block whose every step was |
| A spinner and the time so far | What's running |
| A time (`1.4s`, `1m 2s`) | How long a step, a block, signing or installing took. A step's is its run alone; a block's includes keeping its layers. |
| `failed` | A step that failed |
| `cancelled` | The step running when the build was cancelled |

**What a step writes** is shown under it while it runs, its last few lines at
a time. The output is removed when the step succeeds, and its last 200 lines
stay when it fails. The table says when there were earlier lines, or when the
builder dropped some that came faster than they could be drawn. Escape
sequences are removed, and a progress bar rewritten in place is one line.

**A [signal](../glossary.md#signal)'s [trigger](../glossary.md#trigger)** is a
line among that output, with its data
(`copying signal triggered ×52 (done = 364, total = 1024)`). Triggers of one
signal with no output between them share a line, which counts them and shows
the latest one's data. They go with the output when the step succeeds. A
`TRIGGER` statement's own trigger stays under it, where the statement is shown.

**A [process](../glossary.md#process) that `RUN --detach` began** has a group of its
own while it lives, headed by its name and command. A row then says how it
ended, such as `(Stopped)` or `(Exited with status 1)`. Its output stays only
when it failed.

**Under a step** the table also says:

- that it's waiting for a [lock](../glossary.md#lock), and which build or app
  holds it;
- how much of a download has arrived;
- that a layer is being kept or restored;
- a warning, ending with its [check id](../cli.md#check-ids) when a check found
  it: `(Warning: nothing reads const.scummvm-arch [unused-declaration])`.

**What an earlier build reached the same way is muted**
([building/what-builds-keep.md § "Statements unchanged since an earlier build"](../building/what-builds-keep.md#statements-unchanged-since-an-earlier-build)).

### Reporters

| `--reporter` | Writes |
| --- | --- |
| `auto` (the default) | `pretty` when stderr is a terminal and `TERM` isn't `dumb`; `plain` otherwise, as in a CI log or a file. |
| `pretty` | The table, the rows of what's running redrawn in place. A row wider than the terminal is cut with `…`. |
| `plain` | The same rows, each written once, never redrawn and never cut. |
| `json` | The builder's events on stderr, one JSON object a line, each with its `kind` ([formats/events.md § "The builder's events"](../formats/events.md)). |
| `none` | Nothing. |

`json` and `none` ignore `-v`. With either, a failure is printed after the
events, or alone ([Failures in the table](#failures-in-the-table)).

- **`plain` writes a step's output and triggers as they arrive**, and never
  removes them, so a CI log shows a step that hangs. Only a run of one
  signal's triggers is held back until it ends. A wait for a lock is written
  when it starts and when it ends, at every detail level. There's no spinner,
  and a download's progress isn't written.
- **`pretty` leaves the terminal as it found it**, its cursor shown, however
  the build ends.
- **Only `pretty` is coloured**, and not when `NO_COLOR` is set (and not empty)
  or `TERM` is `dumb`. Statements are coloured as a code editor colours them
  ([language-support.md § "What's highlighted"](../language-support.md#whats-highlighted)).
  Where the table is coloured, the file, the places it names and the app's path
  are links.
- **Where the locale's character set isn't UTF-8**, the table is drawn in ASCII.

> **Familiar with Docker?** `--reporter` is `docker build --progress`, and
> `pretty` is Docker's `tty`. The table follows the `.wap` file rather than
> Docker's numbered steps.

### Detail levels

How much of the build the table shows is its
[detail level](../glossary.md#detail-level):

| Level | Given by | Shows |
| --- | --- | --- |
| compact | (the default) | A row for each step, its values in place and its checksums shortened |
| full | `-v` | Every statement the run order reaches, as `wrappa fmt` writes it, with the value of each `${…}` beneath it |
| debug | `-vv` | full, with each step's output and triggers kept, no checksum shortened, notes such as a file coming from the download cache, and the three slowest steps |

- **compact leaves out what isn't a step.** `APP` and `LAUNCH` are worked out
  while planning, so they have no row. Nor do `RUN --detach`, `STOP`, `WAIT`, `MOUNT`
  and `UNMOUNT`, though a started process's output is still shown. A stage's
  restored steps share one row (`cached │ 1 step`). A warning has a row saying
  where its statement is written. A step that fails is shown as full shows it,
  except in `plain` once it has written a line.
- **Of a command written as [a block](../wrapp/syntax.md#a-command-as-a-block)**,
  compact shows the first line, with `…` when there are more, and leaves out
  its `WITH`. full shows all of it.
- **full and debug say why a step ran** rather than being restored, such as
  `(Changed: icon.icns)`
  ([building/what-builds-keep.md § "Why a step ran"](../building/what-builds-keep.md#why-a-step-ran)).
- **What wrappa adds is in parentheses.** A branch not taken shows
  `(Not taken)`, and each round of a `FOR` is headed by its value.
- **A [custom instruction](../glossary.md#custom-instruction)'s statements**
  are under its use, headed by where they come from. So are a
  [code instruction](../glossary.md#code-instruction)'s.

### Failures in the table

**A failure is said where it happened, and nothing is printed after the
table's last row.**

- **A step that fails** keeps its last lines of output, followed by what went
  wrong, such as `Exited with status 1`, and its
  [check id](../cli.md#check-ids) if it has one. Most have none. Signing or
  installing that fails says so under its row too.
- **A failure that's no step's** has a `failed` row of its own after the
  statements, with its check id. `--out` holding another app is one, and so is
  an app with no id (`[no-app-id]`).
- **Planning's errors** are printed as `wrappa lint` prints them
  ([Check ids](../cli.md#check-ids)), and no table is drawn. Its warnings are
  drawn in the table.
- **With `--reporter json` or `none`**, which draw no table, a failure is
  printed as any command's is, `error:` and its reason, after the events. The
  last lines the step wrote follow, if it wrote any, each after `  | `.

```text
   failed │  game › RUN patch -d Resources/bass-cd-1.2 -p1 \
          │    │ -i ../patches/${loop.patch}.diff
          │    │               └ "widescreen"
          │    │ patching file sky.dnr
          │    │ Hunk #1 FAILED at 214.
          │    │ 1 out of 1 hunk FAILED -- saving rejects to file sky.dnr.rej
          │    ╰─ Exited with status 1
          │
──────────┴─ Failed after 7.6s (7 steps ran, 1 restored from cache, 1 failed)
```

## Stopping a build

Ctrl-C (`SIGINT`), `SIGTERM` or `SIGHUP` during `wrappa build` cancels the
build rather than ending the CLI at once, as the build's processes live in
sessions of their own and would be left running
([wrapp/processes-and-mounts.md](../wrapp/processes-and-mounts.md)). The
build is cancelled as [swift-api.md § "Building"](../swift-api.md#building)
cancels one: what it started is stopped as `STOP` does, its mounts removed,
its session stores and staging removed and its locks released, and what was
at `--out` is left as it was. The table ends with the running step's row,
`cancelled`, and a last row saying `Cancelled after <time>`, and nothing after it. The CLI exits with 128 plus
the signal's number: 130 for Ctrl-C. With `--reporter json`, the events end
with the `cancelled` outcomes of the running step, each block open around
it, and the build. With `json` or `none`, which draw no table,
`error: cancelled` follows. A build stopped while it's planned, before the
table starts, prints `error: cancelled` alone with `pretty` and `plain` too.

```text
   cached │  scummvm › 1 step
     3.0s │  game › ADD --checksum=sha256:53209b94…4593 --unpack "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-c…
cancelled │  game › ADD icon.icns Resources/icon.icns
          │    ╰─ Cancelled
          │
──────────┴─ Cancelled after 5.4s (1 step ran, 1 restored from cache, 1 cancelled)
```

A second signal while it's cleaning up ends the CLI at once, with 128 plus
that signal's number. It says, on a line of its own where the running rows
were, that its mounts and session folders may be left behind. What the build
started is still stopped, and the disk images it attached detached, as when
the CLI is killed
([wrapp/processes-and-mounts.md § "A `RUN`'s processes"](../wrapp/processes-and-mounts.md#a-runs-processes));
its locks are let go of as the CLI ends.

## Signing

The build's last step signs the app, as macOS runs nothing on Apple silicon
that isn't signed, and the build has changed what it copied in.

- **By default it's signed ad hoc**, with `/usr/bin/codesign`, which macOS
  has without Xcode. The app runs on the Mac that built it. Another Mac's
  Gatekeeper refuses it as from an unidentified developer until the person
  allows it.
- **With `--sign <identity>`** (or the [Swift API](../swift-api.md)'s), it's
  signed with that identity and the hardened runtime, for an app to share. The
  signature has a secure timestamp from Apple's server, so signing needs the
  network. Notarising the app is left to whoever shares it: until it's
  notarised, another Mac's Gatekeeper refuses it as it does one signed ad hoc.
- **Everything executable in the app is signed, from the inside out**: each
  program and library in the tree, each
  [executable handler](../glossary.md#executable-handler) copied in, the app's
  executable, and then the app. With `--sign`, a file that's already signed is
  signed again with the app's identity.
- **An ad hoc build leaves some files as they are**, when their signature still
  matches: a program already signed ad hoc with exactly the entitlements it
  would be given, and a library signed by anyone. So their clones keep
  sharing their blocks on disk. Anything changed since it was signed is signed
  again ([internals/building.md § "Signing the app"](../internals/building.md#signing-the-app)).
- **The entitlements are those the `.wap` file's `APP`s add up to**
  (`APP --entitlement`), and none it doesn't name
  ([APP](../wrapp/instructions/app.md)). They're given to the app and to the
  programs in its tree. A library is given none, as codesign puts entitlements
  in a program only. A bundle wrappa adds itself, such as the
  [rosetta module](../modules/rosetta.md)'s helper, is signed with none.
- **A symlink that leads out of the app fails the build**, as signing would
  refuse it (a Wine prefix's `dosdevices/z:`, pointing at `/`, is one). The
  failure names the link and the steps since the last check. A link inside the
  app is fine.
  - It's checked wherever a layer could be kept: after a step with nothing
    alive or in place, inside a `LAYER-HINT` too. It's also checked at the
    `STOP`, `WAIT` or `UNMOUNT` that ends the last of what was
    ([wrapp/processes-and-mounts.md § "Layers"](../wrapp/processes-and-mounts.md#layers)).
  - So a link that's gone by then passes, such as a mount's, or one a process
    makes only for as long as it runs.
- **Files in the app lose their Finder information and resource forks**
  (`com.apple.FinderInfo` and `com.apple.ResourceFork`), as codesign refuses
  them in a bundle.
- **Signing that fails fails the build**, naming the file.
