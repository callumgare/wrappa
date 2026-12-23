# STATE

A value that can change, read as `${state.<name>}` in a word, or
`state.<name>` in an expression, and changed by
[`SET`](set.md) ([states-and-signals.md § "States"](../states-and-signals.md#states)).
`STATE` makes one state, a handle, as `SIGNAL` makes one signal.

```wrapp
STATE <name> [--kind=<kind>…] [= <expression>]
```

```wrapp
STATE attempt = 0                                # a number
STATE renderer --one-of=metal,opengl = "metal"   # text, one of two
STATE answer --kind=text = null                  # text or null: null says nothing, so --kind is needed
STATE window = {width: 800, height: 600}         # an object with exactly those fields
```

**Good to know**

- **With no `--kind`, a state takes its value's kind; with one, the value must
  match it.** An object's kind is exactly its fields, so
  `SET window = {widht: 900, …}` is an error.
- Reading a state before anything has set it is an error
  ([`state-not-set`](../../check-ids.md#state-not-set)).
- A state has one value along the run order, in whichever stage reads it.
  A caller following a build doesn't see it.

<details>
<summary>Full rules: kinds, null, the run order and scope</summary>

- **Its value is an expression after `=`**, and its options come before the
  `=` ([syntax.md](../syntax.md)). **With no `--kind`, it takes its value's
  kind; with one, the value must match it**, an error naming both otherwise.
  An object's kind is exactly its fields, so `SET window = {widht: 900, …}`
  is an error; `--kind=object` widens it. A list's is a list of its items'
  kind, and an empty one, or one whose items differ in kind, needs `--kind`
  ([types.md § "A state's or constant's kind"](../types.md#a-states-or-constants-kind)).
- **With neither a value nor `--kind`, it's an error**, as there's nothing
  to take its kind from; with `--kind` and no value, reading it before a
  `SET` is an error.
- **Its kind admits `null` only when its value is `null`**:
  `STATE answer --kind=text = null` may be set to text or `null`, and one
  declared with a text value may never be `SET` to `null`.
- **It has one value along the build's run order**, as a variable in a
  script does: a step reads what the last `SET` the build ran left it as,
  in whichever stage. The run order is fixed by the target, so it's the
  same in every build of that target
  ([execution-model.md § "The run order"](../../execution-model.md#the-run-order)).
- **Which stages can name it is scoped**: it has inherited scope, so it's
  named where it's declared and in the stages built from there (every
  stage, for a top-level one), and one the stage already has can't be
  declared again, only `SET`. A stage that wants a value of its own declares
  a state of its own, which no sibling can name:

  ```wrapp
  STATE arch = "x86_64"

  STAGE prefix32
    STATE prefix-arch = "i386"   # this stage's own: no sibling can name it
    SET arch = "i386"            # the shared one: read as "i386" by what runs after this
  END
  ```

- **In a build, it's always known when planned**, as only the `SET`s in the
  run order change it. At launch, one an `ON` sets is known only when
  reached
  ([execution-model.md § "When a value is known"](../../execution-model.md#when-a-value-is-known)).
- **A caller doesn't follow it**, but a signal an `ON STATE CHANGE` triggers
  ([SET](set.md)).

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`kind-needed`](../../check-ids.md#kind-needed) | Neither a value nor `--kind`, or a value whose kind can't be told (`null`, an empty list, items of differing kinds) with no `--kind`. |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | A value that doesn't match its `--kind`. |
| [`unknown-kind`](../../check-ids.md#unknown-kind) | A `--kind` naming no kind. |
| [`equals-without-spaces`](../../check-ids.md#equals-without-spaces) | An `=` with no space around it (`STATE foo={bar: 4}`). |
| [`declared-twice`](../../check-ids.md#declared-twice) | A state the stage already has. |
| [`signal-and-state-share-name`](../../check-ids.md#signal-and-state-share-name) | A state and a signal named alike. |
| [`state-not-set`](../../check-ids.md#state-not-set) | A state read before anything has set it. |
| [`unused-declaration`](../../check-ids.md#unused-declaration) | A warning: a state nothing in the file reads. |

</details>
