# Fixtures

Spec-first test cases: what the spec says a boundary of wrappa does, written
before the code, as data. One folder per case, under the area it tests:
`Tests/Fixtures/<area>/<case>/`.

Each case has a `case.json`:

```json
{
  "cites": ["docs/building/planning.md § \"The plan as JSON\""],
  "about": "A sentence saying what the case shows.",
  "mac": {"arch": "arm64", "macos": "15.4", "home": "/Users/someone"}
}
```

- `cites` lists the requirements the case tests. It's empty only for a case
  testing something the docs don't state.
- `mac` gives the Mac a case is planned for, so the case passes on any Mac.

An expected JSON file states only what its case is about, and is compared as a
subset of the output (`JSONSubset`): other keys are ignored, arrays match by
element and length, `null` means present and null, and `{"$absent": true}`
means the key mustn't be there. `$CASE_DIR` (the case's folder) and `$HOME`
(its `mac.home`) are replaced before comparing.

`_runner/` holds the runner's own cases.

## `build/`

A `Wrappfile` and what it reads, and a `case.json` with a `request` as
`plan/`'s. The case builds the app, then checks it against what's there:

- `app.json`: the built app as a JSON subset: `files` (each with its
  `mode`), `info-plist`, `launch-json`, `codesign-verify`, and `run`, which
  runs the app's launcher.
- `expected-files/<path from Contents>`: a file the app must hold, compared
  byte for byte.
- `expected-plists/<path from Contents>`: a property list the app must hold,
  compared by its format (XML or binary, as the expected file is) and its
  typed contents: an integer never equals a real, nor a boolean `1`.
- `error.json`: instead, the build must fail with this error, as a subset
  (`{"code": "step-failed"}`). `"message-contains": ["…"]` lists texts its
  message, or one of its problems', must hold: what the spec says a failure
  names. `plan/`'s `error.json` takes it too.

## `lint/`

A `Wrappfile` (and any modules), a `case.json` with a `request` as `plan/`'s,
and `diagnostics.json`, what `wrappa lint` reports:

```json
{"errors": [{"check": "wrong-context", "at": {"line": 3}}],
 "warnings": [{"check": "backslash-ends-word", "at": {"line": 2}}]}
```

Compared as a subset, so arrays are exact: every error is listed, in line
order, as the report orders them. `warnings` left out isn't compared.

## `fmt/`

An `input.wrappfile` and the `expected.wrappfile` `wrappa fmt` writes from it,
compared exactly. Formatting `expected.wrappfile` must leave it as it is, and
neither may give a note.
