# UNMOUNT

Removes a [`MOUNT`](mount.md)'s mount from the tree, waiting for nothing.

```wrapp
UNMOUNT <name>
```

```wrapp
MOUNT type=bind,source=installer,target=installer AS installer   # a folder beside the .wap file
RUN installer/install.sh
UNMOUNT installer                   # the installer is gone from the tree
```

It can be in an `IF`, and one of a mount not in place fails the plan. What's
still mounted at its stage's end is removed then
([processes-and-mounts.md § "What ends them"](../processes-and-mounts.md#what-ends-them)).

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`not-alive`](../../check-ids.md#not-alive) | A mount not in place there: never mounted, or already removed. |

</details>
