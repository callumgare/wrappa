# READY

Says the process of the [`RUN --detach`](run.md#run---detach) whose `WITH` it's
in is ready, so what follows it goes on.

```text
READY         # in an ON, in the WITH of a process that runs beside what follows
```

```wrapp
RUN --detach AS server
  ./serve.sh --port=8080
WITH
  ON OUTPUT CONTAINS "Listening on port 8080" THEN READY
END
RUN ./fetch-levels.sh http://localhost:8080     # runs once the server is listening
STOP server
```

- **A `RUN --detach` whose `WITH` holds a `READY` waits for the first.** That's so
  even when an `IF` or a `--when` might keep it from being reached. Without
  one, the [command runner](../../glossary.md#command-runner) that runs the
  command says when it's ready, and otherwise it's ready once started.
- **A process that ends before it's ready fails the `RUN --detach`**, unless its own
  [`STOP`](stop.md) ended it.
- **A second `READY` does nothing.** For something to happen each time, use
  [`TRIGGER`](trigger.md).

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wrong-context`](../../check-ids.md#wrong-context) | It's outside an `ON` in a `RUN --detach`'s `WITH`. |

</details>
