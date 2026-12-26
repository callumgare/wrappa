# TRY

Runs its body. If a step in it fails, the rest of the body is skipped and its
`ELSE` runs, in place of the launch failing.

```wrapp
TRY
  …
[ELSE
  …]
END
```

```wrapp
LAUNCH
  TRY
    RUN test -e "${store.saves}/scummvm.ini"     # fails on the first launch…
  ELSE
    RUN cp Resources/scummvm.ini "${store.saves}/scummvm.ini"   # …so a default is copied in
  END
  RUN Resources/ScummVM.app/Contents/MacOS/scummvm --config="${store.saves}/scummvm.ini" \
      --path=Resources/bass-cd-1.2 --auto-detect
END
```

**Good to know**

- **`TRY` is for a launch only.** In a build, a `STOP` or
  `FAIL` in a statement's `WITH` ends a step early instead.
- `ELSE` reads what failed as `${error.step}`, `${error.exit-code}` and
  `${error.message}`.
- The person quitting the app isn't a failure, and never runs an `ELSE`.

<details>
<summary>Full rules: ELSE, the failure it reads, and declarations</summary>

- **At launch only**: in a build, a failure steering what runs next would be
  the build feeding planning
  ([execution-model.md § "What may be computed when"](../../execution-model.md#what-may-be-computed-when)).
  A build ends a step early with a `STOP` or `FAIL` in a statement's `WITH`
  ([processes-and-mounts.md § "Ending a process early"](../processes-and-mounts.md#ending-a-process-early)).
- **`ELSE` reads the failure as `${error.<field>}`**, readable only there:
  `step` (the statement that failed, `app.wap:12`), `exit-code` (a command's
  exit status, or `null` for a failure that isn't a command's) and `message`
  (wrappa's description)
  ([value-expressions.md § "The failure a `TRY` reads"](../value-expressions.md#the-failure-a-try-reads)).
- **A quit isn't a failure**: the person quitting never runs an `ELSE`
  ([app-runtime.md § "Quitting"](../../app-runtime.md#quitting)).
- **`ELSE` may be left out**, ignoring a failure.
- **Its body and its `ELSE` may declare**, unlike a loop's, as each runs at
  most once.
- **`ELSE IF` after a `TRY` is an error**: an `IF` is written inside the
  `ELSE`.
- **[`BREAK`](break.md) in a `TRY` leaves the loop around it.**

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wrong-context`](../../check-ids.md#wrong-context) | A `TRY` in a build. |
| [`unexpected-end`](../../check-ids.md#unexpected-end) | An `ELSE IF` after a `TRY`, which closes nothing. |

</details>
