# wrappa store

```text
wrappa store list [--format plain|json]
wrappa store remove <key> (--app <id> | --all-apps | --shared) [--retention keep|cache]
```

`list` shows the kept and cache stores on the Mac, each by its
[store key](../glossary.md#store-key) (`com.example.beneath-a-steel-sky.saves`,
`cafe.cals.wrappa.wine.prefix-data`, `com.example.platform.sign-in.alice`),
with its retention, whether it's shared by an app (which) or by key, its
size, and whether its lock is held. It finds the stores shared by an app
through the index of apps with stores, never by looking through every
app's folders ([internals/building.md § "A store's folder"](../internals/building.md#a-stores-folder)).
`--format json` prints them as one JSON document, every field always
present:

```json
{ "format": "wrappa-stores/1",
  "stores": [ { "key": "com.example.beneath-a-steel-sky.saves", "retention": "keep", "shared-by": "app-bundle-id",
                "app": "com.example.beneath-a-steel-sky", "size": 52428800, "path": "/Users/me/Library/Application Support/com.example.beneath-a-steel-sky/stores/com.example.beneath-a-steel-sky.saves",
                "lock": { "held": true, "holder": { "pid": 4182, "kind": "app", "app": "com.example.beneath-a-steel-sky", "since": "…" } } } ] }
```

`--format plain`, the default, prints a line for each store: its key,
retention, whose it is, size and lock
(`com.example.beneath-a-steel-sky.saves  keep  app com.example.beneath-a-steel-sky  12 KB  free`).

`app` is `null` for a store shared by key; `size` is in bytes, the
store's whole folder; `lock` is
`null` for a store without one, and `holder` is `null` when it isn't held,
otherwise who holds it: `pid`, its process; `kind`, `build` or `app`;
`app`, the id of the app being built or run; and `since`, when it took the
lock.

`remove` removes one:

- **Whose is required**: `--app <id>`, one app's store shared by its app;
  `--all-apps`, that key's store for every app in the index; or
  `--shared`, the store shared by key.
- **`--retention`** is needed only when a kept store and a cache store
  have the same key: given otherwise, or missing then, the command line is
  wrong (exit 2).
- **A store whose lock is held is left alone**, naming the holder (`error:`
  on stderr, exit 1); it doesn't wait. A store without `--exclusive` has no lock, so it's removed
  even while something uses it.
- **A key is case-insensitive**, as in a `.wap` file.
