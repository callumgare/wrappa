# STORE

Declares a store, a folder outside the app that outlives a rebuild. A launch
reaches it by its folder, `${store.<name>}`, and steps below it can mount it,
unless it's kept ([Stores](../stores.md)).

```wrapp
STORE <name> [--retention=keep|cache|session] [--shared-by=app-bundle-id|key] [--key=<key>] [--exclusive[=<lock>]]
```

```wrapp
STORE saves --key=com.example.beneath-a-steel-sky.saves       # kept until someone removes it
STORE downloads --retention=cache --key=com.example.bass.downloads  # may be cleared when space is needed
STORE scratch --retention=session                             # removed when the build or launch ends
STORE account --shared-by=key --key=com.example.platform.account  # one for every app declaring this key
STORE profile --key=com.example.bass.profile --exclusive      # one user at a time
```

| Option | Does |
| --- | --- |
| `--retention=keep\|cache\|session` | How long it lasts, and so where it is. `keep` is the default. |
| `--shared-by=app-bundle-id\|key` | Which apps share it: one per app id (the default), or one per key. |
| `--key=<key>` | Its [store key](../../glossary.md#store-key), which names its folder and its lock. |
| `--exclusive[=<lock>]` | One user at a time, with its own lock or a named `LOCK`. |

**Good to know**

- **A kept store (`--retention=keep`, the default) is never reached by a
  build, only by a launch.** A build uses a `cache` or `session` store.
- Give a `--key`. Without one, the key is the store's name, so renaming the
  store would leave its data behind, and `lint` warns.

> **Familiar with Docker?** A store is like a named volume: data kept apart from
> the image, which survives a rebuild. A `cache` store mounted in a `RUN` does
> the job of `RUN --mount=type=cache`.

<details>
<summary>Full rules: retention, sharing, keys and locks</summary>

- **`--retention` says how long it lasts, and so where it is**. `keep` (the
  default) lasts until someone removes it, in Application Support, and is
  never reached by a build, only a launch. `cache` lasts until space is
  needed, in the caches folder. `session` lasts for the build or launch
  that made it, in the temporary folder, removed when it ends. A session
  store can't be shared by `key`.
- **`--shared-by` says which apps share it**. `app-bundle-id` (the
  default) is one for each app id, so every build and copy of an app has the
  same one. `key` is one for every app that declares the same key: a
  platform module's sign-in, serving every game that imports the module
  with the same account ([Stores](../stores.md)). It's the same wherever the
  store is declared: an app's `.wap` file, a module or an instruction's body.
- **`--key` says which store it is**: its
  [store key](../../glossary.md#store-key), which names its folder and its
  lock. It defaults to the store's name when it's shared by
  `app-bundle-id`, with a `lint` warning (renaming the store would leave
  its data behind), and is required when it's shared by `key`. It's
  ASCII letters, digits, `.`, `-` and `_`, case-insensitive, and known when the
  build is planned ([stores.md](../stores.md)).
- **`--exclusive` says one user at a time.** On its own, the store uses
  the lock with its own key, shared as the store is; `--exclusive=<lock>`
  names a `LOCK`, which every store naming it shares
  ([stores.md § "How a lock is held"](../stores.md#how-a-lock-is-held)).

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`store-key-needed`](../../check-ids.md#store-key-needed) | Shared by `key` with no `--key`. |
| [`bad-store-key`](../../check-ids.md#bad-store-key) | A key that isn't ASCII letters, digits, `.`, `-` and `_`, or starts with `.`. |
| [`session-shared-by-key`](../../check-ids.md#session-shared-by-key) | A session store shared by `key`. |
| [`lock-shared-differently`](../../check-ids.md#lock-shared-differently) | Shared by `key`, with an `--exclusive=<lock>` naming a `LOCK` shared by `app-bundle-id`. |
| [`store-declared-differently`](../../check-ids.md#store-declared-differently) | Two declarations of one store with different locks. |
| [`kept-store-in-build`](../../check-ids.md#kept-store-in-build) | A build step reaching a kept store. |
| [`store-no-key`](../../check-ids.md#store-no-key) | A warning: shared by `app-bundle-id`, other than a session store, with no `--key`. |
| [`store-key-no-dot`](../../check-ids.md#store-key-no-dot) | A warning: shared by `key`, with no `.` in the key. |
| [`store-in-two-files`](../../check-ids.md#store-in-two-files) | A warning: one store declared in two files, unless both give `--key`. |

</details>
