# LOCK

A lock that every store naming it with `--exclusive=<name>` shares, so they're
used one user at a time together.

```wrapp
LOCK <name> [--shared-by=app-bundle-id|key] [--key=<key>]
```

```wrapp
LOCK prefix                                 # one user at a time, for both stores
STORE prefix-data --exclusive=prefix
STORE settings --exclusive=prefix
```

| Option | Does |
| --- | --- |
| `--shared-by=app-bundle-id\|key` | Which apps share it: one per app id (the default), or one per key. |
| `--key=<key>` | Its [store key](../../glossary.md#store-key). Its name by default; required when it's shared by `key`. |

<details>
<summary>Full rules: keys, stores with one key, and sharing</summary>

- **A lock is named by a key**, as a store is, and belongs to no one store.
  Every store and `LOCK` with the same key, shared the same way, uses the same
  lock, whatever their retention. So a store's own lock (`--exclusive` on its
  own) and a `LOCK` with the store's key are the same lock, and a kept store
  and a cache store with one key are locked together: giving them one key asks
  for it.
- **A session store's own lock is the exception.** Only its own build or
  launch can reach the store, so `--exclusive` on its own locks it within that
  one, and isn't shared with a kept or cache store of the same key. With
  `--exclusive=<lock>`, it uses that lock as any store does, unless the
  `LOCK` has the store's own key and sharing: that's `--exclusive` on its
  own.
- **`--key` follows a store's rules** ([STORE](store.md)): ASCII letters,
  digits, `.`, `-` and `_`, never starting with `.`, and `lint` warns of one
  shared by `key` with no `.` in it.
- **A store shared by `key` has a lock shared by `key`.** Every app's
  declaration reaches the one store, so its lock can't be each app's own.
  `--exclusive=<lock>` naming a `LOCK` shared by `app-bundle-id` on such a
  store fails the plan, and `lint`.
- **When a lock is taken, waited for and let go** is in
  [stores.md § "How a lock is held"](../stores.md#how-a-lock-is-held).

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`store-key-needed`](../../check-ids.md#store-key-needed) | It's shared by `key` with no `--key`. |
| [`bad-store-key`](../../check-ids.md#bad-store-key) | Its key has a character a key can't hold, or starts with `.`. |
| [`store-key-no-dot`](../../check-ids.md#store-key-no-dot) | A warning: it's shared by `key`, and its key has no `.`. |
| [`lock-shared-differently`](../../check-ids.md#lock-shared-differently) | A store shared by `key` names it, and it's shared by `app-bundle-id`. |

</details>
