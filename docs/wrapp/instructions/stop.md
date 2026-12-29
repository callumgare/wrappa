# STOP

Stops a process started with [`RUN --detach … AS <name>`](run.md#run---detach),
and waits until it has ended and the `ON`s watching it are done.

```wrapp
STOP <name>
```

```text
STOP              # in an ON of a statement's WITH: that statement
```

```wrapp
RUN --detach caffeinate -i AS awake
RUN ./install-data.sh
STOP awake                          # ends caffeinate; how it exits never fails the build

RUN
  ./install-data.sh
WITH
  ON OUTPUT CONTAINS "Installation complete" THEN STOP   # it never exits by itself
END
```

- **It stops it as its command runner says**, or with `SIGTERM`, then
  `SIGKILL` of what it started ten seconds later.
- **A process that has already ended is fine**: `STOP` then only reports how
  it ended. Neither an exit before the `STOP` nor the one it causes fails
  the build, as a process being stopped often exits non-zero.
- **It can be in an `IF`**, so a process can end at different places in
  different builds. In a build, a `STOP` of a process not alive there (never
  started, or already stopped or waited for) fails the plan; in a `LAUNCH`
  block, it does nothing.
- **With no name, it stops the statement whose `WITH` it's in**, which
  succeeds, whatever the process's exit status. A `RUN` goes on to the next
  step. A `RUN --detach` still waiting to be ready goes on too, and a later
  `STOP <name>` or `WAIT <name>` of its process finds it ended, and succeeds.
- **It does nothing once the statement has been ended** by an earlier `STOP`
  or `FAIL` of its own, or while something else is ending its process
  ([variables-and-signals.md § "Events of a statement's own"](../variables-and-signals.md#events-of-a-statements-own)).
  To react to a process being ready to go, not done, see [`READY`](ready.md).

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`not-alive`](../../check-ids.md#not-alive) | In a build, a process not alive there: never started, or already stopped or waited for. |
| [`wrong-argument-count`](../../check-ids.md#wrong-argument-count) | A `STOP` with no name outside an `ON` in a `WITH`. |

</details>
