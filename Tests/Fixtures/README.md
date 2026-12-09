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
