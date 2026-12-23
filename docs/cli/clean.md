# wrappa clean layers

```text
wrappa clean layers [--prune]
```

Removes every layer ([building/what-builds-keep.md](../building/what-builds-keep.md#layers)), or, with
`--prune`, only those the pruning policy would: unused for 30 days, then
the least recently used beyond 40 GB. Neither touches a layer a build is
using. Removing every layer also clears what's kept beside them: the hash
cache, the [interpreter record](../building/what-builds-keep.md#a-scripts-interpreter),
the [record of the step after each key](../internals/building.md#the-record-of-the-step-after-each-key),
the [record of run keys](../internals/building.md#the-record-of-run-keys), and
every layer lock's file no build holds. It leaves
stores and the download cache alone.
