# Instructions

| Instruction | Is | Does |
| --- | --- | --- |
| [`ADD`](instructions/add.md) | step | Puts a file or folder in the tree, from the `.wap` file's folder, another stage, an input or a download, unpacked if asked. |
| [`APP`](instructions/app.md) | record | Says what the app is: its id, name and icon. |
| [`BREAK`](instructions/break.md) | control | Leaves the loop around it, at launch. |
| [`CONST`](instructions/const.md) | declaration | A fixed value. |
| [`EDIT`](instructions/edit.md) | step | Changes settings in `.ini` files or a property list. |
| [`FOR`](instructions/for.md) | block | Runs its body once for each item of a list. |
| [`FROM`](instructions/from.md) | base | Builds the top level on a stage or a folder, in place of an empty tree. |
| [`IF`](instructions/if.md) (`ELSE IF`, `ELSE`) | block | Steps for some builds only. |
| [`INPUT`](instructions/input.md) | declaration | A value from outside. |
| [`LAUNCH`](instructions/launch.md) | record, or block | How the app starts its program, or the steps it runs, and the stores they see. |
| [`LAYER-HINT`](instructions/layer-hint.md) | block | Where a layer is worth keeping. |
| [`LOCK`](instructions/lock.md) | declaration | A lock stores are used under. |
| [`MOUNT`](instructions/mount.md) | declaration | Places a store, a file or a download in the tree until its `UNMOUNT`. |
| [`ON`](instructions/on.md) | block | Listens for a signal, a state changing, a condition or a watcher, and runs its body each time it's triggered. |
| [`REGISTER`](instructions/register.md) | block, or declaration | Registers a handler: a custom instruction (`REGISTER INSTRUCTION`), an unpacker, a path scheme, an editor for `EDIT`, a command runner, a mount type or a kind of thing `ON` can watch (`WATCHABLE`) ([Extension points](../extensions/extension-points.md)); or declares a kind (`REGISTER KIND`). |
| [`REPEAT`](instructions/repeat.md) (`UNTIL`) | block | Runs its body until a condition holds, at launch. |
| [`RETURN`](instructions/return.md) | control | The handle a custom instruction gives the statement that uses it. |
| [`RUN`](instructions/run.md) | step | Runs a shell command, sandboxed. |
| [`SET`](instructions/set.md) | change | A new value for a `STATE`. |
| [`SIGNAL`](instructions/signal.md) | declaration, or block | Names a signal: its watcher, its parameters and its data. |
| [`STAGE`](instructions/stage.md) | block | A stage: a tree to build on, copy from or build. |
| [`START`](instructions/start.md) | declaration | Starts a process that runs beside the steps after it. |
| [`STATE`](instructions/state.md) | declaration | A value that can change. |
| [`STOP`](instructions/stop.md) | declaration | Stops a started process. |
| [`STORE`](instructions/store.md) | declaration | A store: data kept outside the app. |
| [`TRIGGER`](instructions/trigger.md) | event | Triggers a signal by hand, with its data. |
| [`TRY`](instructions/try.md) (`ELSE`) | block | Runs its body, and its `ELSE` if a step in it fails, at launch. |
| [`UNMOUNT`](instructions/unmount.md) | declaration | Removes a `MOUNT`'s mount. |
| [`USE`](instructions/use.md) | import | Imports a module. |
| [`WAIT`](instructions/wait.md) | declaration | Waits for a started process to end by itself. |
| [`WHILE`](instructions/while.md) | block | Runs its body while a condition holds, at launch. |

What the "Is" column means:

- **step**: changes the [tree](../glossary.md#tree), and its result can be
  kept as a layer ([step](../glossary.md#step)).
- **record**: written into the plan and the app, and runs nothing
  ([record](../glossary.md#record)).
- **declaration**: names something the statements after it use, such as a
  value, a store, or a process or mount that lasts until it's ended.
- **block**: holds a body of statements ([block](../glossary.md#block)).
- **control**: decides where a body goes next. **change**: gives a `STATE` a
  new value. **event**: triggers a signal. **import**: brings in a module.
  **base**: what the top level's tree starts from.

> **How to read this page.** Each section starts with what the instruction
> does, its synopsis and a few examples, then its options and what's good to
> know. The precise rules and the errors it can give are in the collapsed
> parts after them.

A step that fails fails the build. A build never asks anything: what it
needs is given before it starts.

Besides these, a `.wap` file can use the instructions it defines with
[`REGISTER INSTRUCTION`](instructions/register.md#register-instruction), its modules', and [code instructions](../extensions/executable-handlers.md).

**A `.wap` file is made of [statements](../glossary.md#statement)**, each a
use of an instruction. Which instructions a statement may use depends on
its [context](../glossary.md#context), the kind of body it's in:

- A stage, a handler, a launch and the top level take the instructions
  listed here.
- A [signature](../glossary.md#signature) takes [`PARAM`](instructions/param.md).
- A kind or a signal takes [`FIELD`](instructions/field.md), and a `SIGNAL`'s body its
  [watcher](../glossary.md#watcher)'s `ON` too
  ([Instructions of other contexts](#instructions-of-other-contexts)).

Each instruction's signature lists the contexts it may be used in. One used
in another context fails the plan, and `lint`
([Blocks and scope](blocks-and-scope.md)).

**How a statement is written** (its words, quoting, options, `=` and `AS`) is
in [syntax.md](syntax.md). What kinds of value there are, and `--kind`, are
in [types.md](types.md), and when each value is known is in
[execution-model.md § "When a value is known"](../execution-model.md#when-a-value-is-known).
An input is read as `${input.<name>}` inside a word, and as `input.<name>`
where a whole expression is expected (after `=`, or as a condition).

**What runs a process or changes the tree needs one**: the steps (`ADD`,
`RUN`, `EDIT`), and `START`, `STOP`, `WAIT`, `MOUNT` and `UNMOUNT`. Where
there's no tree, they're skipped, as the top level's [`FROM`](instructions/from.md) is:
at the top level when a target is given, and in a module's top level. Everything else takes effect, in the run order
([execution-model.md § "The top level and the tree"](../execution-model.md#the-top-level-and-the-tree)).

A block instruction (`IF`, `REGISTER`, `LAUNCH` and `SIGNAL` in their block
forms, `FOR`, `LAYER-HINT`, `ON`, `STAGE`, `TRY`, `WHILE`) ends with `END`,
which is part of it rather than a statement of its own
([Ending a block](blocks-and-scope.md#ending-a-block)). `REPEAT` ends with
its `UNTIL <condition>` instead.

## Instructions of other contexts

These instructions belong to contexts other than a stage's, a handler's, a
launch's and the top level's: each may be used only in the contexts that
take it, and anywhere else is an error (`wrong-context`). `FIELD`'s name is
free outside its contexts, for a custom instruction; `PARAM` is reserved
everywhere.
