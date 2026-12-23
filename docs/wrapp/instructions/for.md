# FOR

Runs its body once for each item of `<list>`, in order, with the item read
as `${const.<name>}`.

```wrapp
FOR <name> IN <list>
  …
END
```

```wrapp
FOR patch IN input.patches
  ADD patches/${const.patch}.diff Resources/game/patches/   # one ADD per patch given
END
```

- **`<list>` is an expression**, written bare, as a condition is
  ([syntax.md](../syntax.md)).
- **It may be written anywhere**, over a list known where it's reached:
  known when planned, in a build, so the plan holds each pass; known when
  reached, at launch
  ([execution-model.md § "What may be computed when"](../../execution-model.md#what-may-be-computed-when)).
- **Its name is read as `${const.<name>}`, ending at its `END`.** A name an
  outer `CONST` already has is an error.
- **Its body may not declare anything** (`CONST`, `STATE`, `SIGNAL`, …), an
  error, as a declaration there would be made again on each pass. It may
  [`SET`](set.md) a state, which changes one rather than declaring it.
- **At launch, [`BREAK`](break.md) leaves it** before its list's end.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | `<list>` isn't a list. |
| [`declared-twice`](../../check-ids.md#declared-twice) | Its name is one an outer `CONST` already has. |
| [`wrong-context`](../../check-ids.md#wrong-context) | Its body declares something. |

</details>
