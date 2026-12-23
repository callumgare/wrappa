# wrappa clean layers

```text
wrappa clean layers [--prune]
```

Removes every [layer](../glossary.md#layer), and what's kept beside the layers.
With `--prune`, it removes only the layers the pruning policy would: those
unused for 30 days, then the least recently used beyond 40 GB
([building/what-builds-keep.md § "Layers"](../building/what-builds-keep.md#layers)).

Neither touches a layer a build is using. Both leave
[stores](../glossary.md#store) and the
[download cache](../building/what-builds-keep.md#the-download-cache) alone.
