# WHILE

Runs its body while `<condition>` holds, checked before each pass, so the
body may not run at all.

```wrapp
WHILE <condition>
  …
END
```

```wrapp
LAUNCH
  STATE tries = 0
  WHILE state.tries < 3
    SET tries = state.tries + 1
    TRY
      RUN Resources/check-disc.sh
      BREAK                         # the disc is in: stop asking
    ELSE
      RUN osascript -e 'display dialog "Insert the game disc."'
    END
  END
END
```

- **`<condition>` is a condition as [`IF`](if.md) takes one.**
- **At launch only**, as [`REPEAT`](repeat.md) is.
- **Its body may not declare anything**, an error, as a declaration there
  would be made again on each pass, as in a [`FOR`](for.md).
- **[`BREAK`](break.md) leaves it** while its condition still holds.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wrong-context`](../../check-ids.md#wrong-context) | A `WHILE` in a build, or a declaration in its body. |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | A condition that isn't `true` or `false`. |

</details>
