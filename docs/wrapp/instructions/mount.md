# MOUNT

Places a mount in the tree until its [`UNMOUNT`](unmount.md), reachable by what
runs while it's in place, as a `RUN`'s `--mount` is for its step
([processes-and-mounts.md](../processes-and-mounts.md)).

```wrapp
MOUNT <type> [--<setting>=<value>]… [AS <name>]
```

```wrapp
MOUNT bind --source=installer --target=installer AS installer   # a folder beside the .wap file
RUN installer/setup.sh --prefix=Resources/engine
RUN installer/setup.sh --verify Resources/engine
UNMOUNT installer                     # gone before the build's end, so never in the app
```

With the wine module, a mount and a server can each end at a statement of
their own:

```wrapp
USE wine      # its command runner runs `wine C:\…`
MOUNT bind --source=assets/setup.iss --target=setup.iss AS answers
START wineserver --foreground --persistent AS wineserver
UNMOUNT answers
RUN wine C:\game\config.exe
STOP wineserver
```

- **Its types and settings are a `RUN`'s `--mount`'s** (`store`, `bind`,
  `fetch`, and a module's, `rebuild-on-contents-change` included), with the
  same rules for its target ([RUN](run.md)). One that already exists fails the
  step (`step-failed`), naming it, and a `bind` mount's `--source` on the Mac
  that isn't there fails the plan.
- **Its type is its argument, and each setting an option**. A setting given
  bare is `true` (`--snapshot`), and one given more than once is a list
  (`--mirror=… --mirror=…`). As for any option, a value may be a list too
  (`--mirror=["https://a.example/x.zip", "https://b.example/x.zip"]`). A
  module's type is written through its namespace (`MOUNT wine::drive`).
- **A `bind` or `fetch` mount is a clone in the tree**, reachable by every
  step and started process while it's in place. **A `store` mount** is a
  link to a folder outside the tree, which a sandbox allows as its process
  starts, so only the steps and processes started after the `MOUNT` reach
  it.
- **`AS <name>` names it**, a [handle](../../glossary.md#handle), for its
  `UNMOUNT`. The name has inherited scope, and is never a stage's, a store's
  or a process's. **Without it**, the mount can't be unmounted, and lasts
  until its stage's end.
- **In a `RUN`'s `WITH`, it lasts for that `RUN`**: it's placed before the
  command starts and removed after it ends, whatever happens, so it takes no
  `AS` ([syntax.md § "`WITH`: what's attached to a statement"](../syntax.md#with-whats-attached-to-a-statement)).

  ```wrapp
  RUN
    ./install.sh --answers=answers.txt
  WITH
    MOUNT bind --source=assets/answers.txt --target=answers.txt
  END
  ```
- **It isn't a step**, and keeps no layer: no layer is kept while it's in
  place ([processes-and-mounts.md § "Layers"](../processes-and-mounts.md#layers)).
- **In a launch, only a mount of a type usable there**, whose target is
  outside the app ([The block form](launch.md#the-block-form)). It lasts until its
  `UNMOUNT` or the launch's end.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | Its type isn't one registered where it is, or a setting's value isn't of its kind. |
| [`unknown-option`](../../check-ids.md#unknown-option) | Its type has no such setting. |
| [`missing-option`](../../check-ids.md#missing-option) | Its type needs a setting that isn't given. |
| [`rebuild-without-store`](../../check-ids.md#rebuild-without-store) | `--rebuild-on-contents-change=false` is given and its source isn't a store. |
| [`kept-store-in-build`](../../check-ids.md#kept-store-in-build) | A build mounts a kept store. |
| [`mount-type-not-at-launch`](../../check-ids.md#mount-type-not-at-launch) | A launch mounts one of wrappa's own types. |
| [`file-missing`](../../check-ids.md#file-missing) | A `bind` mount's `--source` on the Mac isn't there. |
| [`mounts-collide`](../../check-ids.md#mounts-collide) | Two mounts in place at once write the same path, or one inside the other. |
| [`alive-at-stage-end`](../../check-ids.md#alive-at-stage-end) | A warning: a named mount is still in place at its stage's end. |

</details>
