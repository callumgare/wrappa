# RETURN

The handle a custom instruction gives the statement that uses it, which
names it with `AS`. It's how something to reuse is defined: a module's
signal, a started server.

```wrapp
RETURN [--kind=<kind>] <handle>
RETURN [--kind=<kind>] <a use that makes one>
```

```wrapp
# folders.wap, a module
REGISTER INSTRUCTION folder-stuck
  PARAM folder --kind=app-relative-path
  RETURN SIGNAL ON STALLED ${param.folder} --for=10m
END

USE ./modules/net.wap

REGISTER INSTRUCTION server
  SIGNAL server-up ON NET::PORT-OPEN 8123
  RUN --detach AS server
    Resources/server/run --port=8123
  WITH
    ON SIGNAL server-up THEN READY
  END
  RUN ./seed-database.sh
  RETURN --kind=process server
END
```

```wrapp
FOLDERS::FOLDER-STUCK Resources/game AS game-stuck
FOLDERS::FOLDER-STUCK Resources/music AS music-stuck
SERVER AS api
```

A returned store's key can be the caller's to give:

```wrapp
# Part of the wine module
REGISTER INSTRUCTION download-cache
  PARAM key --option
  RETURN STORE --retention=cache --key=${param.key}
END

# putty.wap, using it
WINE::DOWNLOAD-CACHE --key=com.example.putty.downloads AS downloads
RUN
  ./fetch.sh
WITH
  MOUNT store --source=downloads --target=downloads/
END
```

**Good to know**

- **It's the last statement of the body**, or of each branch of a final
  `IF`, never an early exit.
- What the instruction returns is worked out from its `RETURN` without
  running anything, so `lint` and editors know it.
- It returns handles only: a signal, a variable, a process, a store, a lock
  or a mount, not a value.

<details>
<summary>Full rules: its two forms, kinds, names and scope, and returned stores</summary>

