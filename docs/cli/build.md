# wrappa build

```text
wrappa build <file> --out <app> [--target <stage>] [--input <name>=<value>]… [--app-id <id>] [--icon <path>] [--sign <identity>] [--cache all|off] [--lock-wait <duration>] [--force] [--allow-path <path>]… [--allow-net-req <url>]… [--reporter auto|pretty|plain|json|none] [-v|-vv]
```

Builds a stage into an app with the runner, then signs it, showing its
progress on stderr as it goes ([Progress](#progress)).

| Option | Meaning |
| --- | --- |
| `--out <app>` | Where the app is written. An app already there is replaced if its bundle id is the one being built; otherwise the build fails before it starts, naming both ids, unless `--force` is given. Anything else there (a file, a folder that isn't an app) fails it too. The app is built in a staging folder beside it, then swapped into place in one step, so a failed build leaves what was there as it was; an app there that's running (any process whose executable is inside it) fails the build at the swap, naming its processes ([swift-api.md § "Installing"](../swift-api.md#installing)) |
| `--force` | Replaces whatever is at `--out`, whatever its id |
| `--target`, `--input`, `--allow-path`, `--allow-net-req` | As for [`plan`](plan.md) |
| `--app-id <id>` | The app's id, over the `.wap` file's `APP --default-id`; never `wrappa` ([APP](../wrapp/instructions/app.md)) |
| `--icon <path>` | The app's icon, an `.icns`, over the `.wap` file's `APP --icon`. A relative path is from the current directory, not the app. It's copied in to the app's `Resources/` as one from outside the app is ([APP](../wrapp/instructions/app.md)), and is allowed by being given, as an input's path is. |
| `--sign <identity>` | Signs the app with this code-signing identity from the person's keychain (`Developer ID Application: …`, or its SHA-1 hash), with the hardened runtime, rather than ad hoc ([Signing](#signing)) |
| `--cache all\|off` | Which layers the build uses: `all` (the default) restores and keeps them; `off` restores none and keeps none ([building/what-builds-keep.md](../building/what-builds-keep.md#layers)) |
| `--lock-wait <duration>` | How long a step waits for a store's [lock](../glossary.md#lock) another build or app holds before failing, as `30s` or `1h30m` ([wrapp/types.md](../wrapp/types.md)); 30 minutes by default ([wrapp/stores.md § "How a lock is held"](../wrapp/stores.md#how-a-lock-is-held)) |
| `--reporter <reporter>` | How it shows its progress: `auto` (the default), `pretty`, `plain`, `json` or `none` ([Reporters](#reporters)) |
| `-v`, `--verbose` | Shows more of the build: `-v` every statement it reaches, `-vv` (`--verbose` twice) that and what only debugging needs. `json` and `none` ignore it ([Detail levels](#detail-levels)) |

A build never asks anything: what it needs is given before it starts.

## Progress

`wrappa build` shows its progress on stderr as a table of the
[run order](../glossary.md#run-order): each [statement](../glossary.md#statement)
the build reaches, in the order it reaches it, written as `wrappa fmt`
writes it, beside a gutter of statuses. What it restored from the
[layer](../glossary.md#layer) cache is muted, each step that ran can say why,
and a step's output hangs from it while it runs. `--reporter` chooses how
the table is written, and `-v` how much of the build it shows. The build's
stdout holds nothing.

Here a version of the gallery's Beneath a Steel Sky
(`examples/beneath-a-steel-sky/`) is built: ScummVM in a stage `scummvm`,
and the game in a stage `game` built `FROM` it, with an `IF` choosing the
icon and a `FOR` applying three patches. Only the icon changed since the
last build. This page's examples are drawn for a terminal 140 columns wide,
except where one says otherwise:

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
          │
     2.2s │  Signed (ad hoc)
     0.1s │  Moved to ~/"Games/Beneath a Steel Sky.app"
          │
──────────┴─ Built in 9.9s (8 steps ran, 1 restored from cache)
```

The same build with `-v` shows every statement, each value beneath its
`${…}`, and why the icon's `ADD` ran:

<details>
<summary>The same build with <code>-v</code></summary>

```text
──────────┬─ Building app.wap
          │  Target game
          │  Input  edition = "cd"
          │
          │  INPUT edition --default=cd
          │  INPUT patches --kind=list --of=text --default=["subtitles", "music-fix", "widescreen"]
          │  APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky \
          │      --icon=Resources/icon.icns
          │  STORE saves --key=com.example.beneath-a-steel-sky.saves
          │  LAUNCH
          │    RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 \
          │        --savepath=${store.saves} --auto-detect
          │  END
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
          │    FOR patch IN ${input.patches}
          │                 └ ["subtitles", "music-fix", "widescreen"]
          │      (Loop 1/3, patch = "subtitles")
     0.1s │      ADD patches/${const.patch}.diff Resources/patches/
          │                  └ "subtitles"
     1.4s │      RUN patch -d Resources/bass-cd-1.2 -p1 \
          │          -i ../patches/${const.patch}.diff
          │                        └ "subtitles"
          │      (Loop 2/3, patch = "music-fix")
     0.1s │      ADD patches/${const.patch}.diff Resources/patches/
          │                  └ "music-fix"
     1.4s │      RUN patch -d Resources/bass-cd-1.2 -p1 \
          │          -i ../patches/${const.patch}.diff
          │                        └ "music-fix"
          │      (Loop 3/3, patch = "widescreen")
     0.1s │      ADD patches/${const.patch}.diff Resources/patches/
          │                  └ "widescreen"
     1.4s │      RUN patch -d Resources/bass-cd-1.2 -p1 \
          │          -i ../patches/${const.patch}.diff
          │                        └ "widescreen"
     4.5s │    END (of FOR patch)
     7.6s │  END (of stage game)
          │
     2.2s │  Signed (ad hoc)
     0.1s │  Moved to ~/"Games/Beneath a Steel Sky.app"
          │
──────────┴─ Built in 9.9s (8 steps ran, 1 restored from cache)
```

</details>

The table is drawn from the builder's [events](../glossary.md#event) alone
([formats/events.md § "The builder's events"](../formats/events.md)),
so a caller of the Swift API, or a reader of `--reporter json`, can draw the
same table.

### Reporters

| `--reporter` | Writes |
| --- | --- |
| `auto` (the default) | `pretty` when stderr is a terminal and `TERM` isn't `dumb`; `plain` otherwise, as in a CI log or a file. |
| `pretty` | The table, its running rows redrawn in place as they change: a spinner and the time so far, the last lines a step wrote, a download's progress. Coloured ([Colour in the table](#colour-in-the-table)). |
| `plain` | The same table's rows, each written once and never redrawn, a step's output as it arrives ([The table as a log](#the-table-as-a-log)). Never coloured. |
| `json` | The builder's events, one JSON object a line, each with its `kind` ([formats/events.md § "The builder's events"](../formats/events.md)). |
| `none` | Nothing. |

`json` and `none` ignore `-v`. With either, a failure is printed after the
events, or alone, as `error:` and its reason ([Failures in the table](#failures-in-the-table)).

`pretty` keeps the terminal as it found it:

- **It redraws at most 20 times a second**, each redraw inside synchronized
  output where the terminal has it, so a burst of output is drawn once and
  never seen half drawn.
- **The cursor is hidden while it draws**, and shown again however wrappa
  ends: a build that succeeds, fails or is stopped, and a crash.
- **When the terminal is resized**, the running rows are redrawn at its new
  width; the rows already written are left as they were.
- **Running rows taller than the terminal** are cut to its height, keeping
  the bottom ones.

> **Coming from Docker?** `docker build --progress` chooses how its
> progress is written; `--reporter` does here, `pretty` being Docker's
> `tty`. Its table follows the `.wap` file rather than Docker's numbered
> steps, so it can show what each statement worked out and why a step ran.

### The table's layout

- **Rows are appended in the run order.** A finished row never changes:
  only the rows of what's running, at the bottom, are redrawn. `pretty` and
  `plain` write the same rows ([The table as a log](#the-table-as-a-log)).
- **Each row has a gutter**: a status column nine characters wide,
  right-aligned ([The status column](#the-status-column)), a space, a muted
  `│`, two spaces, then the row's content.
- **A statement's rows** are those `wrappa fmt` writes for it
  ([The style](fmt.md#the-style)), its comments and blank lines left out: its
  first line, each line it continues onto, and the values and labels
  wrappa adds beneath them ([Values and labels](#values-and-labels)).
- **A row wider than the terminal**, in `pretty`, has its checksums
  shortened first, except in debug
  ([Checksums in the table](#checksums-in-the-table)); a row still too wide
  is cut with `…`. `plain` never cuts a row.
- **The table starts once the build is planned**, so a build whose planning
  fails draws none ([Failures in the table](#failures-in-the-table)).

### The header and the footer

The header is the file being built, then what it was given:

- `──────────┬─ Building app.wap`, the file's name bold and a link to it
  ([Links in the table](#links-in-the-table));
- `Target <stage>`, when `--target` is given;
- `Input <name> = <value>`, a row for each [input](../glossary.md#input)
  given with `--input`, its value as JSON. A default isn't shown. An input
  the target never reads has its warning on its row:
  `Input  fullscreen = "true"  (Warning: --input fullscreen is given, but the target never reads input.fullscreen [unread-input])`;
- a blank row.

`Target` and `Input` are muted, and padded to one width, so the values
line up.

After the last statement come a blank row, then signing and installing,
each a row of its own in the default colour:

- **Signing**: `Signing (ad hoc)...` while it runs, then `Signed (ad hoc)`
  with its time. With `--sign`, the identity is named in place of
  `ad hoc` ([Signing](#signing)).
- **Installing**: `Moving to <path>...` while it runs, then
  `Moved to <path>` with its time. When `--out` is on another volume, the
  running row says `Moving to <path> (copying to another volume)...`, and
  `Moved to`'s time includes the copy.
- **A path under the home folder** starts `~/`. A path with a space in it
  is quoted, after a leading `~/`, so it pastes into a shell:
  `Moved to ~/"Games/Beneath a Steel Sky.app"`.

The footer is a blank row, then the build's outcome, bold, and its counts,
muted:

| Outcome | Footer |
| --- | --- |
| Built | `──────────┴─ Built in 9.9s (8 steps ran, 1 restored from cache)` |
| Failed | `──────────┴─ Failed after 7.6s (7 steps ran, 1 restored from cache, 1 failed)`, its outcome red |
| Cancelled | `──────────┴─ Cancelled after 5.4s (1 step ran, 1 restored from cache, 1 cancelled)`, its outcome yellow |

The counts are the build's steps, each counted once, by how it ended: one
that ran, one restored from a layer, one that failed, one cancelled. A step
that failed or was cancelled isn't counted as one that ran. `failed` and
`cancelled` are shown only when they aren't 0. Nothing follows the footer:
a failure is said in its row, and a cancellation in the footer.

### Detail levels

How much of the build the table shows is its
[detail level](../glossary.md#detail-level), given by `-v` (`--verbose`),
which may be given twice:

| Level | Given by | Shows |
| --- | --- | --- |
| compact | (the default) | A row for each step |
| full | `-v` | Every statement the run order reaches, as `wrappa fmt` writes it |
| debug | `-vv` | full, with each step's output kept, the notes only debug shows, and the slowest steps |

**compact** is a row for each step, `<stage> › <statement>`, the stage's
name and `›` muted. `START`, `STOP`, `WAIT`, `MOUNT` and `UNMOUNT` aren't
steps, so they have no row, though a started process's output and its end
are drawn at every level
([A started process's output](#a-started-processs-output)), and one that
fails, such as a `WAIT` whose process failed, is drawn as a failed step is.
The default build's steps have no stage name before them. The statement is
on one row, each `${…}` replaced by its value, its checksums shortened ([Checksums in the table](#checksums-in-the-table)), and
`pretty` cuts the row at the terminal's width with `…`. A stage's steps
restored from a layer are one row, `cached │ scummvm › 1 step`. A statement
worked out while planning isn't shown, nor are labels, except a warning:
it's a row where its statement is reached in the run order, saying where
the statement is written
([Warnings in the table](#warnings-in-the-table)). A step that fails is
shown as full shows it, unindented, its first row keeping its
`<stage> ›` ([Failures in the table](#failures-in-the-table)).

**full** is every statement the run order reaches, as `wrappa fmt` writes
it (comments and blank lines left out), with the top level's statements a
target reaches. Each [block](../glossary.md#block)'s
[body](../glossary.md#body) is indented as `fmt` indents it, and its `ELSE`
and `END` lines are rows of their own
([Blocks in the table](#blocks-in-the-table)). So is a definition's body,
such as a `LAUNCH`'s, though the build doesn't run it.

**debug** is full, and:

- each step's output is kept, muted, after the step succeeds
  ([A step's output](#a-steps-output));
- the notes only debug shows ([Notes in debug](#notes-in-debug));
- a checksum is never shortened;
- after `Moved to`, with a blank row before and after it, a section headed
  `Slowest steps`: the three slowest steps, each with its time in the
  gutter and its short form after it. A step's short form is its keyword
  and the first word that isn't an option, with the value of each `FOR`
  name it's under: `RUN patch (patch = "widescreen")`. An `ADD` of a URL
  is `ADD` and the URL's last path component: `ADD bass-cd-1.2.zip`.

```text
     2.2s │  Signed (ad hoc)
     0.1s │  Moved to ~/"Games/Beneath a Steel Sky.app"
          │
          │  Slowest steps
     6.0s │    ADD bass-cd-1.2.zip
     5.0s │    ADD scummvm-2026.4.0-macosx.dmg
     1.4s │    RUN patch (patch = "subtitles")
          │
──────────┴─ Built in 17.9s (9 steps ran, 0 restored from cache)
```

### The status column

| Status | For |
| --- | --- |
| `cached`, muted | A step restored from a layer, and a block whose every step was |
| A spinner and the time so far, yellow (`⠹ 12.3s`) | What's running: a step, signing, installing |
| The time it took (`1.4s`, `1m 2s`, `1h 2m`) | A step that ran, a block with a step that ran, signing and installing |
| `failed`, bold red | A step that failed |
| `cancelled`, yellow | The step running when the build was cancelled |

A statement worked out while planning has none. A block's status is on its
`END`, and its time includes keeping its layers, and restoring those found
partway through it (a stage's own layer is restored before it). A step's
time is its run alone ([Layers in the table](#layers-in-the-table)). A time
under a minute has one decimal (`0.0s` to `59.9s`); then it's minutes and
seconds (`1m 2s`), and from an hour, hours and minutes (`1h 2m`). A block
whose step failed or was cancelled has no `END` row, so no status
([Blocks in the table](#blocks-in-the-table)).

### What's muted

- **A step is muted when it's restored from a layer.**
- **Any other statement is muted** when an earlier build reached it in the
  same planned form, after the same statements worked out while planning,
  and every step before it in its chain was restored. Its chain is its
  stage, and the stages that stage is built `FROM`.
- **An `END` or `ELSE`** is muted as its block's first line is.
- **Values and labels** keep their italics when muted. A status's time is
  never muted.

So in a second build with nothing changed, every statement's row is muted, and a change mutes
nothing after the step it makes run.

### Values and labels

- **Each `${…}`'s value is beneath it** in full and debug, as JSON, after a
  `└` under its `$`: `└ "cd"`. A row's values take as few rows as fit, the
  rightmost placed first. A value that would run into the one to its right
  goes on the next row, with a `│` under its `$` on the rows between.
- **What wrappa adds is in parentheses**, capitalised, and in italic faint
  cyan: `(Not taken)`, `(Loop 1/3, patch = "subtitles")`, `(Changed: icon.icns)`.
  A value beneath its `${…}` is in the same colour.
- **A label about a statement** (`(Changed: …)`, a warning) is indented as
  the statement's continued lines are. One that stands for a body
  (`(Not taken)`, `(Loop …)`) is indented as the body is.
- **In `pretty`, a value wider than the terminal** is cut with `…`, as a
  row is ([The table's layout](#the-tables-layout)).

### Blocks in the table

- **A branch not taken** keeps its `IF`, `ELSE IF` or `ELSE` row, its body
  replaced by `(Not taken)`. An `ELSE IF`'s condition shows its values only
  when it was worked out, so not after the branch that was taken.
- **A `FOR`'s rounds** are each headed `(Loop <n>/<of>, <name> = <value>)`.
- **An `END` names its block** when it's 10 or more rows below the block's
  first row, counting every row drawn between (values, labels, output kept):
  `END (of stage game)`, `END (of IF)`, `END (of FOR patch)`,
  `END (of LAUNCH)`. A stage is named `stage` and its name, a `FOR` by its
  keyword and name, and any other block by its keyword.
- **A block whose step failed or was cancelled has no `END` row**: the
  build stops at the step, and the footer follows.
- **A definition's body** (a `LAUNCH`'s, a `SIGNAL`'s, a `REGISTER`'s, an
  `ON`'s) is drawn in full and debug under it, though the build doesn't run
  it: its rows have no status and no values beneath them.

### A step's output

A step's output, and anything else that hangs from its statement (a
download's progress, a wait, a failure's or a cancellation's note), hangs
from it on a rule two columns in, `│ <line>`, capped with `╰─`. The rule is
drawn only when something hangs from the statement. While it does, the
statement's continued lines move onto the rule:

```text
   ⠹ 0.9s │      RUN patch -d Resources/bass-cd-1.2 -p1 \
          │        │ -i ../patches/${const.patch}.diff
          │        │               └ "subtitles"
          │        │ patching file sky.dnr
          │        ╰─
```

- **While a step runs**, the last 6 lines it wrote are shown, muted, headed
  `… <n> earlier lines` when there are more.
- **When it succeeds**, its output is removed, leaving its row and its
  time. debug keeps it, muted.
- **When it fails**, its last 200 lines stay, in the default colour, headed
  `… <n> earlier lines` when there were more. The cap says what went wrong,
  in red ([Failures in the table](#failures-in-the-table)).
- **A cap's message starts with a capital letter**: `╰─ Exited with status 1`,
  `╰─ Couldn't download: …`, `╰─ Cancelled`.
- **Lines the builder dropped**, when the table fell behind a step or a
  started process writing faster than it could be drawn
  ([swift-api.md § "Building"](../swift-api.md#building)), are one line where
  they would have been, in wrappa's italic faint cyan:
  `│ (3184 lines dropped)`.

**A step's output is cleaned before it's drawn**, so each line it wrote is
one row:

- escape sequences are removed;
- a line rewritten with `\r` (a progress bar) is drawn as its last part;
- bytes that aren't UTF-8 are replaced with U+FFFD (`�`);
- tabs are expanded;
- in `pretty`, a line wider than the terminal is cut with `…`, never
  wrapped.

### Triggers in the table

A [signal](../glossary.md#signal)'s [trigger](../glossary.md#trigger) is a line
in the output of the step it happens during, in time order with the step's
output: `├ <signal> signal triggered (<field> = <value>, …)`, or
`├ <signal> signal triggered` with no data. The whole line is in wrappa's
italic faint cyan, the signal's name bold too; muted, the name is bold and
italic.

```text
   ⠹ 2.4s │    RUN --monitor-process=copying ./install-music.sh
          │      │ Installing the HD music pack
          │      ├ copying signal triggered ×52 (done = 364, total = 1024)
          │      ╰─
```

- **Triggers of one signal with no output between them are one line**,
  updated in place: `×<n>` after `triggered` counts them from the second,
  and its data is the latest trigger's.
- **They count among the last 6 lines**, and go with the output when the
  step succeeds. debug keeps them, muted.
- **A `TRIGGER` statement's trigger** is a group of its own under it, its
  `├` line capped with `╰─`, and it stays. compact doesn't show `TRIGGER`
  statements.
- **A trigger an `ON` caused** (the `TRIGGER` in its body) is drawn as any
  other, in the output of the run it happened during.
- **A trigger replayed** from a restored step's layer, or one that happens
  with no statement running, is shown in debug only.

### A started process's output

A [process](../glossary.md#process) a `START` began writes its output apart
from the running step's, which would seem to say the step wrote it. Once
the `START`'s row has finished, the process has a live group of its own
above the running step while it lives: a row with its name and its
command, `server › ./server.sh`, a spinner and its time, and its last 6
lines, its triggers among them. Its name is the one `START … AS` gives it,
or, without one, its command's first word.

When it ends (by itself, at its `STOP` or `WAIT`, or at its stage's or the
build's end), a finished
row takes its place, saying how it ended, from its `process-ended` event
([formats/events.md § "The builder's events"](../formats/events.md)):
`2m 4s │ server › ./server.sh (Stopped)`, `(Exited)`, or, `failed`,
`(Exited with status 1)` or `(Ended by SIGKILL)`. Its lines go when it ended as it should, and stay
when it didn't. debug keeps them, muted.

### Why a step ran

A step that ran says why, as a label under it, from when it starts, in full
and debug. The label is on the first step of its chain that ran, past any
that ran with nothing changed and keep no layer, such as an `ADD` from the
download cache: a step after it ran because it did.

| Label | When |
| --- | --- |
| `(Changed: icon.icns)`, `(Changed: const.scummvm-version, "2026.4.0" → "2026.5.0")`, `(Changed: its text, "RUN make" → "RUN make install")` | What it reads differs from the last build's, a row for each input that differs, named as [building/what-builds-keep.md](../building/what-builds-keep.md#layers) names it |
| `(New: no earlier build had a step here)` | No earlier build had this step after the step before it |
| `(Unchanged, but its layer was pruned)` | Nothing changed, but the layer it would restore is gone |
| `(Built FROM scummvm, which changed)` | It's the first step of its stage that ran, because the stage it's built `FROM` changed |
| `(Built FROM <folder>, which changed)` | It's the first step of its stage that ran, because the folder its stage is built `FROM` changed |
| `(Runs on every build: it writes a session store)`, `(Runs on every build: what it downloads is only known when built)` | It can never be restored |

No step says why with `--cache off`, or in a build with nothing to compare
to.

### Warnings in the table

A warning is shown under its statement, in italic yellow, ending with its
[check id](../cli.md#check-ids), linked to its section of
[check-ids.md](../check-ids.md) where the table is coloured:
`(Warning: nothing reads const.scummvm-arch [unused-declaration])`. A
warning the build comes across as it runs is shown so too, with no id, as
no check found it. In compact, which doesn't show the statement, the warning is a row
where the statement is reached in the run order, saying where it's written:
`(Warning: app.wap:20: nothing reads const.scummvm-arch [unused-declaration])`.

### Waits and downloads

While a step waits for a [lock](../glossary.md#lock), a note hangs from it
saying who holds it, from what the lock's holder recorded
([formats/events.md § "Locks"](../formats/events.md#locks)):

- **A build holds it** (`kind` `build`): `(wrappa build, pid <pid>)`, as in
  `Waiting for another build to finish downloading this (wrappa build, pid 4121)`,
  or, for a store, `Waiting for another build (wrappa build, pid 4121) to close store saves`.
- **An app holds it** (`kind` `app`): the app by its `name`, or its `app`
  id when the record has no name, then its pid:
  `Waiting for Beneath a Steel Sky (pid 3870) to close store saves`.

Once the lock is taken, the wait is said under the step in full and debug:
`(Waited 2.5s for another build's download of it)`. A wait given up says
why in the cap ([Failures in the table](#failures-in-the-table)).

While a step downloads, its progress hangs from it:
`Downloading 25.9 MB of 41.6 MB`.

### Layers in the table

While a layer is kept after a step, or restored, a note hangs from its
statement: `Keeping a layer...` under the step, `Restoring a layer...`
under the stage's row. A layer kept once a process has ended or a mount
been removed, rather than as its step ended, hangs from the row of the
statement that ended it (its `STOP`, `WAIT` or `UNMOUNT`). It's gone when done; debug keeps it as
`(Kept a layer of 1.2 GB in 9.0s)` or `(Restored a layer in 0.4s)`. A
step's time is its run alone. A block's time, on its `END`, includes its
layers'.

### Notes in debug

debug alone shows, under the step they're about:

- `(From the download cache)`, for a download the cache already had;
- `(Nothing to restore: no earlier build)`, on a stage's first step that
  ran with no reason ([Why a step ran](#why-a-step-ran)) when the cache is
  on and no step before it in its chain was restored;
- `(Downloaded 118.4 MB in 2.0s, unpacked in 3.0s)`, or
  `(Downloaded 118.4 MB)` when nothing's unpacked;
- the layers' notes ([Layers in the table](#layers-in-the-table)).

### Custom instructions and modules in the table

In full and debug, a use of a [custom instruction](../glossary.md#custom-instruction)
or a [code instruction](../glossary.md#code-instruction) is a row, with its
body's statements indented under it as a block's are, with no `END`:

- **A custom instruction's statements** are headed `(From <file>:<line>)`,
  where its `REGISTER INSTRUCTION` is written, linked to the file.
- **A code instruction's statements**, which no file holds, are headed by
  its program, unlinked: `(From handlers/verify)`.
- **A [module](../glossary.md#module)'s stage** is a `STAGE` row naming it as
  the run order does, its file linked. A [core module](../glossary.md#core-module)'s
  file is linked to its page on wrappa's website.

### Checksums in the table

A checksum is `<kind>:<hex>`, 32 or more hexadecimal digits, with no letter
or digit on either side. It's shortened to its first 8 digits and last 4:
`sha256:5614527f…4598`.

- in compact, always, except in a step that fails, drawn as full draws it;
- in full, only on a row, or in a value, that wouldn't otherwise fit the
  terminal;
- in debug, never;
- in a failure's cap, never.

### Links in the table

Wherever the table is coloured, these are links (OSC 8), which a terminal
that has them opens with a click:

- the file's name in the header, to the file;
- each place the table names, `app.wap:<line>` (a warning's in compact, a
  custom instruction's `(From <file>:<line>)`), to that line;
- the app's path, in `Moved to`.

### Colour in the table

`pretty` is coloured, except when `NO_COLOR` is set (and not empty) or
`TERM` is `dumb`. `plain` and `json` never are.

- **A statement** is coloured by its parts as a code editor colours it
  ([language-support.md § "What's highlighted"](../language-support.md#whats-highlighted)),
  and dim when muted.
- **Values, labels and notes**, what wrappa adds, are in italic faint cyan.
- **A warning** is in italic yellow, and a failure's cap in red.
- **A running step's output** is muted; a failed step's is in the default
  colour.
- **The gutter's rule** and the header's and footer's rules are muted. The
  statuses' colours are in [The status column](#the-status-column), and
  the footer's in [The header and the footer](#the-header-and-the-footer).

### ASCII

When the locale's character set isn't UTF-8, the table is drawn in ASCII:
`|` for `│`, `--` for `╰─`, `^` for `└`, `+` for `├` and the rules' corners,
`-` for `─`, `>` for `›`, `...` for `…`, `x` for `×`, and a spinner of
`|/-\`. There's no option for it. Here, in a terminal 80 columns wide:

```text
----------+- Building app.wap
          |  Target game
          |  Input  edition = "cd"
          |
   cached |  scummvm > 1 step
     3.0s |  game > ADD --checksum=sha256:53209b94...4593 --unpack "https://d...
     0.1s |  game > ADD icon.icns Resources/icon.icns
     0.1s |  game > ADD patches/subtitles.diff Resources/patches/
     1.4s |  game > RUN patch -d Resources/bass-cd-1.2 -p1 -i ../patches/subt...
     0.1s |  game > ADD patches/music-fix.diff Resources/patches/
     1.4s |  game > RUN patch -d Resources/bass-cd-1.2 -p1 -i ../patches/musi...
     0.1s |  game > ADD patches/widescreen.diff Resources/patches/
   failed |  game > RUN patch -d Resources/bass-cd-1.2 -p1 \
          |    | -i ../patches/${const.patch}.diff
          |    |               ^ "widescreen"
          |    | patching file sky.dnr
          |    | Hunk #1 FAILED at 214.
          |    | 1 out of 1 hunk FAILED -- saving rejects to file sky.dnr.rej
          |    -- Exited with status 1
          |
----------+- Failed after 7.6s (7 steps ran, 1 restored from cache, 1 failed)
```

### Failures in the table

**A failure is said where it happened, and nothing is printed after the
footer.**

- **A step that fails** is shown in full at any detail level, except in
  `plain` once it has written a line ([The table as a log](#the-table-as-a-log)):
  its rows, why it ran, and its output, capped with what went wrong, in red and never
  shortened: `╰─ Exited with status 1`,
  `╰─ Couldn't download: the connection was lost after 25.9 MB`. A failure
  that has a [check id](../cli.md#check-ids) has it after the message,
  `[<check-id>]`, linked to its section of [check-ids.md](../check-ids.md)
  where the table is coloured. Most step failures have none.
- **Signing or installing that fails** says so in its row's cap.
- **Planning's errors** are printed as `wrappa lint` prints them
  ([Check ids](../cli.md#check-ids)), and no table is drawn. Its warnings are drawn
  in the table ([Warnings in the table](#warnings-in-the-table)).
- **With `--reporter none` or `json`**, which draw no table, a failure is
  printed as `error:` and its reason, as any command's is, after the
  events, then the last lines the step wrote, if it wrote any, each after
  `  | `.
- **A failure no row holds** is a row of its own after the statements,
  `failed`, in red and never shortened, with its check id; a row for each
  problem when it's problems. It's one found after planning but before the
  first step, such as `--out` holding another app or an app with no id, or one
  on a block rather than a step, such as a link out of the app that a
  `LAYER-HINT`'s step made:
  `   failed │  The app has no id: give it one with APP --default-id, or the build's app id [no-app-id]`.

```text
   failed │  game › RUN patch -d Resources/bass-cd-1.2 -p1 \
          │    │ -i ../patches/${const.patch}.diff
          │    │               └ "widescreen"
          │    │ patching file sky.dnr
          │    │ Hunk #1 FAILED at 214.
          │    │ 1 out of 1 hunk FAILED -- saving rejects to file sky.dnr.rej
          │    ╰─ Exited with status 1
          │
──────────┴─ Failed after 7.6s (7 steps ran, 1 restored from cache, 1 failed)
```

### The table as a log

`plain` writes the rows `pretty` would, in the same order, but never
redraws one, so a CI log or a file holds the table as it was built:

- **A step's rows are written when it ends**, with its status, or at its
  first line of output, with no status, its time then on its cap:
  `1.4s │ ╰─`. A step that fails after writing a line keeps the rows
  written then, so in compact it stays one row, not drawn as full draws it.
  A block's first row is written when it's reached, its body after it.
- **A step's output and triggers are written as they arrive**, and never
  removed, so a CI log shows a step that hangs. Only a run of one signal's
  triggers is held back, and written once it ends.
- **A wait for a lock** is written once when it starts
  (`Waiting for …`), and its `(Waited …)` when it ends, at every detail
  level, compact too, as it explains a pause in a log.
- **A started process's lines** are written as they come, each after its
  name, and its finished row when it ends:
  `          │  server │ Listening on port 8123`.
- **Nothing is redrawn**: there's no spinner, and a download's progress
  isn't written.
- **No row is cut** to a width.

```text
──────────┬─ Building app.wap
          │  Target game
          │  Input  edition = "cd"
          │
   cached │  scummvm › 1 step
     3.0s │  game › ADD --checksum=sha256:53209b94…4593 --unpack "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" Resources/
     0.1s │  game › ADD icon.icns Resources/icon.icns
     0.1s │  game › ADD patches/subtitles.diff Resources/patches/
          │  game › RUN patch -d Resources/bass-cd-1.2 -p1 -i ../patches/subtitles.diff
          │    │ patching file sky.dnr
          │    │ patching file sky.cpt
     1.4s │    ╰─
     0.1s │  game › ADD patches/music-fix.diff Resources/patches/
          │  game › RUN patch -d Resources/bass-cd-1.2 -p1 -i ../patches/music-fix.diff
          │    │ patching file sky.dnr
          │    │ patching file sky.cpt
     1.4s │    ╰─
     0.1s │  game › ADD patches/widescreen.diff Resources/patches/
          │  game › RUN patch -d Resources/bass-cd-1.2 -p1 -i ../patches/widescreen.diff
          │    │ patching file sky.dnr
          │    │ patching file sky.cpt
     1.4s │    ╰─
          │
     2.2s │  Signed (ad hoc)
     0.1s │  Moved to ~/"Games/Beneath a Steel Sky.app"
          │
──────────┴─ Built in 9.9s (8 steps ran, 1 restored from cache)
```

## Stopping a build

Ctrl-C (`SIGINT`), `SIGTERM` or `SIGHUP` during `wrappa build` cancels the
build rather than ending the CLI at once, as the build's processes live in
sessions of their own and would be left running
([wrapp/processes-and-mounts.md](../wrapp/processes-and-mounts.md)). The
build is cancelled as [swift-api.md § "Building"](../swift-api.md#building)
cancels one: what it started is stopped as `STOP` does, its mounts removed,
its session stores and staging removed and its locks released, and what was
at `--out` is left as it was. The table ends with the running step's row
`cancelled`, capped `╰─ Cancelled`, then the footer
`Cancelled after <time>`, and nothing after it. The CLI exits with 128 plus
the signal's number: 130 for Ctrl-C. With `--reporter json`, the events end
with the `cancelled` outcomes of the running step, each block open around
it, and the build. With `json` or `none`, which draw no footer,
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
that isn't signed, and the build has changed what it copied in (the
[launcher](../glossary.md#launcher), `Info.plist`, the tree, the launch it recorded).

- **By default it's signed ad hoc**, with `/usr/bin/codesign`, which macOS
  has without Xcode. The app runs on the Mac that built it; another Mac's
  Gatekeeper refuses it as from an unidentified developer until the person
  allows it.
- **With `--sign <identity>`** (or the [Swift API](../swift-api.md)'s), it's signed with that
  identity and the hardened runtime, and with a secure timestamp
  (`--timestamp`, which asks Apple's server, so it needs the network), for
  an app to share. Notarising it is left to whoever shares it: until it's
  notarised, another Mac's Gatekeeper refuses it as it does one signed ad
  hoc.
- **Either way, with the entitlements the `.wap` file's `APP`s add up to**
  (`APP --entitlement`), and none it doesn't name
  ([APP](../wrapp/instructions/app.md)).
  They're the app's own programs': the app, its executable, and what's in
  its tree. A library is given none, as codesign puts entitlements in a
  program only: what a library loads with is its program's. A bundle wrappa adds itself, such as the
  [rosetta module](../modules/rosetta.md)'s helper (one whose bundle
  identifier starts `cafe.cals.wrappa.`), is signed with none, and what's
  in it too, as it's no part of what the `.wap` file asked for; with
  `--sign`, still with the hardened runtime.
- **A symlink that leads out of the app fails the build**, as signing
  would refuse it at the end (a Wine prefix's `dosdevices/z:`, pointing at
  `/`, is one). It's checked wherever a layer could be kept: after a step
  with nothing alive or in place (inside a `LAYER-HINT` too, as where
  layers are kept never changes what a build makes), and at the `STOP`, `WAIT` or `UNMOUNT`
  that ends the last of what was
  ([wrapp/processes-and-mounts.md § "Layers"](../wrapp/processes-and-mounts.md#layers)).
  So a link that's gone by then passes, as a mount's is: one a process
  makes for as long as it runs, such as a [Wine session](../glossary.md#wine-session)'s links to its
  drives, removed when Wine's server stops. One that's still there fails
  the build, naming the link and the steps since the last check. A link
  inside the app is fine.
- **Finder information and resource forks are removed first**
  (`com.apple.FinderInfo` and `com.apple.ResourceFork`, on any file or
  folder in the app), as codesign refuses them in a bundle it seals: a disk
  image `hdiutil` makes, such as a Wine prefix's, has Finder information.
- **Everything executable in it is signed, from the inside out**: each
  program and library in the tree, each executable handler copied in
  ([extensions/executable-handlers.md § "In a launch"](../extensions/executable-handlers.md#in-a-launch)),
  the app's executable (wrappa's launcher, or `APP --executable`'s), and
  then the app, which seals the tree, `launch.json` and
  `Info.plist`. A file in the tree that's already signed is signed again
  with the app's identity. The exception is an ad hoc build: there, one
  whose signature still matches its contents is left as it is when it
  already has what it would be given. That's a program signed ad hoc with
  exactly the entitlements it would be given (none, when it would be given
  none), or a library signed by anyone. Any signer will do because a
  library is given none, and an ad hoc app's programs, with no hardened runtime, load a library whoever
  signed it (Wine's, signed with wine-mac-builds' Developer ID). Signing
  rewrites a file, so it would stop sharing its blocks with the APFS
  clones of it in other apps and layers (Wine's programs and libraries,
  hundreds of megabytes in each app). A `--sign` build signs it again.
  That's read from the file's own Mach-O signature (its code directory's
  flags and its entitlements), every architecture of a universal file
  alike; one the linker alone signed counts as not signed, as it can carry
  no entitlements. Whether its signature still matches is checked with the
  Security framework, in-process: one changed since it was signed (patched
  by a `RUN` or an `EDIT`) is signed again, as macOS would refuse it. The
  app's executable and the app are always signed.
- **Signing that fails fails the build**, naming the file.
