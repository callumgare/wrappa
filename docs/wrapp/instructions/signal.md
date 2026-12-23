# SIGNAL

Names a signal: a [watchable](../../glossary.md#watchable) written with its
arguments, which is its watcher. [`ON SIGNAL`](on.md)s listen to it by its
name and read its data as `${signal.<name>.<field>}`. Its parameters are what
it's given when it's armed. Naming a watcher lets several `ON`s listen to it, a
step arm it, or a module export it.

```wrapp
SIGNAL <name> ON <watcher>

SIGNAL <name>
  [PARAM <name> [--kind=<kind>…] [--option] [--default=<value>]]…
  ON <watcher>
  [FIELD <name> [--kind=<kind>…] [--default=<value>]]…
END
```

```wrapp
STAGE game
  # One statement: no parameters, so it's armed from here on, in this stage and those built FROM it.
  SIGNAL stuck ON STALLED "Resources/games" --for=10m   # the folder's size hasn't changed in ten minutes
END

# A block: armed by whatever runs an installer, such as RUN --monitor-process=copying.
SIGNAL copying
  PARAM installer --kind=process
  ON LOG "${param.installer.output}" MATCHES "Copying (?<done>\d+) of (?<total>\d+)"
  FIELD done --kind=number                 # each trigger's data: ${signal.copying.done}
  FIELD total --kind=number
END

# Triggered only by TRIGGER statements.
SIGNAL progress ON MANUAL TRIGGER
```

**Good to know**

- **A signal with no `PARAM`s is armed from its declaration; one with `PARAM`s
  is unarmed until something arms it**, such as `RUN --monitor-process` or
  `START --ready-when`.
- A top-level signal with no parameters can't watch the tree (a `FILE` path,
  say), as the top level has no tree. Declare it in a stage.

> **Not yet supported:** a signal with more than one watcher, or one `ON`
> listening to several signals.

<details>
<summary>Full rules: the block, parameters, data, watched paths, the top level and scope</summary>

- **On one line**, for a signal with no parameters and no fields. A `SIGNAL`
  with nothing after its name starts a block.
- **The block holds its [`PARAM`](param.md)s, in order, then one `ON`**, a
  single line, with no body, naming its watcher, **then any
  [`FIELD`](field.md)s**, and nothing else.
- **Its watcher reads each parameter as `${param.<name>}`**, with
  [lexical scope](../blocks-and-scope.md#lexical-scope) ending at the block's
  `END`, as a custom instruction's body reads its own. `PARAM` works the same
  in both, `--kind` and `--default` included. A parameter of a handle's kind
  is a handle in the block, under its name: `ON PROCESS installer --end`, its
  fields read as `${param.installer.output}`.
- **What arms it, for how long, and arming it twice** are
  [states-and-signals.md § "Arming a signal"](../states-and-signals.md#arming-a-signal)'s.
- **`ON MANUAL TRIGGER`** is the watcher of a signal triggered only by
  [`TRIGGER`](trigger.md). One with `PARAM`s is an error, as nothing would arm
  it. A `TRIGGER` naming any other signal is an error.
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
  - With a module's watchable, it fails the step that armed the signal, while
    that step runs, and otherwise the build or the launch
    ([extensions/protocol/actions.md § "Watching"](../../extensions/protocol/actions.md#watching)).
- **A watcher's path outside the app is read as any path is**: allowed by
  an allowed path or an input's path, and checked as an `ADD`'s source is
  ([isolation.md § "Paths outside the app"](../../isolation.md#paths-outside-the-app)).
  So `ON LOG /var/log/install.log …` needs `/var/log/install.log` allowed.
- **One declared in a stage watches that stage's tree**, and in a stage built
  `FROM` it, that stage's own; one with parameters,
  the tree of the stage whose step arms it.
- **A signal with no parameters, declared at the top level, whose watcher reads
  the tree** (a `FILE` path in it) **is an error**, whether or not a target is
  given, as it's armed there, where there may be no tree
  ([execution-model.md § "The top level and the tree"](../../execution-model.md#the-top-level-and-the-tree)).
  So is a top-level [`ON`](on.md) with its watcher written in place that reads
  the tree, being an unnamed signal with no parameters armed there.
- **It has inherited scope**, as any declaration, and shares its names with
  states: a signal and a state are never named alike.
- **What's known when planned is substituted where it's declared**
  (`${const.…}`, `${input.…}`), **a `${param.…}` where it's armed, and a
  `${state.…}` as it's watched.**
- **A custom instruction can return one**, which the caller names with `AS`
  (`WINE::BUSY-SIGNAL --idle-after=10s AS installer-busy`), so a module's
  signal can be made as many times as it's needed ([RETURN](return.md)).

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`missing-watcher`](../../check-ids.md#missing-watcher) | A block with no `ON` statement. |
| [`wrong-context`](../../check-ids.md#wrong-context) | A block holding anything but its `PARAM`s, one `ON` and its `FIELD`s. |
| [`manual-trigger-with-params`](../../check-ids.md#manual-trigger-with-params) | A `MANUAL TRIGGER` signal with `PARAM`s. |
| [`armed-twice`](../../check-ids.md#armed-twice) | Armed where it's armed already. |
| [`not-a-process-signal`](../../check-ids.md#not-a-process-signal) | Given to `--monitor-process`, `--ready-when`, `--fail-when` or `--done-when` when its parameters don't take the one process those give. |
| [`top-level-watcher-reads-tree`](../../check-ids.md#top-level-watcher-reads-tree) | A top-level signal with no parameters whose watcher reads the tree. |
| [`signal-and-state-share-name`](../../check-ids.md#signal-and-state-share-name) | A signal and a state named alike. |
| [`declared-twice`](../../check-ids.md#declared-twice) | A signal already declared where it can be named. |

</details>
