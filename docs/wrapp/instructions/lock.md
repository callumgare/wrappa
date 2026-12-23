# LOCK

A lock that every store naming it with `--exclusive=<name>` shares, so they're
used one user at a time together. It's shared as a store is, and named by a
[store key](../../glossary.md#store-key) as a store is: `--key` defaults to its
name when it's shared by `app-bundle-id`, and is required when it's shared
by `key`. Every `LOCK` and store with the same key and sharing is one lock,
so a store's own lock (`--exclusive` on its own) and a `LOCK` with the
store's key are the same lock
([stores.md § "How a lock is held"](../stores.md#how-a-lock-is-held)). A
store shared by `key` can't name one shared by `app-bundle-id`: it fails
the plan, and `lint`, as every app's declaration shares the store's one
link to its lock.

```wrapp
LOCK <name> [--shared-by=app-bundle-id|key] [--key=<key>]
```

```wrapp
LOCK prefix                                 # one user at a time, for both stores
STORE prefix-data --exclusive=prefix
STORE settings --exclusive=prefix
```

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `store-key-needed` | It's shared by `key` with no `--key`. |
| `lock-shared-differently` | A store shared by `key` names it, and it's shared by `app-bundle-id`. |

</details>
