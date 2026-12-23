# IF

Runs a branch only when its condition holds: in a build, steps for some
builds only; in a launch, decided when the app reaches it.

```wrapp
IF <condition>
  …
ELSE IF <condition>
  …
ELSE
  …
END
```

```wrapp
IF platform.arch == "arm64"
  ADD --checksum=sha256:9a1f… --unpack https://example.com/wine-arm64.tar.xz SharedSupport/
END
IF input.patches HAS "taffy-sort"
  RUN ./apply-patch.sh taffy-sort
END
IF param.pack
  RUN ./pack.sh
END
```

- **A condition is an expression, written bare**, with no `${…}` around it,
  that's `true` or `false`. It compares with `==` and `!=` (`=` only
  assigns), and combines with `AND`, `OR` and `NOT`; `IN` asks whether an
  item is in a list or a key in an object, `HAS` whether text holds text
  or a list an item. Operators are case-insensitive,
  upper case by convention. Comparison is by value, so `"0" == 0` is false
  ([value-expressions.md § "Expressions"](../value-expressions.md#expressions)).
  [`ON CONDITION`](on.md), `WHILE` and `UNTIL` take a condition written the same
  way. An `ON`'s `--when=` takes the same expression inside `${…}`, as an
  option's value is a word: `--when=${state.phase != "done"}`.
- **It's decided when its values are known**: when planning in a stage, so a
  branch not taken is dropped from the plan; when the app reaches it in a
  `LAUNCH` block ([The block form](launch.md#the-block-form))
  ([execution-model.md § "When a value is known"](../../execution-model.md#when-a-value-is-known)).
- **It makes no scope**: what's declared in a branch belongs to the stage,
  or top level, around it ([Plain blocks](../blocks-and-scope.md#plain-blocks)).
- **As the last statement of a custom instruction's body**, each branch ends with
  a [`RETURN`](return.md).

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | A condition isn't `true` or `false`. |
| [`bad-expression`](../../check-ids.md#bad-expression) | A condition doesn't parse, such as `=` where `==` was meant. |
| [`declared-in-branch-not-taken`](../../check-ids.md#declared-in-branch-not-taken) | A value is read that's declared only in a branch the build doesn't take. |

</details>
