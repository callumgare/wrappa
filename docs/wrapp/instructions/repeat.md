# REPEAT

Runs its body, then again until `<condition>` holds, checked after each
pass, so the body runs at least once.

```wrapp
REPEAT
  …
UNTIL <condition>
```

```wrapp
LAUNCH
  STATE attempt = 0
  STATE launched = false
  REPEAT
    SET attempt = state.attempt + 1
    TRY
      RUN "Resources/DOSBox Staging.app/Contents/MacOS/dosbox"
      SET launched = true
    END
  UNTIL state.launched OR state.attempt >= 3     # up to three tries
END
```

- **`UNTIL <condition>` is its closing line**, in place of `END`, a
  condition as [`IF`](if.md) takes one.
- **At launch only**: a build's loops always end, and `REPEAT` doesn't have
  to, as a person or a process ends it
  ([execution-model.md § "What may be computed when"](../../execution-model.md#what-may-be-computed-when)).
- **Its body may not declare anything** (`CONST`, `STATE`, `SIGNAL`, …), an
  error, as a declaration there would be made again on each pass, as in a
  [`FOR`](for.md).
- **[`BREAK`](break.md) leaves it** before its condition holds.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wrong-context`](../../check-ids.md#wrong-context) | It's used in a build, or its body declares something. |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | Its condition isn't `true` or `false`. |
| [`missing-until`](../../check-ids.md#missing-until) | It's closed by `END`, not `UNTIL <condition>`. |

</details>
