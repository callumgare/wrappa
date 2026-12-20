# `wrappa build`'s output: a table of the run order

Status: implemented 2026-12-20 (commits b3170a48 to the M7 commits on the
`build-output` branch). Started 2026-12-19; reviewed 2026-12-20 by two
independent reviewers (design, and flaws against the spec and code), their
findings settled in [§ "Decisions"](#decisions); what was decided while
implementing is in [§ "Decided while implementing"](#decided-while-implementing).
Frozen: the spec docs, not this plan, say what wrappa does. The design was
settled in conversation, played by a simulator that stays local (never
shipped, never tested). Decision pages:
https://claude.ai/artifact/GeDieuvgsChjoYnnsL5ADM (first round) and
https://claude.ai/artifact/Wn3nyMCva4EDyjpkBmV9Ji (later rounds).

`wrappa build` prints its progress as Docker does (`#5 [game 3/7] RUN …`, then
`#5 ran 3.2s`), which says what ran but not why, nor where in the `.wap` file,
nor what a step's values were. This plan replaces it with a table of the run
order that reads like the file: a gutter of statuses, then each statement as
`fmt` writes it, its values beneath their expressions, a step's output hanging
from it, what was restored muted, and each step that ran saying why.

```text
──────────┬─ Building app.wap
          │  Target game
          │  Input  edition = "cd"
          │
   cached │  scummvm › 1 step
   cached │  game › 1 step
     0.1s │  game › ADD icon.icns Resources/icon.icns
          │  game › RUN patch -d Resources/bass-cd-1.2 -p1 -i ../patches/subtitles.diff
          │    │ patching file sky.dnr
     1.4s │    ╰─
          │
     2.2s │  Signed (ad hoc)
     0.1s │  Moved to "~/Games/Beneath a Steel Sky.app"
          │
──────────┴─ Built in 6.9s (7 steps ran, 2 restored from cache)
```

## The design (decided)

Each point is a requirement the spec states (M1) and a test checks. Detail
levels are `compact` (the default), `full` and `debug`.

### Layout

1. **Append-only, in the run order.** The same rows whether redrawn in a
   terminal (`pretty`) or written to a log (`plain`, which never redraws). Only
   the rows of what's running are redrawn; a row once finished never changes.
   `plain` writes a step's output and trigger lines as they arrive and never
   removes them, so a CI log shows a step that hangs; it holds back only a
   run of one signal's triggers, written once it ends (18b), and never cuts
   a line to a width.
2. **A table with a gutter**: a status column 9 wide, right-aligned, then a
   muted `│` rule, two spaces, then the statement.
3. **Header**: `──────────┬─ Building app.wap` (the file's name bold, a link),
   then `Target <stage>` and one `Input <name> = <value>` row each given
   (labels muted; from `build-started`'s `target` and `inputs`, those given,
   not defaults), then a blank `│` row.
4. **After the last statement**: a blank `│` row, then signing as a row
   (`Signing (ad hoc)...` while it runs, then `Signed (ad hoc)` with its time;
   `Signing (<identity>)` with `--sign`), then installing
   (`Moving to "<path>"...`, then `Moved to "<path>"`), both in the default
   colour. When the move copies onto another volume, the live row says so,
   `Moving to "<path>" (copying to another volume)...`, and `Moved to`'s
   time includes the copy (D8). A path with a space is quoted after a leading `~/`, so it pastes
   into a shell: `Moved to ~/"Games/Beneath a Steel Sky.app"` (D7).
5. **Debug only: a stats section** before the footer, headed `Slowest steps`,
   each step's time in the gutter and its short form after
   (`RUN patch (patch = "widescreen")`, binding a loop's name).
6. **Footer**: a blank row, then `──────────┴─ Built in 6.9s` (bold) and muted
   `(7 steps ran, 2 restored from cache)`; `Failed after …` (bold red, `…, 1
   failed`); `Cancelled after …` (bold yellow). No `error:` line follows a
   failure shown in a row, nor a cancelled build (D4). A failure that's no
   row's: planning's problems are printed as `lint` prints them, before any
   table; with `none` or `json`, `error: …` as today (D5). A signing or
   install failure is in its row's cap.

### Detail levels (`-v`, `-vv`)

The default is compact; `-v` (`--verbose`) gives full, `-vv` debug. `json`
and `none` ignore them.

7. **compact**: one row a step, `<stage> › <statement>`, values substituted,
   checksums shortened, cut at the terminal's width with `…`. A stage's steps
   restored from a layer are one row, `cached │ scummvm › 1 step`. Statements
   worked out while planning aren't shown, but their warnings are, with where
   they're written.
8. **full**: every statement the run order reaches, as `wrappa fmt` writes it
   (comments and blank lines left out), block bodies indented as `fmt`
   indents them, a block's `ELSE` and `END` lines included.
9. **debug**: `full`, with each step's output kept after it ends (muted), the
   debug-only notes, and the stats.

### The status column

10. `cached` (muted) for a step restored from a layer; a spinner and its time
    so far while running (`⠹ 12.3s`, yellow); its time when done (`1.4s`,
    `1m 2s`); `failed` (bold red); `cancelled` (yellow). Blank for a
    statement worked out while planning. A block's time is on its `END`.

### What's muted

11. **A step is muted when it's restored from a layer.** Any other statement
    is muted when an earlier build reached it in the same planned form, after
    the same statements worked out while planning, and every step before it
    in its chain (its stage, and the stages it's built `FROM`) was restored.
    An `END` or `ELSE` is muted as its block's first line is. Labels and
    values keep their italics when muted. A status's time is never muted.

### Values and labels

12. **Each `${…}`'s value beneath it**, `└ "value"` under the `$`, in as few
    rows as fit, the rightmost placed first, deferred ones joined by `│`
    (the power-assert and miette rule). ASCII: `^ "value"`.
13. **Out-of-band text** (values, labels, notes) is italic faint cyan
    (`3;2;36`). Labels are in parentheses and capitalised: `(Not taken)`,
    `(Loop 1/3, patch = "subtitles")`, `END (of stage game)`.
14. **`END (of …)`** names its block (`of stage game`, `of IF`, `of FOR
    patch`, `of LAUNCH`) only when it's 10 or more rows below its block's
    first line.
15. **A branch not taken** keeps its `IF`/`ELSE IF`/`ELSE` line, its body
    replaced by `(Not taken)`. An `ELSE IF`'s condition shows its values only
    when it was worked out.
16. **A `FOR`'s rounds** are each headed `(Loop <n>/<of>, <name> = <value>)`.

### A step's output and notes

17. **Output hangs from its statement** on a rule two columns in (`│ line`),
    capped with `╰─` (ASCII `--`). While something hangs, the statement's
    continuation lines move onto the rule. The rule is drawn only when
    something hangs (output, a download, a wait, a failure's or a
    cancellation's note).
18. **While running**, the last 6 lines, headed `… N earlier lines` when there
    are more. **On success** the output is removed (kept, muted, in debug).
    **On failure** its last 200 lines stay (headed `… N earlier lines`
    when there were more), in the default colour, and the cap says what went
    wrong in red, never shortened (`╰─ Exited with status 1`, `╰─ Couldn't
    download: the connection was lost after 25.9 MB`), its check id after it
    when it has one (most step failures don't), linked to its section of
    check-ids.md where colour is on (D3).
18a. **A step's own output is cleaned before it's drawn**, so the redraw's
    count of lines holds: escape sequences removed, a line rewritten with
    `\r` drawn as its last part, bytes that aren't UTF-8 replaced (U+FFFD),
    tabs expanded, and in `pretty` a line wider than the terminal cut with
    `…`, never wrapped.
18b. **Triggers** (D15) are lines in the output group of the step they
    happen during, in time order with its output: `├ <signal> signal
    triggered (<field> = <value>, …)` (ASCII `+`; with no data, just
    `├ <signal> signal triggered`). The whole line is in wrappa's colour,
    the signal's name bold too; muted, the name is bold and italic.
    Triggers of one signal with no output between them are one line,
    updated in place, counting them from the second, `×312` after
    `triggered` (ASCII `x312`), its data the latest trigger's. `plain`,
    which can't update a line, writes a run once it ends. They count toward
    the last 6 lines, and go with the output on success (kept, muted, in
    debug). A `TRIGGER` statement's is a group of its own under it, its
    `├` line capped with `╰─`, and stays; compact doesn't show `TRIGGER`
    statements. A trigger an `ON` caused (its `TRIGGER`) is drawn as any
    other, in the group of the run it happened during. A replayed trigger (a
    restored step's), or one with no statement running, is shown in debug
    only. The simulator shows them with `--triggers`.
18c. **A started process's output** (a `START`'s, after its row has
    finished; D23) is never in the running step's group, which would seem
    to say the step wrote it. While the process lives it has a live group
    of its own above the running step, `server › ./server.sh` with a
    spinner and its time, and its last 6 lines (its triggers too). When it
    ends (`STOP`, `WAIT`, or the build's end) a finished row takes its
    place, `2m 4s │ server › ./server.sh (Stopped)` (or `(Exited with status
    1)`, `failed`); its lines go when it ended well, stay when it didn't,
    and are kept, muted, in debug. `plain` writes its lines as they come,
    each prefixed `server │`, and the finished row when it ends.
19. **Why a step ran**, as a label under the step whose change makes its
    chain run, shown while it runs too:
    - `(Changed: icon.icns)`, `(Changed: const.x, "a" → "b")`, `(Changed: its
      --checksum, …)`: the inputs that differ, named as a miss is explained
      today ([layers.md § "Build layers"](../building/layers.md));
    - `(New: no earlier build had a step here)`;
    - `(Unchanged, but its layer was pruned)`;
    - `(Built FROM scummvm, which changed)`, on a stage's first step that ran
      because its parent did;
    - `(Runs on every build: it writes a session store)`, `(Runs on every
      build: what it downloads is only known when built)`.
20. **Warnings** in italic yellow, `(Warning: …)`, under their statement.
21. **A wait for a lock** (another build's download, or a store another
    holds): live, `Waiting for another build to finish downloading this
    (wrappa build, pid 4121)` or `Waiting for Beneath a Steel Sky (pid 3870)
    to close store saves`, then `(Waited 2.5s …)`; one given up says why in
    the cap. **A download's progress** live: `Downloading 25.9 MB of 41.6 MB`.
22. (Moved into 23, D6.)
22b. **Layers**: while one is kept or restored, a live note hangs from its
    statement (`Keeping a layer...`, `Restoring a layer...`; restoring under
    the stage's row), gone when done; in debug kept as `(Kept a layer of 1.2
    GB in 9.0s)` or `(Restored a layer in 0.4s)`. A step's time is its run
    alone; a block's on its `END` includes its layers' (E14).
23. **Debug only**: `(From the download cache)`, `(Nothing to restore: no earlier build)`, `(Downloaded
    118.4 MB in 2.0s, unpacked in 3.0s)`, or `(Downloaded 118.4 MB)` when
    nothing's unpacked.

### Text

24. **Checksums** (`<kind>:<hex of 32 or more>`, no letter or digit either
    side) are shortened to `sha256:5614527f…4598`: always in compact; in full
    only on a row or value that wouldn't otherwise fit; never in debug; never
    in a failure's cap.
25. **Links** (OSC 8) on the file's name, each `app.wap:<line>`, and the
    app's path, wherever colour is on.
25b. **A custom instruction's use, or a code instruction's,** in full: its body's statements indented
    under it like a block's (no `END`), headed `(From <file>:<line>)`, linked;
    a module's stage as `STAGE <name as the run order names it>`, its file
    linked (D13). A code instruction's statements, which no file holds, are
    headed `(From handlers/verify)`, unlinked. A core module's file is linked
    to its page on the website.
26. **ASCII** box characters (`|`, `--`, `^`) when the locale isn't UTF-8;
    not an option.

## How it's built

### The events, reworked

The CLI prints only what the builder's events say, so a caller of the Swift
API, and a `json` reader, can draw the same table (D14). **Planning sends
the plan once; the build's events say what happened to each part of it.**
wrappa is unreleased, so both formats change in place and keep their names,
`wrappa-events/1` and `wrappa-plan/1`. `wrappa-events/1` gets a JSON Schema,
as the plan has one, and the builder's events are tested against it.

| Event | When | Carries |
| --- | --- | --- |
| `build-started` | first, before planning | `format`, `wrappa` (`version`, `revision`), `file`, `target`, `inputs` (those given), `out` |
| `build-planned` | planning done | `plan`: the plan's JSON, as `wrappa plan --format json` prints it |
| `statement-reached` | the build reaches a run | `run`, `ends` (whether a `statement-ended` follows), `unchanged`, `cache-miss-reason` (a step that runs), `handled-by` (those known before it runs) |
| `statement-ended` | a run that runs something (a step, a `MOUNT`) or has a body with events (`STAGE`, `IF`, `FOR`, `LAYER-HINT`, a custom or code instruction's use) is done; a block's after its body | `run`, `outcome` (`ran`, `restored`, `failed`, `cancelled`), `duration`, `handled-by` (those chosen only as it ran), `error` |
| `layer-restoring-`, `layer-keeping-` `started`/`finished` | a layer is restored, or kept after a step or at a block's end | `run`; on a finish, `outcome`, `duration`, `error`, and `size` when the layer store knows it without walking the tree |
| `output`, `output-dropped` | a run or a started process writes | `run`, `process` (a started one's `AS` name), `stream`, `line` / `count` |
| `warning` | one the build comes across (the plan's are in the plan) | `run` or `statement`, `at`, `check`, `message` |
| `signal-triggered` | a signal is triggered | `run` (the `TRIGGER`'s; for a watcher's, the run whose process it watches, else the step running, or `null`), `signal`, `data`, `by` (`{"trigger"}`, `{"on", "trigger"}` or `{"watcher"}`: statement ids), `replayed` |
| `download-started`, `-progress`, `-finished` | a step downloads | `run`, `url`; `received`, `total`; `outcome`, `size`, `duration`, `from-cache`, `unpacked`, `error` |
| `lock-waiting`, then `lock-taken` or `lock-given-up` | a lock another holds: a store's, or a download another build is making | `run`, `lock` (`kind`: `store` or `download`), `holder` (`program`, `pid`); `reason` (`timed-out`, `cancelled`) |
| `signing-`, `installing-` `started`/`finished` | after the last step; installing is the move beside the destination (a copy across volumes) and the rename into place (D8) | `identity`; `path`, `copies`, `replaced`; `outcome`, `duration`, `error` on a finish |
| `build-finished` | last; at once if planning fails | `outcome`, `duration`, `steps` (`ran`, `restored`, `failed`), `error` |

- **Every `*-started` has its `*-finished`**, whatever happens: its
  `outcome` is `succeeded`, `failed` (with `error`) or `cancelled`. A
  wait for a lock ends `lock-taken` or `lock-given-up`. So a live note is
  always cleared.
- **An `error`** is `{"code", "check", "message"}`, with where it happened
  when it happened somewhere (`run`, `statement`, `at`, so a JSON reader
  needs no plan to say where), and what `WrappaError` knows: `problems`
  (planning's, each `{"check", "severity", "at", "message"}`, so they print
  as `lint` prints them), `failures` (a download's, each URL), `exit-code`,
  `last-lines`, `lock`.
- **A block's `outcome`**: `ran` when any step in it ran, `restored` when
  every step in it was restored, `failed` or `cancelled` when one was; a
  block with no step in it (an `IF` with no branch taken, an empty `FOR`)
  has `ends: false`.

**The plan** (`wrappa-plan/1`, docs/building/planning.md) splits what's
written from what's run:

- **`statements`**: every statement the build uses, once, as the files'
  tree: `{"id", "instruction", "content", "bodies"?, "registers"?,
  "origin"?}`.
  - `instruction` is wrappa's own by keyword (`"RUN"`), or a registered one
    as `{"keyword", "registered-by": <the REGISTER's id>}`. `registers` is
    on a `REGISTER INSTRUCTION`: `keyword`, `context`, `signature`, and
    `handler` for a code instruction's program.
  - `content` is in chunks: one for a statement that isn't a block; for a
    block, one for its first line and one each for `ELSE IF`, `ELSE` and
    `END`. A chunk is `{"text", "at", "display", "spans"?}`: `text` the
    literal text (comments and continuation lines kept), `at` its place
    (`{"file", "line", "column"}`, docs/wrapp/syntax.md § "Places in a
    file"), `display` `fmt`'s layout of it with comments removed (what the
    table shows, so no reader needs a formatter or signatures), and `spans`
    where values go in `display`: `{"start", "end", "kind"}`, offsets in
    Unicode scalars, `end` exclusive, `kind` `expression` (a `${…}`) or
    `path`, possibly nested.
  - `bodies` lines up with `content`: for each chunk, the ids of the
    statements in the body after it, `null` where none follows. Every body
    is there, run or not (a branch not taken, a `LAUNCH`'s, an `ON`'s, a
    `REGISTER`'s).
  - **A statement no file holds** (a code instruction's: its handler answers
    with it while the build is planned) has `origin`, `{"use": <the use's
    id>, "handler"}`, in place of `at`.
- **`run-order`**: each run of a statement the build reaches, in run order,
  one flat list: `{"run", "statement", "in"?, "round"?, "stage"?,
  "branch-taken"?, "rounds"?, "values"?, "result"?}`. `run` is an id
  numbered in run order; `stage` is on a `STAGE`'s run (its name in the
  run order).
  - **Nesting is by `in` alone**: the run of the block it's in (a stage, the
    taken `IF` branch, a `FOR`, a custom or code instruction's use), absent
    at the top level; `round` the index of the `FOR` round. A stage another
    needs partway through (`ADD stage://builder/…`) runs `in` the step that
    needs it. A reader never infers nesting from order.
  - `values`: one for each of the statement's spans, in order. `branch-taken`
    is on an `IF`'s run: the index in `content` of the taken branch's chunk,
    `null` when none is; a span in a chunk after it wasn't worked out, and
    its value is `null`. `rounds` is on a `FOR`'s run: its rounds' values.
  - Ids are per run, not per statement: a statement in a `FOR`'s body runs
    once a round, with values of its own.
  - **What's in it**: with a target, the top level's statements that have
    an effect (declarations, records) and the target's stages; the
    top-level steps a target skips aren't. Without one, the top level is the
    default build's stage. An `ON` is reached (it starts listening) but its
    body has no runs: what it does is trigger signals, which
    `signal-triggered` reports with `by`. Downloads made while planning (a
    module, a handler, an archive read to match its unpacker) are no run's;
    the plan keeps its own record of them, as today.
  - `build-end` holds the end steps' runs likewise. `launch` (its nodes keep
    their form, which the launcher reads), `app`, `stores`, `signals` (each
    trigger keeps its `at`), `space` (an unknown's `run` in place of
    `number`, `position`, `of` and `at`) and `warnings` are as today.
- **Removed from the build's statements**: `written`, `planned`, `when`,
  `decided`, `number`, `position`, `of`, `at`, `via`, `options`,
  `arguments`, `body` (the old node form), and the old `top-level` and
  `stages`. A trigger's `after-step` becomes the `run` of the step it's
  after. Inside the builder, layer keys keep the structured node they hold
  today, and the Swift `Plan` keeps its shape (M4a changes only the JSON).

**The build's events** carry what only the build knows, by `run`:

- A reader draws a row when the build reaches a run, looking it and its
  statement up in the plan; rows come in run order, live.
- **Nesting is the plan's** (each run's `in`), and a block's end and time
  are its `statement-ended`. A restored step has `statement-ended` too,
  outcome `restored`, duration 0.
- **Every run is in the plan.** An unpacker chosen while building is part
  of its step, as now. A deeper restore (`restoreDeeper`) is reported on the
  run it restores to, and `statement-reached` follows the key worked out
  when built. A signal's `PARAM`s are known when the step that arms it
  runs; when that step is restored, M4b settles how they're known (the
  leaning: replayed from its layer, as its triggers are).

### Examples of every event

One build of a version of `examples/beneath-a-steel-sky/app.wap`, with a fonts module, a code instruction (`VERIFY`), signals and an `ON` added to show them, target `game`, only its icon changed since the last, unless an example says otherwise. The files:

`app.wap`:

```wrapp
 1  INPUT edition --default=cd   # "cd" or "floppy"
 2  INPUT patches --kind=list --default=["subtitles", "music-fix", "widescreen"]
 3  APP --name="Beneath a Steel Sky" --default-id=com.example.beneath-a-steel-sky
 4  STORE saves --key=com.example.beneath-a-steel-sky.saves
 5  SIGNAL patched
 6    ON MANUAL TRIGGER
 7    FIELD patch --kind=text
 8  END
 9  SIGNAL announced
10    ON MANUAL TRIGGER
11    FIELD patch --kind=text
12  END
13  LAUNCH
14    RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 \
15        --savepath=${store.saves} --auto-detect
16  END
17  USE modules/fonts.wap
18  REGISTER INSTRUCTION verify handlers/verify
19  
20  STAGE scummvm
21    CONST scummvm-version = "2026.4.0"
22    CONST scummvm-checksum = "sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598"
23    ADD --checksum=${const.scummvm-checksum} \
24        --unpack=ScummVM.app \
25        https://downloads.scummvm.org/frs/scummvm/${const.scummvm-version}/scummvm-${const.scummvm-version}-macosx.dmg \
26        Resources/ScummVM.app
27  END
28  
29  STAGE game FROM scummvm
30    ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \
31        --unpack \
32        "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip" \
33        Resources/
34    IF ${input.edition} == "floppy"
35      ADD icon-floppy.icns Resources/icon.icns
36    ELSE IF ${input.edition} == "cd"
37      ADD icon.icns Resources/icon.icns
38    ELSE
39      ADD icon-other.icns Resources/icon.icns
40    END
41    ON SIGNAL patched
42      TRIGGER announced --patch=${signal.patched.patch}
43    END
44    FOR patch IN ${input.patches}
45      ADD patches/${const.patch}.diff Resources/patches/
46      RUN patch -d Resources/bass-cd-1.2 -p1 \
47          -i ../patches/${const.patch}.diff
48      TRIGGER patched --patch=${const.patch}
49    END
50    FONTS::INSTALL-FONTS fonts/
51    VERIFY Resources/bass-cd-1.2
52  END
```

`modules/fonts.wap`:

```wrapp
 1  # Fonts for the game.
 2  
 3  REGISTER INSTRUCTION install-fonts
 4    PARAM source --kind=host-relative-path
 5    ADD ${param.source} Resources/fonts/
 6    RUN fc-cache Resources/fonts
 7  END
```

(Line numbers added here; they aren't in the files.)

#### `build-started`

The first event, before planning, so a plan that fails is reported too. `inputs` are those given (`--input`), not defaults. Every event has `build` and `time`; they're left out of the rest.

```json
{
  "kind": "build-started",
  "build": "6f1c2e0a-8d4b-4c1e-9a7f-2b3c4d5e6f70",
  "time": "2026-12-19T10:42:00.000+11:00",
  "format": "wrappa-events/1",
  "wrappa": {"version": "0.4.0", "revision": "3f9ac21e"},
  "file": "app.wap",
  "target": "game",
  "inputs": {"edition": "cd"},
  "out": "/Users/you/Games/Beneath a Steel Sky.app"
}
```

#### `build-planned`: the plan

The plan's JSON, as `wrappa plan --format json` prints it (`…` marks parts as today).

- **`statements`** is every statement the build uses, once each, as the files' own tree. `content` is the literal text in chunks (a block's first line, each `ELSE IF`, `ELSE` and `END`), each with its place (`at`) and its `display` text: `fmt`'s layout, comments removed. A chunk's `spans` are where values go in its `display`, offsets in Unicode scalars, `end` exclusive. `bodies` gives, for each chunk, the ids of the statements in the body after it (`null` where none follows), bodies never run included (statements 24 and 26, branches not taken; the `ON`'s 28; the `LAUNCH`'s 11; the `REGISTER`'s).
- **Statement 37** is no file's: `VERIFY`'s handler answered with it while the build was planned. It has `origin` in place of `at`.
- **`run-order`** is each run of a statement, in the order the build reaches them, one flat list: `in` is the run of the block it's in, `round` the index of the `FOR` round. A run's `values` are one for each of its statement's spans, in order: `null` is a value, except for a span in a chunk after `branch-taken`, which wasn't worked out.
- The `ON` is reached (run 19) but its body never runs as runs of its own: what it does is trigger signals, which `signal-triggered` reports.

```json
{
  "kind": "build-planned",
  "plan": {
    "format": "wrappa-plan/1",
    "target": "game",
    "inputs": {"edition": "cd", "patches": ["subtitles", "music-fix", "widescreen"]},
    "app": {"id": "com.example.beneath-a-steel-sky", "name": "Beneath a Steel Sky", "…": "as today"},
    "statements": [
      {
        "id": 1,
        "instruction": "INPUT",
        "content": [
          {
            "text": "INPUT edition --default=cd   # \"cd\" or \"floppy\"",
            "at": {"file": "app.wap", "line": 1, "column": 1},
            "display": "INPUT edition --default=cd"
          }
        ]
      },
      {
        "id": 2,
        "instruction": "INPUT",
        "content": [
          {
            "text": "INPUT patches --kind=list --default=[\"subtitles\", \"music-fix\", \"widescreen\"]",
            "at": {"file": "app.wap", "line": 2, "column": 1},
            "display": "INPUT patches --kind=list --default=[\"subtitles\", \"music-fix\", \"widescreen\"]"
          }
        ]
      },
      {
        "id": 3,
        "instruction": "APP",
        "content": [
          {
            "text": "APP --name=\"Beneath a Steel Sky\" --default-id=com.example.beneath-a-steel-sky",
            "at": {"file": "app.wap", "line": 3, "column": 1},
            "display": "APP --name=\"Beneath a Steel Sky\" --default-id=com.example.beneath-a-steel-sky"
          }
        ]
      },
      {
        "id": 4,
        "instruction": "STORE",
        "content": [
          {
            "text": "STORE saves --key=com.example.beneath-a-steel-sky.saves",
            "at": {"file": "app.wap", "line": 4, "column": 1},
            "display": "STORE saves --key=com.example.beneath-a-steel-sky.saves"
          }
        ]
      },
      {
        "id": 5,
        "instruction": "ON",
        "content": [
          {
            "text": "ON MANUAL TRIGGER",
            "at": {"file": "app.wap", "line": 6, "column": 3},
            "display": "ON MANUAL TRIGGER"
          }
        ]
      },
      {
        "id": 6,
        "instruction": "FIELD",
        "content": [
          {
            "text": "FIELD patch --kind=text",
            "at": {"file": "app.wap", "line": 7, "column": 3},
            "display": "FIELD patch --kind=text"
          }
        ]
      },
      {
        "id": 7,
        "instruction": "SIGNAL",
        "content": [
          {
            "text": "SIGNAL patched",
            "at": {"file": "app.wap", "line": 5, "column": 1},
            "display": "SIGNAL patched"
          },
          {"text": "END", "at": {"file": "app.wap", "line": 8, "column": 1}, "display": "END"}
        ],
        "bodies": [[5, 6], null]
      },
      {
        "id": 8,
        "instruction": "ON",
        "content": [
          {
            "text": "ON MANUAL TRIGGER",
            "at": {"file": "app.wap", "line": 10, "column": 3},
            "display": "ON MANUAL TRIGGER"
          }
        ]
      },
      {
        "id": 9,
        "instruction": "FIELD",
        "content": [
          {
            "text": "FIELD patch --kind=text",
            "at": {"file": "app.wap", "line": 11, "column": 3},
            "display": "FIELD patch --kind=text"
          }
        ]
      },
      {
        "id": 10,
        "instruction": "SIGNAL",
        "content": [
          {
            "text": "SIGNAL announced",
            "at": {"file": "app.wap", "line": 9, "column": 1},
            "display": "SIGNAL announced"
          },
          {"text": "END", "at": {"file": "app.wap", "line": 12, "column": 1}, "display": "END"}
        ],
        "bodies": [[8, 9], null]
      },
      {
        "id": 11,
        "instruction": "RUN",
        "content": [
          {
            "text": "RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 \\\n      --savepath=${store.saves} --auto-detect",
            "at": {"file": "app.wap", "line": 14, "column": 3},
            "display": "RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 \\\n    --savepath=${store.saves} --auto-detect",
            "spans": [{"start": 95, "end": 109, "kind": "expression"}]
          }
        ]
      },
      {
        "id": 12,
        "instruction": "LAUNCH",
        "content": [
          {
            "text": "LAUNCH",
            "at": {"file": "app.wap", "line": 13, "column": 1},
            "display": "LAUNCH"
          },
          {"text": "END", "at": {"file": "app.wap", "line": 16, "column": 1}, "display": "END"}
        ],
        "bodies": [[11], null]
      },
      {
        "id": 13,
        "instruction": "USE",
        "content": [
          {
            "text": "USE modules/fonts.wap",
            "at": {"file": "app.wap", "line": 17, "column": 1},
            "display": "USE modules/fonts.wap",
            "spans": [{"start": 4, "end": 21, "kind": "path"}]
          }
        ]
      },
      {
        "id": 14,
        "instruction": "PARAM",
        "content": [
          {
            "text": "PARAM source --kind=host-relative-path",
            "at": {"file": "modules/fonts.wap", "line": 4, "column": 3},
            "display": "PARAM source --kind=host-relative-path"
          }
        ]
      },
      {
        "id": 15,
        "instruction": "ADD",
        "content": [
          {
            "text": "ADD ${param.source} Resources/fonts/",
            "at": {"file": "modules/fonts.wap", "line": 5, "column": 3},
            "display": "ADD ${param.source} Resources/fonts/",
            "spans": [
              {"start": 4, "end": 19, "kind": "expression"},
              {"start": 20, "end": 36, "kind": "path"}
            ]
          }
        ]
      },
      {
        "id": 16,
        "instruction": "RUN",
        "content": [
          {
            "text": "RUN fc-cache Resources/fonts",
            "at": {"file": "modules/fonts.wap", "line": 6, "column": 3},
            "display": "RUN fc-cache Resources/fonts"
          }
        ]
      },
      {
        "id": 17,
        "instruction": "REGISTER",
        "content": [
          {
            "text": "REGISTER INSTRUCTION install-fonts",
            "at": {"file": "modules/fonts.wap", "line": 3, "column": 1},
            "display": "REGISTER INSTRUCTION install-fonts"
          },
          {
            "text": "END",
            "at": {"file": "modules/fonts.wap", "line": 7, "column": 1},
            "display": "END"
          }
        ],
        "bodies": [[14, 15, 16], null],
        "registers": {
          "keyword": "FONTS::INSTALL-FONTS",
          "context": "stage",
          "signature": {
            "arguments": [{"name": "source", "schema": {"type": "string", "format": "host-relative-path"}}],
            "options": [],
            "block": false
          }
        }
      },
      {
        "id": 18,
        "instruction": "REGISTER",
        "content": [
          {
            "text": "REGISTER INSTRUCTION verify handlers/verify",
            "at": {"file": "app.wap", "line": 18, "column": 1},
            "display": "REGISTER INSTRUCTION verify handlers/verify",
            "spans": [{"start": 28, "end": 43, "kind": "path"}]
          }
        ],
        "registers": {
          "keyword": "VERIFY",
          "context": "stage",
          "handler": "handlers/verify",
          "signature": {
            "arguments": [{"name": "folder", "schema": {"type": "string"}}],
            "options": [],
            "block": false
          }
        }
      },
      {
        "id": 19,
        "instruction": "CONST",
        "content": [
          {
            "text": "CONST scummvm-version = \"2026.4.0\"",
            "at": {"file": "app.wap", "line": 21, "column": 3},
            "display": "CONST scummvm-version = \"2026.4.0\""
          }
        ]
      },
      {
        "id": 20,
        "instruction": "CONST",
        "content": [
          {
            "text": "CONST scummvm-checksum = \"sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598\"",
            "at": {"file": "app.wap", "line": 22, "column": 3},
            "display": "CONST scummvm-checksum = \"sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598\""
          }
        ]
      },
      {
        "id": 21,
        "instruction": "ADD",
        "content": [
          {
            "text": "ADD --checksum=${const.scummvm-checksum} \\\n      --unpack=ScummVM.app \\\n      https://downloads.scummvm.org/frs/scummvm/${const.scummvm-version}/scummvm-${const.scummvm-version}-macosx.dmg \\\n      Resources/ScummVM.app",
            "at": {"file": "app.wap", "line": 23, "column": 3},
            "display": "ADD --checksum=${const.scummvm-checksum} \\\n    --unpack=ScummVM.app \\\n    https://downloads.scummvm.org/frs/scummvm/${const.scummvm-version}/scummvm-${const.scummvm-version}-macosx.dmg \\\n    Resources/ScummVM.app",
            "spans": [
              {"start": 15, "end": 40, "kind": "expression"},
              {"start": 74, "end": 184, "kind": "path"},
              {"start": 116, "end": 140, "kind": "expression"},
              {"start": 149, "end": 173, "kind": "expression"},
              {"start": 191, "end": 212, "kind": "path"}
            ]
          }
        ]
      },
      {
        "id": 22,
        "instruction": "STAGE",
        "content": [
          {
            "text": "STAGE scummvm",
            "at": {"file": "app.wap", "line": 20, "column": 1},
            "display": "STAGE scummvm"
          },
          {"text": "END", "at": {"file": "app.wap", "line": 27, "column": 1}, "display": "END"}
        ],
        "bodies": [[19, 20, 21], null]
      },
      {
        "id": 23,
        "instruction": "ADD",
        "content": [
          {
            "text": "ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \\\n      --unpack \\\n      \"https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip\" \\\n      Resources/",
            "at": {"file": "app.wap", "line": 30, "column": 3},
            "display": "ADD --checksum=sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593 \\\n    --unpack \\\n    \"https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip\" \\\n    Resources/",
            "spans": [{"start": 108, "end": 192, "kind": "path"}, {"start": 199, "end": 209, "kind": "path"}]
          }
        ]
      },
      {
        "id": 24,
        "instruction": "ADD",
        "content": [
          {
            "text": "ADD icon-floppy.icns Resources/icon.icns",
            "at": {"file": "app.wap", "line": 35, "column": 5},
            "display": "ADD icon-floppy.icns Resources/icon.icns",
            "spans": [{"start": 4, "end": 20, "kind": "path"}, {"start": 21, "end": 40, "kind": "path"}]
          }
        ]
      },
      {
        "id": 25,
        "instruction": "ADD",
        "content": [
          {
            "text": "ADD icon.icns Resources/icon.icns",
            "at": {"file": "app.wap", "line": 37, "column": 5},
            "display": "ADD icon.icns Resources/icon.icns",
            "spans": [{"start": 4, "end": 13, "kind": "path"}, {"start": 14, "end": 33, "kind": "path"}]
          }
        ]
      },
      {
        "id": 26,
        "instruction": "ADD",
        "content": [
          {
            "text": "ADD icon-other.icns Resources/icon.icns",
            "at": {"file": "app.wap", "line": 39, "column": 5},
            "display": "ADD icon-other.icns Resources/icon.icns",
            "spans": [{"start": 4, "end": 19, "kind": "path"}, {"start": 20, "end": 39, "kind": "path"}]
          }
        ]
      },
      {
        "id": 27,
        "instruction": "IF",
        "content": [
          {
            "text": "IF ${input.edition} == \"floppy\"",
            "at": {"file": "app.wap", "line": 34, "column": 3},
            "display": "IF ${input.edition} == \"floppy\"",
            "spans": [{"start": 3, "end": 19, "kind": "expression"}]
          },
          {
            "text": "ELSE IF ${input.edition} == \"cd\"",
            "at": {"file": "app.wap", "line": 36, "column": 3},
            "display": "ELSE IF ${input.edition} == \"cd\"",
            "spans": [{"start": 8, "end": 24, "kind": "expression"}]
          },
          {"text": "ELSE", "at": {"file": "app.wap", "line": 38, "column": 3}, "display": "ELSE"},
          {"text": "END", "at": {"file": "app.wap", "line": 40, "column": 3}, "display": "END"}
        ],
        "bodies": [[24], [25], [26], null]
      },
      {
        "id": 28,
        "instruction": "TRIGGER",
        "content": [
          {
            "text": "TRIGGER announced --patch=${signal.patched.patch}",
            "at": {"file": "app.wap", "line": 42, "column": 5},
            "display": "TRIGGER announced --patch=${signal.patched.patch}",
            "spans": [{"start": 26, "end": 49, "kind": "expression"}]
          }
        ]
      },
      {
        "id": 29,
        "instruction": "ON",
        "content": [
          {
            "text": "ON SIGNAL patched",
            "at": {"file": "app.wap", "line": 41, "column": 3},
            "display": "ON SIGNAL patched"
          },
          {"text": "END", "at": {"file": "app.wap", "line": 43, "column": 3}, "display": "END"}
        ],
        "bodies": [[28], null]
      },
      {
        "id": 30,
        "instruction": "ADD",
        "content": [
          {
            "text": "ADD patches/${const.patch}.diff Resources/patches/",
            "at": {"file": "app.wap", "line": 45, "column": 5},
            "display": "ADD patches/${const.patch}.diff Resources/patches/",
            "spans": [
              {"start": 4, "end": 31, "kind": "path"},
              {"start": 12, "end": 26, "kind": "expression"},
              {"start": 32, "end": 50, "kind": "path"}
            ]
          }
        ]
      },
      {
        "id": 31,
        "instruction": "RUN",
        "content": [
          {
            "text": "RUN patch -d Resources/bass-cd-1.2 -p1 \\\n        -i ../patches/${const.patch}.diff",
            "at": {"file": "app.wap", "line": 46, "column": 5},
            "display": "RUN patch -d Resources/bass-cd-1.2 -p1 \\\n    -i ../patches/${const.patch}.diff",
            "spans": [{"start": 59, "end": 73, "kind": "expression"}]
          }
        ]
      },
      {
        "id": 32,
        "instruction": "TRIGGER",
        "content": [
          {
            "text": "TRIGGER patched --patch=${const.patch}",
            "at": {"file": "app.wap", "line": 48, "column": 5},
            "display": "TRIGGER patched --patch=${const.patch}",
            "spans": [{"start": 24, "end": 38, "kind": "expression"}]
          }
        ]
      },
      {
        "id": 33,
        "instruction": "FOR",
        "content": [
          {
            "text": "FOR patch IN ${input.patches}",
            "at": {"file": "app.wap", "line": 44, "column": 3},
            "display": "FOR patch IN ${input.patches}",
            "spans": [{"start": 13, "end": 29, "kind": "expression"}]
          },
          {"text": "END", "at": {"file": "app.wap", "line": 49, "column": 3}, "display": "END"}
        ],
        "bodies": [[30, 31, 32], null]
      },
      {
        "id": 34,
        "instruction": {"keyword": "FONTS::INSTALL-FONTS", "registered-by": 17},
        "content": [
          {
            "text": "FONTS::INSTALL-FONTS fonts/",
            "at": {"file": "app.wap", "line": 50, "column": 3},
            "display": "FONTS::INSTALL-FONTS fonts/",
            "spans": [{"start": 21, "end": 27, "kind": "path"}]
          }
        ]
      },
      {
        "id": 35,
        "instruction": {"keyword": "VERIFY", "registered-by": 18},
        "content": [
          {
            "text": "VERIFY Resources/bass-cd-1.2",
            "at": {"file": "app.wap", "line": 51, "column": 3},
            "display": "VERIFY Resources/bass-cd-1.2",
            "spans": [{"start": 7, "end": 28, "kind": "path"}]
          }
        ]
      },
      {
        "id": 36,
        "instruction": "STAGE",
        "content": [
          {
            "text": "STAGE game FROM scummvm",
            "at": {"file": "app.wap", "line": 29, "column": 1},
            "display": "STAGE game FROM scummvm"
          },
          {"text": "END", "at": {"file": "app.wap", "line": 52, "column": 1}, "display": "END"}
        ],
        "bodies": [[23, 27, 29, 33, 34, 35], null]
      },
      {
        "id": 37,
        "instruction": "RUN",
        "origin": {"use": 35, "handler": "handlers/verify"},
        "content": [
          {
            "text": "RUN ./verify.sh Resources/bass-cd-1.2",
            "display": "RUN ./verify.sh Resources/bass-cd-1.2",
            "spans": [{"start": 16, "end": 37, "kind": "path"}]
          }
        ]
      }
    ],
    "run-order": [
      {"run": 1, "statement": 1, "result": "cd"},
      {"run": 2, "statement": 2, "result": ["subtitles", "music-fix", "widescreen"]},
      {"run": 3, "statement": 3},
      {"run": 4, "statement": 4},
      {"run": 5, "statement": 7},
      {"run": 6, "statement": 10},
      {"run": 7, "statement": 12},
      {"run": 8, "statement": 13, "values": ["/Users/you/beneath-a-steel-sky/modules/fonts.wap"]},
      {"run": 9, "statement": 17},
      {"run": 10, "statement": 18, "values": ["/Users/you/beneath-a-steel-sky/handlers/verify"]},
      {"run": 11, "statement": 22, "stage": "scummvm"},
      {"run": 12, "statement": 19, "in": 11, "result": "2026.4.0"},
      {
        "run": 13,
        "statement": 20,
        "in": 11,
        "result": "sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598"
      },
      {
        "run": 14,
        "statement": 21,
        "in": 11,
        "values": [
          "sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598",
          "https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg",
          "2026.4.0",
          "2026.4.0",
          "Resources/ScummVM.app"
        ]
      },
      {"run": 15, "statement": 36, "stage": "game"},
      {
        "run": 16,
        "statement": 23,
        "in": 15,
        "values": [
          "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip",
          "Resources/"
        ]
      },
      {"run": 17, "statement": 27, "in": 15, "branch-taken": 1, "values": ["cd", "cd"]},
      {
        "run": 18,
        "statement": 25,
        "in": 17,
        "values": ["/Users/you/beneath-a-steel-sky/icon.icns", "Resources/icon.icns"]
      },
      {"run": 19, "statement": 29, "in": 15},
      {
        "run": 20,
        "statement": 33,
        "in": 15,
        "rounds": ["subtitles", "music-fix", "widescreen"],
        "values": [["subtitles", "music-fix", "widescreen"]]
      },
      {
        "run": 21,
        "statement": 30,
        "in": 20,
        "round": 0,
        "values": ["/Users/you/beneath-a-steel-sky/patches/subtitles.diff", "subtitles", "Resources/patches/"]
      },
      {"run": 22, "statement": 31, "in": 20, "round": 0, "values": ["subtitles"]},
      {"run": 23, "statement": 32, "in": 20, "round": 0, "values": ["subtitles"]},
      {
        "run": 24,
        "statement": 30,
        "in": 20,
        "round": 1,
        "values": ["/Users/you/beneath-a-steel-sky/patches/music-fix.diff", "music-fix", "Resources/patches/"]
      },
      {"run": 25, "statement": 31, "in": 20, "round": 1, "values": ["music-fix"]},
      {"run": 26, "statement": 32, "in": 20, "round": 1, "values": ["music-fix"]},
      {
        "run": 27,
        "statement": 30,
        "in": 20,
        "round": 2,
        "values": [
          "/Users/you/beneath-a-steel-sky/patches/widescreen.diff",
          "widescreen",
          "Resources/patches/"
        ]
      },
      {"run": 28, "statement": 31, "in": 20, "round": 2, "values": ["widescreen"]},
      {"run": 29, "statement": 32, "in": 20, "round": 2, "values": ["widescreen"]},
      {"run": 30, "statement": 34, "in": 15, "values": ["/Users/you/beneath-a-steel-sky/fonts/"]},
      {"run": 31, "statement": 14, "in": 30, "result": "/Users/you/beneath-a-steel-sky/fonts/"},
      {
        "run": 32,
        "statement": 15,
        "in": 30,
        "values": ["/Users/you/beneath-a-steel-sky/fonts/", "Resources/fonts/"]
      },
      {"run": 33, "statement": 16, "in": 30},
      {"run": 34, "statement": 35, "in": 15, "values": ["Resources/bass-cd-1.2"]},
      {"run": 35, "statement": 37, "in": 34, "values": ["Resources/bass-cd-1.2"]}
    ],
    "build-end": [],
    "launch": {"…": "as today"},
    "stores": ["…as today"],
    "signals": ["…as today"],
    "space": {"…": "as today; an unknown's `run` in place of number, position, of and at"},
    "warnings": [
      {
        "check": "unread-input",
        "message": "--input fullscreen is given, but the target never reads input.fullscreen",
        "at": null,
        "statement": null
      }
    ]
  }
}
```

#### A planning failure

No plan: the build ends at once, with every problem, each placed.

```json
{
  "kind": "build-finished",
  "outcome": "failed",
  "duration": 0.21,
  "steps": {"ran": 0, "restored": 0, "failed": 0},
  "error": {
    "code": "problems",
    "message": "app.wap has 1 problem",
    "problems": [
      {
        "check": "path-not-allowed",
        "severity": "error",
        "at": {"file": "app.wap", "line": 37, "column": 9},
        "message": "/Users/you/beneath-a-steel-sky/icon.icns is outside the app, and nothing allows reading it: allow it (--allow-path), pin it with --checksum, or give it as an input"
      }
    ]
  }
}
```

#### Statements with nothing to run

Every run gets `statement-reached`. `ends: false`: nothing runs, nothing follows. `unchanged`: an earlier build reached it in the same form after the same steps (its run key).

```json
{"kind": "statement-reached", "run": 1, "ends": false, "unchanged": true}
{"kind": "statement-reached", "run": 7, "ends": false, "unchanged": true}
{"kind": "statement-reached", "run": 10, "ends": false, "unchanged": true}
```

#### A stage restored from a layer

A run with `ends: true` is followed by its `statement-ended`; a block's brackets its body's events.

```json
{"kind": "statement-reached", "run": 11, "ends": true, "unchanged": true}
{"kind": "layer-restoring-started", "run": 11}
{"kind": "layer-restoring-finished", "run": 11, "outcome": "succeeded", "duration": 0.41}
{"kind": "statement-reached", "run": 12, "ends": false, "unchanged": true}
{"kind": "statement-reached", "run": 13, "ends": false, "unchanged": true}
{"kind": "statement-reached", "run": 14, "ends": true, "unchanged": true}
{"kind": "statement-ended", "run": 14, "outcome": "restored", "duration": 0}
{"kind": "statement-ended", "run": 11, "outcome": "restored", "duration": 0.42}
```

#### The step that broke the cache, inside an `IF`

`cache-miss-reason` on the first step of its chain that ran.

```json
{"kind": "statement-reached", "run": 17, "ends": true, "unchanged": false}
{
  "kind": "statement-reached",
  "run": 18,
  "ends": true,
  "unchanged": false,
  "handled-by": [],
  "cache-miss-reason": {"kind": "changed", "differs": [{"input": "source", "name": "icon.icns"}]}
}
{"kind": "statement-ended", "run": 18, "outcome": "ran", "duration": 0.061, "handled-by": []}
{"kind": "statement-ended", "run": 17, "outcome": "ran", "duration": 0.065}
```

#### An `ON` reached, a `FOR`'s first round, output, triggers, and keeping a layer

A step's `duration` is its run alone; keeping its layer is apart, and counts toward its block's. A trigger says what caused it (`by`): a `TRIGGER` (here run 23's statement), an `ON` that listened and the `TRIGGER` in its body (during the same run), or a watcher (`{"watcher": <the SIGNAL's id>}`, its `run` the one whose process it watches, else the step running, `null` when nothing is).

```json
{"kind": "statement-reached", "run": 19, "ends": false, "unchanged": false}
{"kind": "statement-reached", "run": 20, "ends": true, "unchanged": false}
{"kind": "statement-reached", "run": 21, "ends": true, "unchanged": false, "handled-by": []}
{"kind": "statement-ended", "run": 21, "outcome": "ran", "duration": 0.052, "handled-by": []}
{"kind": "statement-reached", "run": 22, "ends": true, "unchanged": false, "handled-by": []}
{"kind": "output", "run": 22, "stream": "stdout", "line": "patching file sky.dnr"}
{"kind": "output", "run": 22, "stream": "stdout", "line": "patching file sky.cpt"}
{"kind": "statement-ended", "run": 22, "outcome": "ran", "duration": 1.381, "handled-by": []}
{"kind": "layer-keeping-started", "run": 22}
{"kind": "layer-keeping-finished", "run": 22, "outcome": "succeeded", "duration": 0.9}
{"kind": "statement-reached", "run": 23, "ends": false, "unchanged": false}
{
  "kind": "signal-triggered",
  "run": 23,
  "signal": "patched",
  "data": {"patch": "subtitles"},
  "by": {"trigger": 32},
  "replayed": false
}
{
  "kind": "signal-triggered",
  "run": 23,
  "signal": "announced",
  "data": {"patch": "subtitles"},
  "by": {"on": 29, "trigger": 28},
  "replayed": false
}
```

…the other two rounds, then:

```json
{"kind": "statement-ended", "run": 20, "outcome": "ran", "duration": 5.402}
```

#### A custom instruction's use, and a code instruction's

Both are blocks: their statements' runs are `in` them. `VERIFY`'s handler is named on its step as it is on any.

```json
{"kind": "statement-reached", "run": 30, "ends": true, "unchanged": false}
{"kind": "statement-reached", "run": 31, "ends": false, "unchanged": false}
{"kind": "statement-reached", "run": 32, "ends": true, "unchanged": false, "handled-by": []}
{"kind": "statement-ended", "run": 32, "outcome": "ran", "duration": 0.2, "handled-by": []}
{"kind": "statement-reached", "run": 33, "ends": true, "unchanged": false, "handled-by": []}
{"kind": "statement-ended", "run": 33, "outcome": "ran", "duration": 1.104, "handled-by": []}
{"kind": "statement-ended", "run": 30, "outcome": "ran", "duration": 1.42}
{"kind": "statement-reached", "run": 34, "ends": true, "unchanged": false}
{
  "kind": "statement-reached",
  "run": 35,
  "ends": true,
  "unchanged": false,
  "handled-by": ["handlers/verify"]
}
{
  "kind": "statement-ended",
  "run": 35,
  "outcome": "ran",
  "duration": 0.3,
  "handled-by": ["handlers/verify"]
}
{"kind": "statement-ended", "run": 34, "outcome": "ran", "duration": 0.31}
```

#### `warning`

The plan's warnings are in the plan. A warning event is one the build comes across, about a `run`, or about a `statement` when it's about what's written rather than one run, with `at` where it has one.

```json
{
  "kind": "warning",
  "run": 22,
  "statement": 31,
  "check": null,
  "at": {"file": "app.wap", "line": 46, "column": 5},
  "message": "…"
}
```

#### Downloads, and waiting for another build's

Every `*-started` is followed by its `*-finished`, with its `outcome` (`succeeded`, `failed`, `cancelled`); a wait for a lock ends `lock-taken` or `lock-given-up`.

```json
{
  "kind": "download-started",
  "run": 16,
  "url": "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip"
}
{
  "kind": "lock-waiting",
  "run": 16,
  "lock": {
    "kind": "download",
    "key": "sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593"
  },
  "holder": {"program": "wrappa build", "pid": 4121}
}
{
  "kind": "lock-taken",
  "run": 16,
  "lock": {
    "kind": "download",
    "key": "sha256:53209b9400eab6fd7fa71518b2f357c8de75cfeaa5ba57024575ab79cc974593"
  }
}
{
  "kind": "download-finished",
  "run": 16,
  "url": "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip",
  "outcome": "succeeded",
  "size": 124151398,
  "duration": 0.0,
  "from-cache": true,
  "unpacked": 3.02
}
```

#### A download not in the cache



```json
{
  "kind": "download-started",
  "run": 14,
  "url": "https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg"
}
{"kind": "download-progress", "run": 14, "received": 52428800, "total": 118400000}
{
  "kind": "download-finished",
  "run": 14,
  "url": "https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.0-macosx.dmg",
  "outcome": "succeeded",
  "size": 118400000,
  "duration": 2.01,
  "from-cache": false,
  "unpacked": 3.0
}
```

#### A store's lock, given up

Were `fc-cache` to mount `saves`: it waits for the app, which holds it, and the build is cancelled meanwhile.

```json
{
  "kind": "lock-waiting",
  "run": 33,
  "lock": {
    "kind": "store",
    "key": "com.example.beneath-a-steel-sky.saves",
    "shared-by": "app-bundle-id",
    "stores": ["saves"]
  },
  "holder": {"program": "Beneath a Steel Sky", "pid": 3870}
}
{
  "kind": "lock-given-up",
  "run": 33,
  "lock": {
    "kind": "store",
    "key": "com.example.beneath-a-steel-sky.saves",
    "shared-by": "app-bundle-id",
    "stores": ["saves"]
  },
  "reason": "cancelled"
}
```

#### A started process's output, and `output-dropped`

A process a `START` began (none in this file) writes with `process`, its `AS` name, and `run`, the `START`'s. `output-dropped` counts lines not sent when a step writes faster than they're read.

```json
{"kind": "output-dropped", "run": 22, "count": 4210}
```

#### A download that fails

The `error` says where (`at`, `statement`, `run`), so a JSON reader needn't look the run up; `failures` lists each URL tried.

```json
{
  "kind": "download-finished",
  "run": 16,
  "url": "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip",
  "outcome": "failed",
  "size": 25900000,
  "duration": 2.5,
  "from-cache": false
}
{
  "kind": "statement-ended",
  "run": 16,
  "outcome": "failed",
  "duration": 2.51,
  "handled-by": [],
  "error": {
    "code": "download-failed",
    "check": null,
    "message": "couldn't download https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip: the connection was lost after 25.9 MB",
    "run": 16,
    "statement": 23,
    "at": {"file": "app.wap", "line": 30, "column": 3},
    "failures": [
      {
        "url": "https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip",
        "reason": "the connection was lost after 25.9 MB"
      }
    ]
  }
}
{"kind": "statement-ended", "run": 15, "outcome": "failed", "duration": 2.52}
{
  "kind": "build-finished",
  "outcome": "failed",
  "duration": 2.6,
  "steps": {"ran": 0, "restored": 1, "failed": 1},
  "error": {
    "code": "download-failed",
    "check": null,
    "message": "couldn't download https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip: the connection was lost after 25.9 MB",
    "run": 16,
    "statement": 23,
    "at": {"file": "app.wap", "line": 30, "column": 3}
  }
}
```

#### A step that exits non-zero



```json
{
  "kind": "statement-ended",
  "run": 28,
  "outcome": "failed",
  "duration": 0.31,
  "handled-by": [],
  "error": {
    "code": "step-failed",
    "check": null,
    "message": "Exited with status 1",
    "run": 28,
    "statement": 31,
    "at": {"file": "app.wap", "line": 46, "column": 5},
    "exit-code": 1,
    "last-lines": ["Hunk #1 FAILED at 214.", "1 out of 1 hunk FAILED -- saving rejects to file sky.dnr.rej"]
  }
}
```

#### A cancelled build

The running step, what it had started (here, keeping its layer), each open block, then the build.

```json
{"kind": "layer-keeping-finished", "run": 22, "outcome": "cancelled", "duration": 0.4}
{"kind": "statement-ended", "run": 22, "outcome": "cancelled", "duration": 1.6, "handled-by": []}
{"kind": "statement-ended", "run": 20, "outcome": "cancelled", "duration": 1.7}
{"kind": "statement-ended", "run": 15, "outcome": "cancelled", "duration": 8.01}
{
  "kind": "build-finished",
  "outcome": "cancelled",
  "duration": 8.02,
  "steps": {"ran": 2, "restored": 2, "failed": 0},
  "error": null
}
```

#### Signing, installing, and the end

Signed where it was built; installing moves it beside the destination (a copy when that's on another volume, `copies: true`) and renames it into place, its `duration` both.

```json
{"kind": "signing-started", "identity": "ad hoc"}
{"kind": "signing-finished", "identity": "ad hoc", "outcome": "succeeded", "duration": 2.2}
{"kind": "installing-started", "path": "/Volumes/Games/Beneath a Steel Sky.app", "copies": true}
{
  "kind": "installing-finished",
  "path": "/Volumes/Games/Beneath a Steel Sky.app",
  "outcome": "succeeded",
  "replaced": true,
  "duration": 41.3
}
{
  "kind": "build-finished",
  "outcome": "succeeded",
  "duration": 52.6,
  "steps": {"ran": 13, "restored": 1, "failed": 0},
  "error": null
}
```

#### An install that's refused



```json
{"kind": "installing-started", "path": "/Users/you/Games/Beneath a Steel Sky.app", "copies": false}
{
  "kind": "installing-finished",
  "path": "/Users/you/Games/Beneath a Steel Sky.app",
  "outcome": "failed",
  "replaced": false,
  "duration": 0.01,
  "error": {
    "code": "app-running",
    "check": null,
    "message": "Beneath a Steel Sky is running (pid 4410, scummvm): quit it and build again"
  }
}
{
  "kind": "build-finished",
  "outcome": "failed",
  "duration": 11.1,
  "steps": {"ran": 13, "restored": 1, "failed": 0},
  "error": {
    "code": "app-running",
    "check": null,
    "message": "Beneath a Steel Sky is running (pid 4410, scummvm): quit it and build again"
  }
}
```

Renamed: `trigger` (`signal-triggered`). Removed kinds: `statement-started`, `statement-finished` (`statement-reached`, `statement-ended`), `stage-started`, `stage-finished` (a `STAGE` is a block statement), `installed` (`installing-finished`).

### "Unchanged": a record of runs reached

A statement worked out while planning has no key today. M3 gives each one a
**run key**: a hash of the key of the last step before it in its chain (its
stage's base for the first), and the planned forms, in order, of every
statement worked out while planning since that step, its own last. Its
planned form is its `content` (formatted, comments removed) with each `${…}` replaced by its value, each
chunk's values, which `IF` branch was taken, a `FOR`'s round values, and its `result`. The layer store keeps a record of run keys seen, each with when it was last
seen, pruned when unseen for 30 days (as layers are) and by `wrappa clean
layers`. A statement is `unchanged` when its run key is
in the record and every step before it in its chain was restored. A step is
`unchanged` when it's restored. Which statements change later keys (only
through the values, steps and keys they change) needs no extra rule here: a
statement whose change reaches a step's key makes that step run.

### "Why a step ran": the record of the step after each key

Today every step that runs records its key and inputs by its **slot** (the
file's real path, the target, the stage, and the step's `at` with `via`), and
`explainMiss` logs which inputs differ from the slot's last record. A slot
holds a line number, so a comment added above a step makes the next build
find no record, and it would say "New". M3 keys the record by the **key before
the step** instead (with the file's real path, target and stage; D2):

- A step that ran looks up the record of the key before it:
  - its key the record's: it ran though unchanged: `(Unchanged, but its layer
    was pruned)` when the layer it would have restored is gone, or no note
    when no layer is kept after it (an `ADD`);
  - another key: `(Changed: …)`, the inputs that differ, as `explainMiss`
    names them;
  - no record, the key before it the same as last time (restored, or a step
    that ran unchanged): `(New: no earlier build had a step here)`;
  - no record, the key before it new: no note. The step that changed it has
    one.
- A stage's first step that ran because its `FROM` stage changed:
  `(Built FROM <stage>, which changed)`.
- **A different step** (R6): when the record's step has another instruction,
  or the record's step's text is found later in this run order (a step was
  inserted before it), it's `(New: no earlier build had a step here)`, not
  `(Changed: its text, …)`. A deleted step leaves the one after it finding
  the deleted one's record: the same test says New when it's a different
  step. Each key holds the latest record only, so alternating builds
  (`--input edition=cd`, then `floppy`) read as `Changed`, which is true.

This replaces the slot: `explainMiss`'s log uses the same record.

**Its shape** (agreed 2026-12-19). `cache-miss-reason` is on a step that ran
instead of being restored, only on the first of its chain (a step after it
ran because it did) and on a stage's first step that ran because its `FROM`
stage changed. Never on a restored step, a statement worked out while
planning, with `--cache off`, or in a build with nothing to compare to.

| `kind` | When | Label |
| --- | --- | --- |
| `changed`, with `differs` | its key differs from the record's | a row each: `(Changed: icon.icns)`, `(Changed: const.x, "a" → "b")`, `(Changed: its --checksum, "…" → "…")`, `(Changed: its text, "RUN make" → "RUN make install")`, `(Changed: store saves)`, `(Changed: its PATH)`, `(Changed: wrappa was updated)` |
| `new` | no record after the key before it, which is unchanged | `(New: no earlier build had a step here)` |
| `pruned` | the record's key, but its layer is gone | `(Unchanged, but its layer was pruned)` |
| `from`, with `stage` | a stage's first step, its `FROM` stage changed | `(Built FROM scummvm, which changed)` |
| `always`, with `reason` (`session-store`, `known-when-built`) | it can never be restored | `(Runs on every build: it writes a session store)`, `(Runs on every build: what it downloads is only known when built)` |

Each of `differs` is `{"input", "name"?, "before"?, "after"?}`: `input` is
the key's part that differs (`text`, `source`, `store`, `program`, `path`,
`alive`, `unpacker`, `revision`; never the step before it, as the record is
looked up by it), `name` what it is (a path, an input's or store's name, a
`${…}`'s expression, an option), `before` and `after` where there's a value
to read (text, values; never a hash). To name a `${…}`, the record keeps the
run's `values` with the planned text.

## Milestones

Each milestone ends with `Scripts/check --record-signals` passing and a
commit (`docs(spec)`, `test(cli)`, `feat(builder)`, `feat(cli)`, …).
Fixtures and tests cite the requirement they test, written in M1. The table
comes before the builder's new events (R7): it's a pure function of the
events, so it's the best test of whether they say enough, and the builder is
changed only once they do.

### M1. The spec

Written as if it were always so ([AGENTS.md § "Updating the spec"](../../AGENTS.md)).

- [ ] `docs/cli.md`:
  - [ ] § "Progress" rewritten: the table, the detail levels, the status
        column, muting, values and labels, output and notes, text, colour,
        links and ASCII (requirements 1–26). `--progress` renamed
        `--reporter` (D1), its forms `auto`, `pretty` (was `tty`), `plain`,
        `json`, `none`. `plain` said outright to be the table without
        redrawing, streaming output (requirement 1), replacing the
        Docker-style `#5 [game 3/7]` lines and the labels' rules; `quiet` and
        its path on stdout gone, with nothing in their place (D17).
  - [ ] `-v`/`-vv` (`--verbose`, repeatable) and `--reporter` in
        § "wrappa build"'s options and synopsis.
  - [ ] § "A typical workflow": the new output, and a second build's.
  - [ ] § "Check ids": a step's failure is shown in its row, not as
        `error: #1 …` (D3).
  - [ ] § "Stopping a build": what a cancelled build prints (D4).
  - [ ] the rule "a failure is printed after the progress whatever the form"
        replaced (D5).
  - [ ] § "wrappa plan": its text form, from each chunk's `display`.
- [ ] `docs/swift-api.md`:
  - [ ] § "The builder's events" rewritten to § "The events, reworked"
        above, its examples (trimmed) the spec's, and its JSON Schema.
  - [ ] § "Failing": `WrappaError`'s place (`run`, `statement`, `at`) in
        place of `statement: BuildEvent.Statement?`, and the `error` object
        events carry.
  - [ ] § "Checking and planning" (`Plan`, its Swift shape unchanged) and
        the paragraph at line 269.
- [ ] `docs/building/planning.md`: `wrappa-plan/1`'s new shape (§ "The
      events, reworked" above), its opening bullets, and the schema;
      `launch`'s statements keep the form the launcher reads.
- [ ] `docs/building/layers.md`: the record of the step after each key
      replaces the slot (D2), with R6's test for a different step; the
      record of run keys and its pruning; `--cache off` writes neither.
- [ ] `docs/building/caching.md`: a download's lock records its holder.
- [ ] `docs/language-support.md` (its table's row and the paragraph on
      `--progress tty`'s colouring) and `docs/swift-api.md` (§ "Highlighting"
      and the products table): `--reporter pretty`, and what's coloured now.
- [ ] `docs/extensions/extension-points.md` (`statement-started`/`-finished`),
      `docs/extensions/executable-handlers.md` (a handler's statements in
      the plan, with `origin`; "its calls show in the build's report under
      it"), `docs/wrapp/states-and-signals.md` (`signal-triggered`, `by`).
- [ ] `docs/glossary.md`: any new term (likely "detail level"; "run key"
      stays in the code unless the spec needs it).
- [ ] Guide and other docs that show the old output:
      `docs/guide/start/first-app.md`, `game-with-saves.md`,
      `docs/guide/how-to/show-progress.md`, `docs/guide/concepts/for-docker-users.md`
      (`--progress` is `--reporter` here), `signals.md`,
      `docs/guide/troubleshooting/build-fails.md`,
      `docs/extensions/first-handler.md`, `docs/execution-model.md`,
      `docs/wrapp/instructions.md`, `Sources/Wrappa/Wrappa.docc/BuildPipeline.md`,
      `Tests/Fixtures/README.md` (its events example, `error.json`'s `step`),
      each grep hit of `--progress`, `#1 ran`, `#- [`, `statement-finished`.
- [ ] `docs/implementation-notes.md`: dated, agreed: the CLI draws only from
      events; the run key; `wrappa replay` (D19). Dated ideas: a secret
      input kind shown as `***` (D18); several live groups for stages built
      at once (the flat `run-order` with `in` already allows it).
- [ ] `docs/documentation-tooling.md`: the home page's terminal plays a
      recording of a real build of `website/demo/` (D21, R9).

### M2. Golden event streams and their schema (tests)

- [ ] `wrappa-events/1`'s JSON Schema, beside the plan's.
- [ ] A hand-written event stream for each of the simulator's scenarios
      (`cli/Tests/wrappaTests/Golden/<scenario>.events.jsonl`): nothing
      changed, the icon changed, a version changed (stage `FROM` it), a
      patch added, a first build, a step that fails, a download that fails,
      a checksum mismatch, warnings, a wait, a cancelled build (during a
      step, and while a layer is kept), triggers, a planning failure, a
      refused install, a copy across volumes. Each passes the schema (a
      test). They stand in for the builder until M6 re-feeds the table from
      real builds.

### M3. The table (CLI)

The drawing is a pure function of the events and the time:

- [ ] `BuildTable`: events in, rows out, keeping the plan and a stack of
      open blocks by `in` (tested: two identical statements in one `FOR`
      body, a custom instruction used twice in a round, a nested `FOR`, an
      `IF` inside a `FOR`, a stage needed partway through another, a code
      instruction's statements): finished rows (appended once) and the live
      rows (the running statements, redrawn). Width, colour, ASCII, detail
      level and the time are parameters.
- [ ] `PrettyReporter` (was `TTYProgress`) draws the live rows in place
      (`\e[<n>F\e[J`), ticking the spinner; `plain` streams as requirement
      1 says. Not yet what `wrappa build` uses (M6).
- [ ] The terminal: rows cut and `└` values placed by display columns, not
      scalars (a wide character, an emoji, in a value and in a statement);
      a step's output cleaned (requirement 18a); the live rows redrawn at
      the new width on `SIGWINCH`, finished rows left as they were; redraws
      at most 20 a second, a burst of output drawn once a frame, inside
      synchronized output (DEC mode 2026) where the terminal has it; the
      cursor hidden while drawing and shown again on success, failure,
      cancellation and a crash; live rows taller than the terminal clipped
      to its height.
- [ ] **`wrappa replay <events.jsonl>`** (R10, hidden): draws a recorded
      `--reporter json` log as `--reporter`, `-v` and `--width` say, at the
      events' own times; with `--cast <file>`, writes an asciicast v2
      recording instead (what `pretty` writes, with colour, and when). For a
      bug report's log, the golden tests and the website.
- [ ] Golden tests (`cli/Tests/wrappaTests/BuildTableTests.swift`, golden
      files beside them), through `wrappa replay`'s code: each M2 stream
      in, its text out, plain and coloured, at each detail level, narrow and
      ASCII; a cast against a golden cast. A test a requirement where a
      golden file would hide which one broke: muting, `END (of …)` at 10
      rows, values placed rightmost first, checksum shortening, quoting,
      tail truncation, a failure's 200 lines, never shortening a failure,
      triggers (collapsed runs, among output, a `TRIGGER` statement's, an
      `ON`'s, kept in debug), a started process's output (D23).

### M4a. The plan's JSON (library)

The build's events keep their shape until M4b: what they read of a planned
statement (`number`, `at`, `via`, `written`) leaves the plan's JSON here but
stays in the Swift types, unencoded, until M4b removes it, so
`Scripts/check` passes in between.

Spec-first fixtures first, in a pass of their own:

- [ ] `Tests/Fixtures/plan/` (`plan.json` subsets): `statements` once each,
      with `bodies` (a branch not taken, a `LAUNCH`'s, an `ON`'s and a
      `REGISTER`'s included; a module's statements in its file); `content`
      (one chunk for a statement that isn't a block, comments and
      continuation lines kept in `text`; an `IF`'s `ELSE IF`, `ELSE` and
      `END` chunks each with its `at`); `display` (fmt's layout, comments
      removed) and its `spans` (expressions, paths in full, nested, on a
      continuation line, after a non-ASCII character); a code instruction's
      statements with `origin` and no `at`; `registers` (with `handler`);
      `instruction` by keyword or `registered-by`; `run-order` with
      `STAGE`s as block statements, `run` ids in run order, `in` and `round`
      (a `FOR` body's statement run once a round; a stage needed partway
      through another `in` the step that needs it; the default build; a
      target's skipped top-level steps absent); `values` one per span (a
      `${…}` whose value is `null`; `null` for a span after `branch-taken`);
      `branch-taken` (the first, an `ELSE IF`, an `ELSE`, `null` when none
      is, a taken branch with an empty body); `rounds` (none for an empty
      list); an `ON` reached with no runs in its body; a trigger's `run`;
      `space`'s unknowns by `run`; `launch` and `signals` unchanged.
- [ ] `FormatterTests`: each chunk's `display` equals `fmt`'s layout of the
      same statement in a file, comments removed, for every statement in
      `examples/` and the fmt fixtures; its spans on the right text; a
      custom instruction's by its `registers` signature; an unknown option
      kept as written.
- [ ] `LaunchFixtureTests` pass unchanged: the parts of the plan
      `launch.json` holds keep their shape, so the launcher isn't rebuilt.

Then the code:

- [ ] The formatter writes a chunk's display text and moves its spans (the
      whole-file `fmt` built on it or sharing its line writer); internal.
- [ ] The planner: each statement's `content` from the syntax tree
      (`SyntaxTree.lines`, `Node.lineRange`), its chunks for a block's
      clauses, `display` and `spans`; a code instruction's statements with
      `origin`; `statements` with `bodies`; `run-order` (a flat list: `run`
      ids, `in`, `round`, `rounds`, `branch-taken`, `values`); `registers`.
      The JSON reshaped; `Plan`'s Swift shape kept (the builder walks
      `plan.stages`); `written`, `decided`, `via`, `number`, `at` and the
      node form out of the JSON (the Swift fields the events read kept until
      M4b).
- [ ] Every reader of the plan's old JSON moved: the plan's text form, the
      language server, tests.
- [ ] The existing cases moved to the new shapes by a one-off script (kept
      in `.local/`, never checked in), not by hand.

### M4b. The build's events (library)

Spec-first fixtures first, in a pass of their own:

- [ ] `Tests/Fixtures/build/` with `events.json`: `build-started` (`target`,
      the inputs given), then `build-planned` carrying the plan; a planning
      failure is `build-finished` with `error.problems`, no `build-planned`;
      `statement-reached` for every run, `ends` true exactly where
      `statement-ended` follows; a block's `statement-ended` after its body
      with its `duration` and `outcome`; a `STAGE` restored; every
      `*-started` with its `*-finished` (a download that fails, a layer keep
      that fails, cancelled while a layer is kept and while one is
      restored); `lock-given-up`; `signal-triggered` with `by` (a `TRIGGER`,
      an `ON`'s `TRIGGER`, a watcher), its `run` (`null` too); `run` on
      `output`, `warning`, downloads and locks; `error` with its place on a
      failed step, signing, installing and `build-finished`;
      `build-finished`'s `steps`; `download-started`/`-finished` (`size`,
      `from-cache`, `unpacked`); `installing-started`/`-finished`
      (`copies`). Every case's events pass the schema (a test over all of
      them).
- [ ] `WrappaExecutorTests`: a download's lock file records its holder; a
      waiting build gets `lock-waiting` with `kind: download` and the holder.

Then the code:

- [ ] The builder: `build-planned`; events by `run`; `statement-reached`
      and `statement-ended` (around a block's body); `STAGE` as a
      statement; layer events with their outcomes (`keepLayer`'s failure
      reported, not only logged); `error`; the renamed kinds;
      `build-started`'s and `build-finished`'s fields; `signal-triggered`'s
      `by`; how a restored step's armed signal's `PARAM`s are known.
- [ ] `DownloadCache.lock` writes its holder as a store's lock does, and
      reports a wait.
- [ ] `WrappaError`: its place (`run`, `statement`, `at`) in place of
      `statement: BuildEvent.Statement?`; `error.json`'s `step` moved; the
      fields M4a kept (`number`, `via`, `written`, `writtenLine`) removed;
      `Sources/Wrappa/Wrappa.swift`'s doc comment; DocC coverage met.
- [ ] The existing cases moved by the one-off script.

### M5. Unchanged, and why a step ran (library)

Spec-first fixtures, each a case of several builds (`builds` in `case.json`):

- [ ] A second build with nothing changed: every statement `unchanged`.
- [ ] A `CONST` whose value changes but that no step before it reads: it and
      every statement after it in its chain not `unchanged`; those before it
      still are.
- [ ] A step changed: statements after it not `unchanged`, before it are.
- [ ] A stage built `FROM` one that changed: nothing in it `unchanged`; its
      first step that ran has `cache-miss-reason`
      `{"kind": "from", "stage": "scummvm"}`.
- [ ] `cache-miss-reason` for each case of § "Why a step ran": changed (with
      what differs, named as `explainMiss` names it), new, pruned (the
      layer removed between builds), always, ran unchanged after an `ADD`
      (no note), a step after the changed one (no note).
- [ ] A comment added above a step: still `(Changed: …)` or restored, never
      `New` (D2). A step inserted, and one deleted: `New` for the step that
      differs (R6). Alternating inputs: `Changed`.
- [ ] `--cache off`: no record written; nothing `unchanged`; no
      `cache-miss-reason`.
- [ ] `LayerStoreTests`: both records pruned when unseen for 30 days and by
      `wrappa clean layers`.
- [ ] The `layers` log's miss explanation still says what it said (the
      existing tests, re-pointed at the new record).

Then the code: run keys in `KeyWorker` (with `StageKeys`), the records in
`LayerStore`, `unchanged` and `cache-miss-reason` in `Builder+Statements.swift` and
`Builder+StageWalk.swift` (`openStage`'s restore point decides what's
restored before the stage starts; `restoreDeeper` only turns "will run" into
"restored", so a statement's `unchanged` is known when it's reported).

### M6. The CLI switched over

- [ ] `wrappa build` draws with `BuildTable` (`--reporter`, `-v`/`-vv`);
      `TTYView`, `PlainProgress` and `Labeller` removed.
- [ ] The golden tests re-fed from real builds: each M2 scenario as a
      fixture build with a fixed clock, its events compared with the
      hand-written stream (which the real one then replaces).
- [ ] `EndToEndTests`: a real build of a small `.wap` file twice, the second
      all `cached`, through the CLI. `CheckIDOutputTests` (it uses `quiet`),
      `GenCLIDocsTests` (it lists `--progress`), `InterruptTests` and the
      existing `plain` tests moved.
- [ ] `Scripts/build-release` and `Scripts/build-demo-app` (both use
      `--progress quiet`) moved to `--reporter none`.
- [ ] The CLI reference regenerated (`gen-cli-docs`), `--help` text.

### M7. Finishing

- [ ] The contract docs this plan changed (the events' and the plan's formats in
      swift-api.md and planning.md, the events' schema, cli.md's `--reporter`, `-v`
      and `wrappa plan`/`build` output) checked against what was built: wrong
      statements fixed, nothing else. Trimmed 2026-12-20: the wider pass over M1's
      list (stale wording elsewhere, internal detail, structure, the Guide's progress
      how-to's shape) is left to the docs plan
      (`2026-12-20-docs-contract-review.md` § "Handed over from build-output's M7"),
      which rewrites those pages anyway.
- [ ] **The home page's terminal plays a real build** (D21, R9), replacing
      the lines `desktop.ts` makes up today:
  - [ ] `Scripts/build-website` builds `website/demo/` with `--reporter
        json` in a temporary folder with a fresh layer cache and download
        cache, so it's always a first build (unsigned, so it runs with
        `--no-demo-app` too, and never waits for notarising), and fails if it
        can't.
  - [ ] The temporary folder in the events rewritten to `~/site-demo`, so
        the page shows the demo's paths.
  - [ ] (Not now: retiming. The events are replayed as recorded; slowing or
        speeding parts would be a step here, changing the events' times.)
  - [ ] `wrappa replay … --cast …` writes the recording, generated and
        git-ignored like the site's other generated files.
  - [ ] `terminal.ts` plays it: SGR colours, OSC 8 links and redrawing the
        live rows (`\e[<n>F\e[J`), nothing more, holding each row for at
        least the page's own time (as `terminal.step` does now), honouring
        `reduceMotion` and "Build again". The prompt and the typed command
        stay the page's own.
  - [ ] A check that the player draws a known recording as the terminal
        would.
- [ ] `Scripts/check-docs`, `Scripts/build-website`.
- [ ] This plan copied to `docs/historical-plans/2026-12-19-build-output.md`,
      with what was decided while implementing. The simulator
      (`.local/tools/build-output-sim.py`) stays in `.local/` as the
      design's reference: never shipped, never tested.

## Decisions

Second round, 2026-12-19 (https://claude.ai/artifact/Wn3nyMCva4EDyjpkBmV9Ji):

| | Question | Decided |
| --- | --- | --- |
| D1 | the options' names | `--reporter auto\|pretty\|plain\|json\|none` (was `--progress`; `pretty` was `tty`, so `plain` is free to change later for media that can't be redrawn); the detail level by `-v` (full) and `-vv` (debug), `--verbose` repeatable, compact the default |
| D2 | the "why" record | keyed by the key of the step before it (with the file's real path, target and stage), replacing the slot; every reason kept (changed, new, pruned, from, always) |
| D3 | a failure's check id | after the message, `[<check-id>]`, linked, when the failure has one (most step failures don't) |
| D4 | `error: cancelled` | dropped: the footer says it |
| D5 | failures with no table or no row | in its row if it has one; planning's as `lint`'s; `error:` with `none`/`json` |
| D6 | `(From the download cache)` | debug only |
| D7 | a path under `~` | `~/"Games/…"` |
| D8 | a copy across volumes | part of installing, as now (the app is signed where it's built, then moved): `installing-started`'s `copies`, the live row `Moving to … (copying to another volume)...`, its time in `Moved to`'s; no `copying-*` events |
| D9 | a failed step's output | the default colour |
| D10 | more in debug | nothing more for now |
| D11 | continuation lines shifting onto the rule | accepted |
| D12 | `plain` for screen readers | the same layout; an idea in implementation-notes to revisit |
| D13 | custom instructions and modules in full | nested, linked to their file |
| D14 | where the file's shape comes from | the events (§ "The events, reworked") |
| D15 | triggers | `├ <signal> signal triggered ×<n> (<data>)` lines in the output group of the step they happen during, in time order with its output; a run of one signal's collapsed into one line, counted, its data the latest; the name bold in wrappa's colour (bold italic muted); gone with the output on success but kept in debug; a `TRIGGER` statement's a group of its own, capped, that stays (requirement 18b) |
| D16 | `run-order`'s shape | one flat list in run order: each run's `in` and `round`; a `FOR`'s `rounds` its values |
| D17 | `quiet` | dropped, with nothing in its place: no app path on stdout |
| D18 | secrets in values | not in this plan; a dated idea in implementation-notes |
| D19 | replaying events | a hidden command, `wrappa replay <events.jsonl>` (R10); `--cast` writes an asciicast recording |
| D20 | M2's size | split, as M4a (the plan's JSON) and M4b (the events) since R7 |
| D21 | the home page's terminal | plays a recording of a real build of `website/demo/`, made by `Scripts/build-website`; replayed as recorded, retiming left for later |
| D22 | the unit of a column | Unicode scalar values, everywhere wrappa reports or reads a place (`at`, lint, highlight spans, values): stable across Unicode versions, unlike grapheme clusters. Done before this plan, in a refactor of its own (`refactor(syntax)`) |
| E1 | referring to a statement | an id; later events carry it instead of the statement (a run's id since E15) |
| E2 | a failure's error | `error` on a failed `statement-ended`, a failed `*-finished` and `build-finished`: `code`, `check`, `message`, its place (R12), and what `WrappaError` knows (`problems`, `failures`, `exit-code`, `last-lines`, `lock`) |
| E3 | `STAGE` | reported as a block statement; `stage-started`/`stage-finished` removed; a block's outcome `ran`, `restored`, `failed`, `cancelled` |
| E4 | one event for a statement worked out while planning | one event (named in E13); `when` and the `planned` outcome removed; a block's finish after its body |
| E5 | kind names | one pattern: `signing-`, `installing-`, `download-`, `layer-…-` `started`/`finished`, each finish with its `outcome`; `lock-waiting`, then `lock-taken` or `lock-given-up`, for any lock (`lock.kind` `store` or `download`); `signal-triggered` for a trigger |
| E6 | a warning's statement | `"run"` when it's about one run, `"statement"` when it's about what's written; `at` kept |
| E7 | a trigger's place | `"run"`: the `TRIGGER`'s, the run whose process a watcher watches, else the step running; `null` when nothing is; `by` says what caused it (R1) |
| E8 | `planned` | dropped; `content` is the literal text; values as spans (`expression`, `path`), offsets in scalars |
| E10 | introductions | superseded by E12 |
| E11 | which block a statement is in | superseded by E12: a run's `in`; a block's `statement-ended` ends it |
| E12 | the shape of the events | the plan once (`build-planned`); the build's events by id; every run in the plan (R1, R2) |
| E13 | statement events | `statement-reached` for every run (`ends`, `unchanged`, `cache-miss-reason`), `statement-ended` for one that runs or has a body; `statement-started`/`-finished` removed |
| E14 | layer events | `layer-keeping-*` and `layer-restoring-*` by run; a live note hanging from the statement (`Keeping a layer...`, `Restoring a layer...`, under the stage's row for restoring), gone when done, kept in debug as `(Kept a layer of 1.2 GB in 9.0s)` / `(Restored a layer in 0.4s)`; a step's `duration` never includes keeping its layer, a block's does |
| E15 | the plan's split | `statements` (each statement once, with `bodies`) and `run-order` (each run); events by `run`; ids per run |
| E16 | values and branches | superseded by R3 (values); an `IF`'s run has `branch-taken` (an index into `content`, or `null`) |
| E9 | the build's events | `build-started`: `format`, `wrappa`, `file`, `target`, `inputs` (those given), `out`; `build-finished`: `outcome`, `duration`, `steps` (`ran`, `restored`, `failed`), `error` |

The review, 2026-12-20 (two reviewers; the same page):

| | Question | Decided |
| --- | --- | --- |
| R1 | an `ON`'s runs in a build | none: a build's `ON` body only triggers signals, so its triggers say what caused them (`signal-triggered`'s `by`) |
| R2 | statements a handler makes | in `statements`, with `origin` (the use, the handler) in place of `at`; `introduces` dropped |
| R3 | where values are placed | spans on the statement's chunks (offsets in `display`), values on the run, one per span |
| R4 | who formats statements | the plan carries each chunk's `display` (fmt's layout, comments removed); the formatter stays internal; no `wrappa instructions --format json` |
| R5 | how muting decides "unchanged" | run keys, as planned, with their own pruning |
| R6 | "why" after inserting or deleting a step | `New` when the record's step is a different one |
| R7 | order of work | the table early: golden event streams and their schema (M2), the table (M3), then the builder (M4a, M4b) |
| R8 | a started process's output | not in the running step's group: shown as its own thing (D23) |
| R9 | the home page's recording | fresh caches (always a first build); the page paces playback, the data as recorded |
| R10 | the replay command | `wrappa replay <events.jsonl>`, hidden |
| R11 | `--reporter` or Docker's `--progress` | `--reporter`; for-docker-users.md says so |
| R12 | errors a JSON reader can use alone | `run`, `statement` and `at` on `error` |
| D23 | how a started process's output is shown | a live group of its own above the running step while it lives, then a finished row when it ends (requirement 18c) |

## Decided while implementing

Calls made while the milestones were built, each reviewable, and each written
into the spec in the commit that made it. Callum agreed the ones marked so;
the rest were the implementer's.

**The spec (M1, M2)**

- Compact shows no labels except warnings: why a step ran, and waits' labels,
  are in full and debug only. A failed step is drawn in full at any level.
- The table starts once the build is planned; a planning failure is printed as
  `lint` prints it.
- The default build's compact rows have no stage prefix (`cached │ 1 step`).
- Only `${…}` spans get a value beneath them, not path spans.
- ASCII swaps `›` for `>`, `…` for `...`, `×` for `x`, and the spinner for `|/-\`.
- `plain` writes a wait for a lock once when it starts, so a CI log shows what
  a build is stuck on, and `(Waited …)` when it ends.
- A download's lock records its holder in a store lock's form (`pid`, `kind`,
  `app`, `name`, `since`), so both locks have one shape.
- A step's planned fields go on its run in `run-order`. A code instruction's
  execute step is a statement with `origin` and `"execute": true`. A trigger
  keeps `after-step`, its value a run id.
- A field that doesn't apply is absent, never `null`. The plan gains `files`
  (each file's top-level statement ids), and `statements` holds every
  statement of every file read.
- There's no schema file for the plan: planning.md's prose is its schema. The
  events' schema is `docs/building/wrappa-events-1.schema.json`, published
  open; the tests check it strictly, with wrappa's own JSON Schema subset.
- A new event, `process-ended`, for a started process's finished row
  (requirement 18c).
- `build-started` gains `cache`; `download-progress` gains `url`;
  `signing-started` carries `identity`, `installing-started` its `path`,
  `copies` and `replaced`.
- A layer kept late (a process alive, a mount in place) is reported on the
  run where it's kept, with `after` naming the step whose result it holds.
- A step's `statement-ended` comes before its layer is kept. `UNMOUNT`,
  `START`, `STOP` and `WAIT` get `statement-ended` as `MOUNT` does, and aren't
  counted in `steps`.
- A leftover process's wait is inside its step's `duration`.

**The table (M3)**

- Compact draws no rows for `START`, `STOP`, `WAIT`, `MOUNT` and `UNMOUNT`; a
  started process still gets its live group and finished row at every level.
- A failed step in compact is drawn as full draws it, its checksum shortened
  only when the row doesn't fit.

**The builder's events (M4b)**

- `by: {"set": …}` was removed. A signal follows a state only through an
  `ON STATE CHANGE` whose body has a `TRIGGER`, which is `{on, trigger}`.
- A `START`, `STOP`, `WAIT` or `UNMOUNT` isn't "the step running" for a
  watcher's trigger, so a trigger then has `run: null`.
- A warning carries no `check`.
- A failure that's no statement's (signing, installing) has no place: `run`,
  `statement` and `at` are absent.
- Cancelling while a layer is restored ends the restore `cancelled`, then each
  open run, innermost first.
- A failed restore runs the steps instead, with a warning; the builder used to
  fail the build.
- A build restored whole reports its end layer's restore on the target's last
  step's run.
- A mount type's remove steps report on the `UNMOUNT`'s run, or the `MOUNT`'s
  at a stage's end.
- An `ON` body's steps have no runs, so their output isn't reported.

**Unchanged, and why a step ran (M5)**

- A run key hashes the `.wap` file's real path and the target too, so a first
  build of another file is never unchanged.
- A run key's planned forms come only from runs in its chain, or a targeted
  build's top level, back to the last step.
- A stage's layer is restored before its `FROM` parent, its `before` and its
  `STAGE` run are reached (the review's #8), so nothing is reported restored
  until a restore has succeeded.
- R6 is limited to the stage: a record's step is a different one only when the
  same step comes later in the same stage.
- The miss log is only for `changed` steps.
- Concurrent builds don't see each other's run keys until they end.

**The CLI (M6)**

- `error: cancelled` stays for `json` and `none`, which have no footer.
- A failure no row holds (`destination-taken`) is drawn as a row of its own,
  as is a block's own failure.
- The header names the `.wap` file, not its absolute path.
- A failure's summary names its step by keyword and place, as
  `RUN (app.wap:3) failed: …`; its `message` says only what went wrong
  (`Exited with status 1`), never the step.
- A changed path to the `.wap` file's own folder is named `"."`.
- The golden streams are both kept (Callum agreed): the hand-written ones for
  what a real build can't easily give (downloads, waits, locks, triggers,
  warnings), and the real builds' recordings, each telling the hand-written
  story.

**Finishing (M7)**

- The home page's recording is made with the debug CLI's `WRAPPA_TEST_ROOT`,
  which gives the build fresh caches of its own. Its folder is rewritten to
  `/Users/demo/site-demo`, and the recording drawn for a home of
  `/Users/demo`, so the page shows `~/site-demo`.
- The page's player holds each row it adds for at least 450 ms. A live row is
  held too before the frame that replaces it adds a row; the spinner's own
  redraws keep the recorded times.
- A link to the web is drawn as a link; a `file:` link only as its path's
  tooltip.

## Not in this plan

- Pushing commit `1de0cdb1`.
- Callum's uncommitted edits (`.gitignore`, `docs/guide/concepts/stages-and-from.md`,
  `examples/beneath-a-steel-sky/app.wap`, the untracked app) and the two
  tests they fail; the proposed rewording in `stages-and-from.md`.
