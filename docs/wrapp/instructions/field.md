# FIELD

```wrapp
FIELD <name> [--kind=<kind>…] [--default=<value>]
```

A field of a kind ([`REGISTER KIND`](register.md#register-kind)) or of a
[`SIGNAL`](signal.md) block, saying what one of its values is, in the schema
language ([types.md](../types.md)).

- **Without `--kind`, it's text**, as a regex group is.
- **In a `REGISTER KIND`, it's one field of the record**, of a value's
  kind, never a handle's; one with no `--default` must be given.
- **In a `SIGNAL` block, it's one field of the signal's data**, read as
  `${signal.<name>.<field>}`: a `MANUAL TRIGGER` signal's, given by each
  [`TRIGGER`](trigger.md) as an option, or the kind of what a watcher finds
  (a regex group, text unless its `FIELD` says otherwise).

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `wrong-context` | A `FIELD` outside a `REGISTER KIND` or `SIGNAL` block. |
| `wrong-kind` | A `FIELD` of a handle's kind in a `REGISTER KIND`, or a `--default` not of its kind. |
| `unknown-kind` | A `--kind` naming no kind. |
| `unknown-field` | A `${signal.<name>.<field>}` of a field the signal doesn't have. |

</details>
