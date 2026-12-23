# STOP

Stops a process [`START`](start.md)ed with `AS <name>`, and waits until it has
ended and the `ON`s watching it are done.

```wrapp
STOP <name>
```

```wrapp
START caffeinate -i AS awake
RUN ./install-data.sh
STOP awake                          # ends caffeinate; how it exits never fails the build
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

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`not-alive`](../../check-ids.md#not-alive) | In a build, a process not alive there: never started, or already stopped or waited for. |

</details>
