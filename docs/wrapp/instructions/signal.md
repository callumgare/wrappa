# SIGNAL

Names a signal: a [watchable](../../glossary.md#watchable) written with its
arguments, which is its watcher. [`ON SIGNAL`](on.md)s listen to it by its
name and read its data as `${event.<field>}`. Naming a watcher lets several
`ON`s listen to it, a caller follow it as the app builds, or a module export it.

```wrapp
SIGNAL <name> ON <watcher>

SIGNAL <name>
  ON <watcher>
  [FIELD <name> [--kind=<kind>…] [--default=<value>]]…
END
```

```wrapp
STAGE game
  # Watches from here on, in this stage and those built FROM it.
  SIGNAL stuck ON STALLED "Resources/games" --for=10m   # the folder's size hasn't changed in ten minutes
END

# Triggered only by TRIGGER statements, which give its data.
SIGNAL copying
  ON MANUAL TRIGGER
  FIELD done --kind=number                 # read as ${event.done}
  FIELD total --kind=number
END
```

**Good to know**

- **To react to one `RUN`'s or `START`'s own process, it needs no signal**: write
  an `ON` in its `WITH`. A `TRIGGER` in that `ON` hands on what it finds, to a
  signal a caller can follow.
- A top-level signal can't watch the tree (a `FILE` path,
  say), as the top level has no tree. Declare it in a stage.

> **Not yet supported:** a signal with more than one watcher, or one `ON`
> listening to several signals.

<details>
<summary>Full rules: the block, data, watched paths, the top level and scope</summary>

- **On one line**, for a signal with no fields. A `SIGNAL`
  with nothing after its name starts a block.
- **The block holds one `ON`**, a
  single line, with no body, naming its watcher, **then any
  [`FIELD`](field.md)s**, and nothing else.
- **For how long it watches** is
  [variables-and-signals.md § "When a signal listens"](../variables-and-signals.md#when-a-signal-listens)'s.
- **`ON MANUAL TRIGGER`** is the watcher of a signal triggered only by
  [`TRIGGER`](trigger.md). A `TRIGGER` naming any other signal is an error.
- **A `FIELD` declares a field of its data**, in the schema language
  ([types.md](../types.md)). A `MANUAL TRIGGER` signal's fields are given as a
  `TRIGGER`'s options (`TRIGGER progress --done=3 --total=10`). Another
  watcher's are what it finds, and a `FIELD` says what one is: a regex group
  is text, converted to a number by `FIELD done --kind=number`, or an error
  naming the line when it isn't one.
- **Data a watcher finds that doesn't fit the signal's `FIELD`s is an
  error**: text for a `bool` other than `true` or `false`, a number that isn't
  finite, a value not in its `--one-of`, or a field with no `--default` that
  an optional group left out.
  - With one of wrappa's own watchables (`LOG`, `FILE`), it fails the build or
    the launch, naming the watcher's line, whatever step is running then. At
    launch, no `TRY` catches it.
  - With a module's watchable, it fails the build or the launch too
    ([extensions/protocol/actions.md § "Watching"](../../extensions/protocol/actions.md#watching)).
- **A watcher's path outside the app is read as any path is**: allowed by
  an allowed path or an input's path, and checked as an `ADD`'s source is
  ([isolation.md § "Paths outside the app"](../../isolation.md#paths-outside-the-app)).
  So `ON LOG /var/log/install.log …` needs `/var/log/install.log` allowed.
- **One declared in a stage watches that stage's tree**, and in a stage built
  `FROM` it, that stage's own.
- **A signal declared at the top level whose watcher reads
  the tree** (a `FILE` path in it) **is an error**, whether or not a target is
  given, as it watches from there, where there may be no tree
  ([execution-model.md § "The top level and the tree"](../../execution-model.md#the-top-level-and-the-tree)).
  So is a top-level [`ON`](on.md) with its watcher written in place that reads
  the tree, being an unnamed signal that watches from there.
- **It has inherited scope**, as any declaration, and shares its names with
  variables: a signal and a variable are never named alike.
- **What's known when planned is substituted where it's declared**
  (`${const.…}`, `${input.…}`), **and a `${var.…}` as it's watched.**
- **A custom instruction can return one**, which the caller names with `AS`
  (`FOLDERS::FOLDER-STUCK Resources/game AS game-stuck`), so a module's
  signal can be made as many times as it's needed ([RETURN](return.md)).

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`missing-watcher`](../../check-ids.md#missing-watcher) | A block with no `ON` statement. |
| [`wrong-context`](../../check-ids.md#wrong-context) | A block holding anything but one `ON` and its `FIELD`s. |
| [`top-level-watcher-reads-tree`](../../check-ids.md#top-level-watcher-reads-tree) | A top-level signal whose watcher reads the tree. |
| [`signal-and-var-share-name`](../../check-ids.md#signal-and-var-share-name) | A signal and a variable named alike. |
| [`declared-twice`](../../check-ids.md#declared-twice) | A signal already declared where it can be named. |

</details>
