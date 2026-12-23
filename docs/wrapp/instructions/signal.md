# SIGNAL

Names a signal: a [watchable](../../glossary.md#watchable) written with its
arguments, which is its watcher. [`ON SIGNAL`](on.md)s listen to it by its
name and read its data as `${signal.<name>.<field>}`. Its parameters are what
it's given when it's armed
([states-and-signals.md § "Declaring a signal"](../states-and-signals.md#declaring-a-signal)).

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
  # One statement: no parameters, so it's armed from here to the stage's end.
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

<details>
<summary>Full rules: the block, arming, fields and scope</summary>

- **On one line**, for a signal with no parameters and no fields. A `SIGNAL`
  with nothing after its name starts a block.
- **The block holds its [`PARAM`](param.md)s, then one `ON`**, a single line
  naming its watcher, **then any [`FIELD`](field.md)s**, and nothing else. The
  watcher reads each parameter as `${param.<name>}`, and one of a handle's
  kind by its name (`ON PROCESS installer --end`).
- **It's one signal, armed or unarmed**: armed, it can be triggered;
  unarmed, it can't, until something arms it
  ([states-and-signals.md § "Arming a signal"](../states-and-signals.md#arming-a-signal)).
  - **With no `PARAM`s, it's armed from its declaration** until the end of
    its scope. In a launch, that's the launch's end. In a build, it's while
    anything that can see it is built (a top-level one for the whole build,
    one declared in a stage while that stage and the stages built `FROM` it
    are). Every
    stage that can see it hears the same triggers.
  - **With `PARAM`s, it's unarmed until something arms it** with its
    arguments: `RUN --monitor-process`, `START --monitor-process`,
    `START --ready-when`, `--fail-when` or `--done-when`, or a code
    instruction run as a process. It's disarmed when that thing ends, and
    may be armed again later, with other arguments.
  - **Arming it while it's armed is an error** naming both causes. Two at
    once are two signals, each named, each given to its own `RUN` or
    `START`.
- **`ON MANUAL TRIGGER`** is the watcher of a signal triggered only by
  [`TRIGGER`](trigger.md), its data declared by its `FIELD`s. One with
  `PARAM`s is an error, as nothing would arm it.
- **Its `FIELD`s say what its data is**: a `MANUAL TRIGGER` signal's, given
  by each `TRIGGER`, or the kind of a watcher's (a regex group is text
  unless its `FIELD` says otherwise, and is converted, or it's an error
  naming the line).
- **One with no parameters, at the top level, whose watcher reads the tree**
  (a `FILE` path) is an error, whether or not a target is given, as the top
  level has no tree with one
  ([execution-model.md § "The top level and the tree"](../../execution-model.md#the-top-level-and-the-tree)).
  One with parameters watches the tree of the stage that arms it.
- **It has inherited scope**, and a signal and a state are never named alike.
- **What's known when planned is substituted at its statement, a `${param.…}`
  where it's armed, and a `${state.…}` as it's watched.**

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
