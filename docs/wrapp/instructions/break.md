# BREAK

Leaves the loop around it, [`FOR`](for.md), [`REPEAT`](repeat.md) or
[`WHILE`](while.md), going on from the statement after the loop's end.

```wrapp
BREAK
```

```wrapp
LAUNCH
  WHILE true
    TRY
      RUN Resources/ScummVM.app/Contents/MacOS/scummvm --path=Resources/bass-cd-1.2 --auto-detect
      BREAK                        # it quit cleanly, so stop starting it again
    ELSE
      RUN sleep 1                  # it crashed: wait, then start it again
    END
  END
END
```

- **At launch only**, in any of the three: in a build, a loop always runs
  its whole list
  ([execution-model.md § "What may be computed when"](../../execution-model.md#what-may-be-computed-when)).
- **In a [`TRY`](try.md), it leaves the loop around the `TRY`**, not only the
  `TRY`.
- **Outside a loop it's an error**, as there's nothing for it to leave.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wrong-context`](../../check-ids.md#wrong-context) | `BREAK` is outside a loop. |

</details>