- **It has two forms**: `RETURN <handle>`, one the body made and named; or
  `RETURN <a use that makes one>`, an instruction's use that's part of the
  `RETURN` statement, with its name left out wherever it
  would be (`RETURN SIGNAL …`, `RETURN RUN --detach …`,
  `RETURN STORE --retention=cache`), a one-line `SIGNAL`'s too
  (`RETURN SIGNAL ON MANUAL TRIGGER`). Returning what another instruction
  returns composes: `RETURN FOLDERS::FOLDER-STUCK Resources/game`.
  A word naming a handle the body declares is that handle, even where an
  instruction has the same name (`RETURN server` in `SERVER`'s own body).
- **What the instruction returns is worked out from its `RETURN`**: from
  the use it returns (`RETURN SIGNAL …` is a signal), the declaration it
  names (`RETURN server`), or the instruction it uses
  (`RETURN FOLDERS::FOLDER-STUCK …`, worked out first, as nothing recurses).
  It's known without running the `.wap` file, so `lint`, the plan, an editor
  and generated docs show it as if it were declared, and check its uses
  (a process named where a signal goes is an error). A code instruction,
  having no body, gives it in its `signature` answer, and says which of its
  steps makes it
  ([extensions/protocol/messages.md](../../extensions/protocol/messages.md)).
- **`RETURN --kind=<kind>` may state it as well**, as `PARAM`'s and
  `FIELD`'s `--kind` may: if what's returned differs, it's an error at the
  `RETURN`, in the module, rather than at a use in someone else's
  `.wap` file. It's worth writing where the kind isn't in the statement
  (`RETURN --kind=process server`,
  `RETURN --kind=signal FOLDERS::FOLDER-STUCK …`). `RETURN`'s own options come
  before the use it returns, which has options of its own.
- **It's the last statement of the body, or of each branch of a final `IF`**, so
  it's never an early exit: every path returns one handle, and every branch
  the same kind, checked whether it's taken or not.
  A final `IF` returning in some branches returns in every one, with an
  `ELSE` ([`missing-return`](../../check-ids.md#missing-return)).
- **A returned handle's name in the body is the body's own**, with lexical
  scope ([Lexical scope](../blocks-and-scope.md#lexical-scope)). Only the
  caller's `AS` name is declared in the using stage, so an instruction
  whose only declaration is what it returns can be used any number of
  times in one stage:

  ```wrapp
  REGISTER INSTRUCTION server
    RUN --detach Resources/server/run --port=8123 AS server   # the body's own name
    RETURN server
  END

  STAGE game
    SERVER AS api       # declares api in game
    SERVER AS admin     # and admin: server is never declared in game
  END
  ```

  What else its body declares keeps inherited scope, so using one that
  declares more than it returns twice in a stage declares that twice, an
  error.
  The plan, and a launch, know it by the caller's name too: a process
  started as `server` in `SERVER AS api`'s body is `api`, and a signal or
  variable returned by a module's instruction is the caller's (`up`, not
  `m::up`). A use with no `AS` leaves it with no name the caller can
  write: what it returns is named by the use, `<instruction>#<n>`, which
  no `.wap` file can write, and that's the plan's name for it, a process's
  or mount's as a signal's, variable's or lock's. The body still names it by
  its own name, whether or not the use has an `AS`: `STOP server`,
  `WAIT server`, `ON PROCESS server` and a watcher of it work in its body,
  in a build and in a launch.
- **The caller's `AS` name is declared as if the caller had declared the
  handle itself**, with the same rules: one the caller has already is
  `declared-twice`, in a build and in a launch, as `VAR mode` then
  `MODE AS mode` would be, since nothing is ever shadowed
  ([blocks-and-scope.md § "Finding a name"](../blocks-and-scope.md#finding-a-name)).
  It's declared as the kind of handle the use returns, so whatever the
  caller may declare beside that handle it may have beside the use, and the
  reverse. `RUN --detach … AS m` then `MODE AS m` (`MODE` returning a variable) is
  fine, as `RUN --detach … AS m` then `VAR m` is. `RUN --detach … AS p` then
  `SERVE AS p` (`SERVE` returning a process) is `declared-twice`. A
  returned signal and a variable, or a returned variable and a signal, named
  alike are `signal-and-var-share-name`, as declaring them would be.
  A returned param is the handle it was given: `PASS phase AS other` sets
  and reads `phase` wherever the caller writes `other`, and a store's is
  the store it was given, in the plan's `stores` by that name. A build's
  names for its processes and mounts never reach a launch.
- **`RETURN <name>` takes any statement in the body that makes a
  handle**: a `VAR`, `SIGNAL`, `STORE` or `LOCK` as well as a `RUN --detach`'s
  or `MOUNT`'s `AS` name, a `PARAM` of a handle's kind, or a use's `AS`
  name, of the kind that use returns (`INNER AS x` then `RETURN x`). So a
  handle of any kind is passed on through any number of instructions.
  A name the body declares as more than one kind of handle (`VAR server` and
  `RUN --detach … AS server`) is ambiguous: `RETURN server` is an error at `lint`
  (`ambiguous-return`), unless `--kind` says which
  (`RETURN --kind=process server`); the other keeps inherited scope, as
  anything else the body declares does.
- **A returned store must give `--key`** (`RETURN STORE --key=…`), and one
  without fails `lint`. The module gives the store's shape (retention,
  sharing, lock) and its key, and the caller's `AS` name is only its name in
  the caller's file. A module that gives each caller a store of its own takes
  the key, or part of it, as a param. The store is declared where the caller
  names it, as a [`STORE`](store.md) written there would be.
- **A returned `LOCK` must give one too**, when it's made by the `RETURN`
  (`RETURN LOCK --key=…`), as its key would otherwise be its name
  (`store-key-needed`).
- **A custom instruction returns handles only**, never a value.

> **Not yet supported:** a custom instruction returning a value.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`return-not-last`](../../check-ids.md#return-not-last) | It isn't the last statement of its body, or of a branch of a final `IF`. |
| [`missing-return`](../../check-ids.md#missing-return) | A final `IF` returns in some branches but not every one, or has no `ELSE`. |
| [`ambiguous-return`](../../check-ids.md#ambiguous-return) | `RETURN <name>` names a handle the body declares as two kinds, with no `--kind`. |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | What it returns isn't its `--kind`, or its branches return different kinds. |
| [`declared-twice`](../../check-ids.md#declared-twice) | The caller's `AS` name is declared already. |
| [`signal-and-var-share-name`](../../check-ids.md#signal-and-var-share-name) | The caller's `AS` name makes a signal and a variable share a name. |
| [`store-key-needed`](../../check-ids.md#store-key-needed) | A returned store, or a `LOCK` the `RETURN` makes, has no `--key`. |

</details>
