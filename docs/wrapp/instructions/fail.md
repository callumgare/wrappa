# FAIL

Ends the [`RUN`](run.md), [`START`](start.md) or code instruction's use whose
`WITH` it's in, which fails.

```text
FAIL ["<reason>"]         # in an ON of a RUN's, START's or code instruction's WITH
```

```wrapp
RUN
  ./install-data.sh
WITH
  ON OUTPUT CONTAINS "No space left on device" THEN FAIL "The disk is full"
  ON QUIET --for=10m THEN FAIL "The installer stopped making progress"
END
```

A build that fails so says `The disk is full`, with the step it was.

- **It ends the process as [`STOP`](stop.md) does**, and the statement fails
  whatever the process's exit status.
- **Its reason is the failure's message.** In a launch, a `TRY`'s `ELSE` reads
  it in `${error.message}`, and the
  [error window](../../app-runtime.md#the-error-window) shows it. Without a
  reason, the failure says where the `FAIL` is. It's text, and may read values,
  the trigger's included: `FAIL "Copying ${event.file} failed"`.
- **A failure of a `START`'s fails the build, or the launch**, whatever step is
  running then. While the `START` still waits to be ready, it's the `START`
  that fails, which in a launch a `TRY` around it can catch.
- **It does nothing once the statement has been ended** by an earlier `STOP` or
  `FAIL` of its own, or while something else is ending its process
  ([variables-and-signals.md § "Events of a statement's own"](../variables-and-signals.md#events-of-a-statements-own)).

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wrong-context`](../../check-ids.md#wrong-context) | It's outside an `ON` in a statement's `WITH`. |

</details>
