# wrappa plan

```text
wrappa plan <file> [--target <stage>] [--input <name>=<value>]… [--allow-path <path>]… [--allow-net-req <url>]… [--format plain|json]
```

Prints what building a [stage](../glossary.md#stage) would run, and the disk
space it needs at least ([building/planning.md](../building/planning.md)). As
text, each [statement](../glossary.md#statement) the
[run order](../glossary.md#run-order) reaches is laid out as `wrappa fmt` lays
it out, its comments left out, with each value in place where it's known:

```text
TOP LEVEL
  INPUT edition --default=deluxe
    # is "deluxe"
STAGE download
  IF "deluxe" == "deluxe"
    ADD /Users/me/Downloads/bass-cd-1.2 Resources/game/
  ELSE
    (Not taken)
  END
  INSTALL-ICON /Users/me/beneath-a-steel-sky/assets/beneath-a-steel-sky.icns
    ADD /Users/me/beneath-a-steel-sky/assets/beneath-a-steel-sky.icns Resources/beneath-a-steel-sky.icns
  RUN node build.js
    # uses node /opt/homebrew/Cellar/node/23.1.0/bin/node, installation /opt/homebrew/Cellar/node/23.1.0
END
needs at least what 1 step writes
```

- **With a target**, the top level's statements come first, under `TOP LEVEL`,
  then the stages it builds. Without one, the top level's `FROM` is shown after
  the stage it names.
- **`BUILD END`** heads what an [`ON BUILD END`](../wrapp/instructions/on.md#on-build-end)
  runs, after the stages.
- **An `IF`'s branch not taken** is shown as `(Not taken)`.
- **A custom or code instruction's statements** are indented under its use, as
  a module's are under its `USE`. A folder a `FROM` names is shown in full.
- **A stage another needs partway through** (`ADD stage://builder/…`) is shown
  under the step that needs it.
- **The `LAUNCH` the target records** has its steps as planned for the launch,
  the handlers that take part in each under it. Any other body that has no runs
  (a `SIGNAL`'s, an `ON`'s, a `REGISTER`'s) is shown as written.
- **`# is`** gives, as JSON, the value an `INPUT` was read as. A `PARAM` isn't
  shown, as its value is in place where it's read. A command runner's is the
  exception: it's under the step it runs, with its value.
- **`# uses`** gives each program a command step uses
  ([isolation.md § "How one is resolved"](../isolation.md#how-one-is-resolved)).
- **`# needs`** gives, as JSON, what an execute step's work needs. The step's
  calls follow it.
- **`# run by`, `# unpacked by` and the like** name a handler that takes part in
  a step. What's said of a command written as a block comes after its `END`.
- **The last line** is the disk space the steps need at least.

The plan is printed on stdout. Its warnings are printed on stderr, as
[`lint`](lint.md) prints them. As JSON, they're in the plan instead.

The text doesn't say where a statement is written. As JSON, it's the plan
([formats/plan.md § "The plan as JSON"](../formats/plan.md)).

| Option | Meaning |
| --- | --- |
| `--target <stage>` | The stage to build. Without it, the file's top level is built, and a file whose top level builds nothing fails ([STAGE](../wrapp/instructions/stage.md)) |
| `--input <name>=<value>` | An input's value, by name. Repeatable, an input given once: giving one twice is a wrong command line (2). |
| `--allow-path <path>` | A folder or file outside the app the build may read: relative or absolute; or `*` for any path, with a warning ([isolation.md § "Allowed paths"](../isolation.md#allowed-paths)). Repeatable. |
| `--allow-net-req <url>` | A URL the build may request, with everything beneath it, or a host alone (`example.com`); or `*` for any request, with a warning ([isolation.md § "Allowed requests"](../isolation.md#allowed-requests)). Repeatable. |
| `--format plain\|json` | The plan as text (the default), or as one JSON document ([formats/plan.md § "The plan as JSON"](../formats/plan.md)). |
