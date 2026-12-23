# wrappa plan

```text
wrappa plan <file> [--target <stage>] [--input <name>=<value>]… [--allow-path <path>]… [--allow-net-req <url>]… [--format plain|json]
```

Prints what building a stage would run, and the disk space it needs at
least ([building/planning.md](../building/planning.md)). As text, each
statement the run order reaches is its chunks' `display`: as `wrappa fmt`
lays it out, its comments left out, with each value in place where it's
known. An `IF`'s branch not taken is shown as `(Not taken)`, and a custom or
code instruction's statements are indented under its use, as a module's
are under its `USE`. The `LAUNCH` the target records has its steps as
planned for the launch, the handlers that take part in each under it. An
`INPUT` has the value it was read as under it, as `# is` and its JSON. Any
other body that has no runs (a `SIGNAL`'s, an `ON`'s, a `REGISTER`'s) is
shown as written, and a `PARAM` isn't shown, its value being in place
where it's read. A command runner's is, under the step it runs, with the
value the `RUN` gave it under it as `# is`. Under an execute step are what its work needs, as
`# needs` and their JSON, then its calls. A stage another needs partway
through (`ADD stage://builder/…`) is shown under the step that needs it.
Without a target, the top level's `FROM` is shown after the stage it
names, and a folder a `FROM` names is shown in full. The text doesn't
say where a statement is written. As JSON, it's the plan
([formats/plan.md § "The plan as JSON"](../formats/plan.md)).

| Option | Meaning |
| --- | --- |
| `--target <stage>` | The stage to build. Without it, the file's top level is built, and a file whose top level builds nothing fails ([STAGE](../wrapp/instructions/stage.md)) |
| `--input <name>=<value>` | An input's value, by name. Repeatable, an input given once: giving one twice is a wrong command line (2). |
| `--allow-path <path>` | A folder or file outside the app the build may read: relative or absolute; or `*` for any path, with a warning ([isolation.md § "Allowed paths"](../isolation.md#allowed-paths)). Repeatable. |
| `--allow-net-req <url>` | A URL the build may request, with everything beneath it, or a host alone (`example.com`); or `*` for any request, with a warning ([isolation.md § "Allowed requests"](../isolation.md#allowed-requests)). Repeatable. |
| `--format plain\|json` | The plan as text (the default), or as one JSON document ([formats/plan.md § "The plan as JSON"](../formats/plan.md)). |
