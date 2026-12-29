# WAIT

Waits for a process started with [`RUN --detach … AS <name>`](run.md#run---detach)
to end by itself, and fails as it does: a non-zero exit fails the build here. It's how a
process's own end is part of the build. After a `WAIT` or a `STOP`, the
process has ended, and a second of either fails the plan.

```wrapp
WAIT <name>
```

```wrapp
RUN --detach ./build-index.sh AS indexer   # runs beside the steps below…
RUN ./copy-artwork.sh
WAIT indexer                        # …and must exit 0 before the build goes on
```

- **It waits for what the process started too**, and for the `ON`s
  watching it, as `STOP` does.
- **In a `LAUNCH` block**, a `WAIT` of a process not alive there (never
  started, or already stopped or waited for) does nothing, as a `STOP` of
  one does. One that has ended by itself before the `WAIT` is alive until
  then: the `WAIT` returns at once, and fails with its status.

> **Not yet supported:** waiting until a signal triggers
> (`WAIT --until=<signal>`), rather than until a process ends.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`not-alive`](../../check-ids.md#not-alive) | In a build, a process not alive there: never started, or already stopped or waited for. |

</details>
