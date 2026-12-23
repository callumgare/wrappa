# MOUNT

Places a mount in the tree until its [`UNMOUNT`](unmount.md), reachable by what
runs while it's in place, as a `RUN`'s `--mount` is for its step
([processes-and-mounts.md](../processes-and-mounts.md)).

```wrapp
MOUNT type=<type>,<settings> [AS <name>]
MOUNT = <object> [AS <name>]
```

```wrapp
MOUNT type=bind,source=installer,target=installer AS installer   # a folder beside the .wap file
RUN installer/setup.sh --prefix=Resources/engine
RUN installer/setup.sh --verify Resources/engine
UNMOUNT installer                     # gone before the build's end, so never in the app
```

With the wine module, a mount and a server can each end at a statement of
their own:

```wrapp
USE wine      # its command runner runs `wine C:\…`
MOUNT type=bind,source=assets/setup.iss,target=setup.iss AS answers
START wineserver --foreground --persistent AS wineserver
UNMOUNT answers
RUN wine C:\game\config.exe
STOP wineserver
```

- **Its types and settings are a `RUN`'s `--mount`'s** (`store`, `bind`,
  `fetch`, and a module's, `rebuild-on-contents-change` included), with the same rules for its target ([RUN](run.md)): one that already
  exists fails the step (`step-failed`), naming it. It's written the
  same two ways: as a word, or as an object after `=`
  (`MOUNT = {type: "store", source: "downloads", target: "downloads/"} AS downloads`).
- **A `bind` or `fetch` mount is a clone in the tree**, reachable by every
  step and started process while it's in place. **A `store` mount** is a
  link to a folder outside the tree, which a sandbox allows as its process
  starts, so only the steps and processes started after the `MOUNT` reach
  it.
- **`AS <name>` names it**, a [handle](../../glossary.md#handle), for its
  `UNMOUNT`. The name has inherited scope, and is never a stage's, a store's
  or a process's. **Without it**, the mount can't be unmounted, and lasts
  until its stage's end.
- **It isn't a step**, and keeps no layer: no layer is kept while it's in
  place ([processes-and-mounts.md § "Layers"](../processes-and-mounts.md#layers)).
- **In a launch, only a mount of a type usable there**, whose target is
  outside the app ([The block form](launch.md#the-block-form)). It lasts until its
  `UNMOUNT` or the launch's end.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| `rebuild-without-store` | `rebuild-on-contents-change=false` is given and its source isn't a store. |
| `kept-store-in-build` | A build mounts a kept store. |
| `mount-type-not-at-launch` | A launch mounts one of wrappa's own types. |
| `mounts-collide` | Two mounts in place at once write the same path, or one inside the other. |
| `alive-at-stage-end` | A warning: a named mount is still in place at its stage's end. |

</details>
