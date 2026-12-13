# `wrappa build --progress`, as Docker's

Date: 2026-12-13. Decided by Callum the same day.

## Why

`wrappa build` printed nothing unless given `--events plain|json`: no sign of what it
was doing, no line when it succeeded, and its warnings (which exist only as `warning`
events) were lost. Docker's `docker build --progress` is the familiar answer.

## Decisions (Callum, 2026-12-13)

- `--progress auto|plain|tty|quiet|none|json`, `auto` by default: Docker's modes,
  but `json` rather than `rawjson`, as the JSON is `wrappa-events/1`, not Docker's
  (principle 1: something that only looks familiar gets a name of its own).
- Progress goes to stderr, as Docker's does; stdout holds only `quiet`'s app path.
- Treated as a fix (a plain build hid its warnings), built now, not v1.x.
- `--events` is dropped, with no alias: wrappa is unreleased.

## The modes

| Mode | Prints (stderr unless said) |
| --- | --- |
| `auto` | `tty` when stderr is a terminal and `TERM` isn't `dumb`; otherwise `plain` |
| `plain` | Every event a line, step output included; a warning as `lint` writes one |
| `tty` | A live view: running steps with their time and last lines; finished steps and warnings printed above it; a closing line |
| `quiet` | Warnings only; on success, the app's path on stdout |
| `none` | Nothing (errors are still printed, as for every command) |
| `json` | `wrappa-events/1`, an object a line |

`quiet` and `none` ask the library for no `output` events (`outputEvents = false`).

## Work

- [x] docs/cli.md: the option, a "Progress" section, Stopping a build, the
      deviations table; every other `--events` in docs/ and the DocC article.
- [x] cli: `ProgressMode`, a `ProgressPrinter` per mode; `PlainProgress` (lines);
      `TTYProgress` (a pure view model rendering lines for a width and height, and
      a writer that redraws it in place, ticking for elapsed time); finish the view
      before an error is printed.
- [x] Tests: EndToEnd json on stderr; plain is the default off a terminal; quiet
      prints the path on stdout; none prints nothing; warnings shown in plain;
      Interrupt test reads json from stderr; unit tests of the tty view's lines
      (`@testable import WrappaCLI`); GenCLIDocs' snapshot.
- [x] Move this plan to docs/historical-plans/.

As built: quiet's path is the one the build's `installed` event names; a step's and
lines' terminal escapes and control characters are removed in the tty view only.
`TTYProgress` redraws every 100 ms, going back up over the rows it drew last
(`ESC[nA`, `ESC[J`), the view cut to the terminal's width and height so it always
can. Checked by hand under `script` (a pseudo-terminal).

Not changed: `Sources/Wrappa/BuildEvent.swift`'s comment naming `--events json`
(changing Sources/ needs the builder's revision rebuilt, which other work in the
tree holds at the time); fix it with the next change there.
