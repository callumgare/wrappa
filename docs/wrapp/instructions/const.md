# CONST

A fixed value, read as `${const.<name>}` in a word, or `const.<name>` in an
expression. It can't be set, or declared again by a stage that already has
it ([Values](../value-expressions.md),
[Inherited scope](../blocks-and-scope.md#inherited-scope)).

```wrapp
CONST <name> [--kind=<kind>…] = <expression>
```

```wrapp
CONST games = "Resources/games"
CONST sizes = [640, 800, 1024]
CONST no-icon --kind=text = null        # null has no kind of its own
RUN mkdir -p ${const.games}
```

- **Its value is an expression after `=`**, a JSON value or one worked out
  from others ([syntax.md](../syntax.md)). Its options come before the `=`.
- **With no `--kind`, it takes its value's kind; with one, the value must
  match it**, an error naming both otherwise. `null` has no kind of its own,
  so needs `--kind`, and so does an empty list, or one whose items differ in
  kind ([types.md](../types.md#a-states-or-constants-kind)).
- **A [`FOR`](for.md)'s name is read as a `CONST`** too, ending at the `FOR`'s
  `END`.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`kind-needed`](../../check-ids.md#kind-needed) | Its value's kind can't be told (`null`, `[]`, mixed items) and there's no `--kind`. |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | Its value isn't of its `--kind`. |
| [`declared-twice`](../../check-ids.md#declared-twice) | The name is declared already where it's declared. |

</details>
