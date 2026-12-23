# SET

Gives a [`STATE`](state.md) a new value, from the next statement in the run
order, in whichever stage, or for the rest of a launch. A state has one value
along the run order, as a variable in a script does
([states-and-signals.md § "States"](../states-and-signals.md#states)).

```wrapp
SET <name> = <expression>
```

```wrapp
STATE mode = "a"
SET mode = "b"                       # every step after this one reads "b"

STATE attempt = 0
SET attempt = state.attempt + 1      # an expression, worked out when planned
```

**Good to know**

- **A caller isn't told of a `SET`.** A caller follows a build's signals, not
  its states. To have one followed, trigger a signal from an
  [`ON STATE CHANGE`](on.md).
- Only a launch's `ON` can `SET`; a build's `ON` can't, except
  [`ON BUILD END`](on.md#on-build-end).

<details>
<summary>Full rules: its value, callers, ON and modules</summary>

- **Its value is an expression after `=`**, which must match the state's
  kind, an error naming both otherwise ([types.md](../types.md)). In a build,
  it's known when planned; at launch, it may be any expression
  ([execution-model.md § "What may be computed when"](../../execution-model.md#what-may-be-computed-when)).
- **A caller isn't told of it**: a caller follows a build's signals, not its
  states. A `.wap` file publishes a state it wants followed with an
  [`ON STATE CHANGE`](on.md) that triggers a signal
  ([states-and-signals.md § "Following a build"](../states-and-signals.md#following-a-build)).
- **In a launch's `ON` body, it sets the state each time the `ON` runs**, so
  the state is known only when reached from there. A build's `ON` can't
  `SET`, except `ON BUILD END`, whose body runs in the run order ([ON](on.md)).
- **A module's state can't be set** by its importer.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`missing-assignment`](../../check-ids.md#missing-assignment) | No `= <expression>`. |
| [`undeclared-name`](../../check-ids.md#undeclared-name) | The name isn't a state declared above. |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | The value doesn't match the state's kind. |
| [`known-when-reached`](../../check-ids.md#known-when-reached) | In a build, a value known only when reached, such as a started process's `${process.…}`. |
| [`wrong-context`](../../check-ids.md#wrong-context) | A `SET` in a build's `ON` body other than `ON BUILD END`'s. |

</details>
