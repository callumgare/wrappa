# MOUNT

Puts something in the app for a while: a file or folder of the Mac's, a store,
a download, or what a module's type gives, such as a Windows drive. It lasts
until its [`UNMOUNT`](unmount.md), or, in a `RUN`'s `WITH`, for that `RUN`
(a `RUN --detach`'s, until its `STOP` or `WAIT`:
[processes-and-mounts.md](../processes-and-mounts.md)).

```wrapp
MOUNT <type> [--<setting>=<value>]… [AS <name>]

MOUNT bind --source=<path> --target=<path>
MOUNT store --source=<store> --target=<path> [--snapshot]
MOUNT fetch --url=<url> --sha256=<hash> --target=<path> [--mirror=<url>]… [--unpack[=<path in archive>]]
```

| Type | Puts at its target |
| --- | --- |
| `bind` | A copy of a file or folder: of the Mac's, another stage's, or a store's. |
| `store` | A cache or session store, or, with `--snapshot`, a copy of what it holds. |
| `fetch` | A download, checked by its hash, and unpacked with `--unpack`. |
| `<module>::<type>` | What a module's [mount type](../../glossary.md#mount-type) says, such as `wine::drive`. |

For one `RUN`, it goes in the `RUN`'s `WITH`:

```wrapp
RUN
  unzip -q opengfx.zip -x '__MACOSX/*' -d Resources/baseset
WITH
  MOUNT fetch --url=https://cdn.openttd.org/opengfx-releases/7.1/opengfx-7.1-all.zip \
      --sha256=928fcf34efd0719a3560cbab6821d71ce686b6315e8825360fba87a7a94d7846 --target=opengfx.zip
END
```

For several statements, it's written on its own, and ended with `UNMOUNT`:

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
RUN --detach wineserver --foreground --persistent AS wineserver
UNMOUNT answers
RUN wine C:\game\config.exe
STOP wineserver
```

**Good to know**

- **What a step writes to a `bind` or `fetch` mount is thrown away** when it's
  removed: it's a copy. What it writes to a `store` mount is kept in the store.
- **Its target mustn't exist already**, so a mount never hides a file.
- It isn't a step, and keeps no layer. No layer is kept while a `MOUNT` written
  on its own is in place
  ([processes-and-mounts.md § "Layers"](../processes-and-mounts.md#layers)).

> **Familiar with Docker?** In a `WITH`, it's Docker's `RUN --mount`. Unlike
> Docker's, the target is a path in the app, relative, and mustn't exist, where
> Docker's is an absolute path that a mount may cover. `bind` is a writable
> clone, so it needs no `rw`. The types are wrappa's. `store` is close to
> Docker's `cache`, but it's named, declared and can outlive the app; `fetch` is
> wrappa's own; Docker's `secret`, `ssh` and `tmpfs` aren't taken.

<details>
<summary>Full rules: settings, targets, each type, names and how long it lasts</summary>

- **Its type is its argument, and each setting an option**. A setting given
  bare is `true` (`--snapshot`), and one given more than once is a list
  (`--mirror=… --mirror=…`). As for any option, a value may be a list too
  (`--mirror=["https://a.example/x.zip", "https://b.example/x.zip"]`). A
  module's type is written through its namespace (`MOUNT wine::drive`).
- **Its target is a path in the app**, and one that already exists is an
  error: it fails the step (`step-failed`), naming the target, as only the tree
  shows it. The one exception is a module's
  mount type that replaces its target (a link to a store in place of a
  folder): wrappa sets what's there aside while the mount is in place,
  and puts it back when it's removed, whatever happens
  ([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](../../extensions/extension-points.md#register-mount-type)).
- **`MOUNT store`** mounts a cache or session store, never a kept one, which a
  build doesn't reach. `--snapshot` gives a clone of what it holds rather than
  the store itself ([Mounting a store](../stores.md#mounting-a-store)).
- **`MOUNT bind`** clones in a file or folder of the Mac's. It may be one the
  build may read
  ([isolation.md § "Paths outside the app"](../../isolation.md#paths-outside-the-app));
  a relative one is in the `.wap` file's folder, and one that isn't there
  fails the plan (`file-missing`). It may be another stage's
  (`stage://<stage>/<path>`), or a cache or session store's
  (`store://<store>/<path>`), with the store's lock held while the clone
  is in place, as for a mount of the store
  ([paths.md § "`store://`"](../paths.md#store)). It may also be a path
  scheme's that resolves to one of these.
- **`MOUNT fetch`** clones in a download (a URL, or a path in a scheme that
  downloads) by its hash, through the
  [download cache](../../building/what-builds-keep.md#the-download-cache).
  `--unpack` unpacks all of it, as a lone `ADD --unpack` would, and
  `--unpack=<path in archive>` just that file or folder, put at the target, as
  `ADD --unpack=<path in archive>` does. `--mirror=<url>`, given as many
  times as needed, is another URL for the same file, tried in order after
  `--url` as [`ADD --mirror`](add.md)'s are. As the mount always has its
  `--sha256`, it needs nothing more.
- **`--rebuild-on-contents-change=false`**, on a mount whose source is a
  store (`store`, a `bind` of a `store://` path, or a module's mount
  type), keys each step it's in place for on the store without what it holds.
  So a step isn't run again when only the store's contents change (a sign-in
  whose tokens are refreshed). wrappa reads it before a mount type sees its
  settings, so no mount type has a setting of that name
  ([What a build may reach](../stores.md#what-a-build-may-reach)).
  On a `bind` of anything else, or a `fetch`, it's an error
  (`rebuild-without-store`).
- **A module's type** has settings of its own (`MOUNT wine::drive --letter=d
  --source=${input.disc-1}`), and is registered with
  [`REGISTER MOUNT-TYPE`](../../extensions/extension-points.md#register-mount-type).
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
  In a [`RUN --detach`](run.md#run---detach)'s, it lasts for its process, and is
  removed at its `STOP`, its `WAIT` or its stage's end.
  A process started beside the step can reach a `bind` or `fetch` one while
  it's in place, and lint warns of a `RUN` with one while a process is alive.
- **In a launch, only a mount of a type usable there**, whose target is
  outside the app ([The block form](launch.md#the-block-form)). It lasts until its
  `UNMOUNT` or the launch's end.

</details>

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
