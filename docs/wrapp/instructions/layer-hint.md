# LAYER-HINT

Where a layer is worth keeping: once, after its last step, and none inside it.
It's a hint: where layers are kept is wrappa's to decide, and changes
nothing a build makes, only what a later build can restore
([The layer cache](../../building/what-builds-keep.md#layers)). It's for steps written apart
that are better cached together, such as one that removes what an earlier
one made, so the file is never in a layer, as a Dockerfile would chain them
with `&&` in one `RUN`.

```wrapp
LAYER-HINT
  <steps>
END
```

```wrapp
LAYER-HINT
  ADD --checksum=sha256:9a1f… --unpack https://example.com/sdk.tar.xz Resources/sdk/
  RUN Resources/sdk/install.sh Resources/engine
  RUN rm -rf Resources/sdk            # the SDK is never kept in a layer
END
```

It's written at the top level, in a stage or in a `REGISTER` block, never in a
`LAUNCH` block, an `ON`'s body or another `LAYER-HINT`
([blocks-and-scope.md § "Body contexts"](../blocks-and-scope.md#body-contexts)).

> **Familiar with Docker?** Where a Dockerfile chains commands with `&&` in
> one `RUN` to keep a file out of every layer, a `.wap` file writes them as
> separate steps in a `LAYER-HINT`.
