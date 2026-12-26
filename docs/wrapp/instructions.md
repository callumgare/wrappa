# Instructions

Every instruction a stage, a handler, a launch and the top level can use,
grouped by what it's for. Which [body contexts](../glossary.md#body-context) take
each is [blocks-and-scope.md § "Body contexts"](blocks-and-scope.md#body-contexts), and
what a launch takes is
[LAUNCH § "The block form"](instructions/launch.md#the-block-form). One used in
another context fails the plan, and `lint`. How a
statement is written is [syntax.md](syntax.md).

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

> **How to read an instruction's page.** It starts with what the
> instruction does, its synopsis and a few examples, then its options and
> what's good to know. The precise rules and the errors it can give are in
> the collapsed parts after them.

A step that fails fails the build. A build never asks anything: what it
needs is given before it starts.

Besides these, a `.wap` file can use the instructions it defines with
[`REGISTER INSTRUCTION`](instructions/register.md#register-instruction), its modules', and [code instructions](../extensions/executable-handlers.md).

## Steps: changing the tree

| Instruction | Is | Does |
| --- | --- | --- |
| [`ADD`](instructions/add.md) | step | Puts a file or folder in the tree, from the `.wap` file's folder, another stage, an input or a download, unpacked if asked. |
| [`EDIT`](instructions/edit.md) | step | Changes settings in `.ini` files or a property list. |
| [`RUN`](instructions/run.md) | step | Runs a shell command, sandboxed. |

## Processes and mounts

| Instruction | Is | Does |
| --- | --- | --- |
| [`START`](instructions/start.md) | declaration | Starts a process that runs beside the steps after it. |
| [`STOP`](instructions/stop.md) | declaration | Stops a started process. |
| [`FAIL`](instructions/fail.md) | command to its own statement | Ends the `RUN` or `START` whose `WITH` it's in, which fails. |
| [`READY`](instructions/ready.md) | command to its own statement | Says the `START` whose `WITH` it's in is ready. |
| [`WAIT`](instructions/wait.md) | declaration | Waits for a started process to end by itself. |
| [`MOUNT`](instructions/mount.md) | declaration | Places a store, a file or a download in the tree until its `UNMOUNT`. |
| [`UNMOUNT`](instructions/unmount.md) | declaration | Removes a `MOUNT`'s mount. |

## The app

| Instruction | Is | Does |
| --- | --- | --- |
| [`APP`](instructions/app.md) | record | Says what the app is: its id, name and icon. |
| [`LAUNCH`](instructions/launch.md) | record, or block | How the app starts its program, or the steps it runs, and the stores they see. |

## Stages and modules

| Instruction | Is | Does |
| --- | --- | --- |
| [`STAGE`](instructions/stage.md) | block | A stage: a tree to build on, copy from or build. |
| [`FROM`](instructions/from.md) | base | Builds the top level on a stage or a folder, in place of an empty tree. |
| [`USE`](instructions/use.md) | import | Imports a module. |
| [`LAYER-HINT`](instructions/layer-hint.md) | block | Where a layer is worth keeping. |

## Values

| Instruction | Is | Does |
| --- | --- | --- |
| [`CONST`](instructions/const.md) | declaration | A fixed value. |
| [`INPUT`](instructions/input.md) | declaration | A value from outside. |
| [`STATE`](instructions/state.md) | declaration | A value that can change. |
| [`SET`](instructions/set.md) | change | A new value for a `STATE`. |

## Stores and locks

| Instruction | Is | Does |
| --- | --- | --- |
| [`STORE`](instructions/store.md) | declaration | A store: data kept outside the app. |
| [`LOCK`](instructions/lock.md) | declaration | A lock stores are used under. |

## Control

| Instruction | Is | Does |
| --- | --- | --- |
| [`IF`](instructions/if.md) (`ELSE IF`, `ELSE`) | block | Steps for some builds only. |
| [`FOR`](instructions/for.md) | block | Runs its body once for each item of a list. |
| [`WHILE`](instructions/while.md) | block | Runs its body while a condition holds, at launch. |
| [`REPEAT`](instructions/repeat.md) (`UNTIL`) | block | Runs its body until a condition holds, at launch. |
| [`BREAK`](instructions/break.md) | control | Leaves the loop around it, at launch. |
| [`TRY`](instructions/try.md) (`ELSE`) | block | Runs its body, and its `ELSE` if a step in it fails, at launch. |

## Signals

| Instruction | Is | Does |
| --- | --- | --- |
| [`SIGNAL`](instructions/signal.md) | declaration, or block | Names a signal: its watcher, its parameters and its data. |
| [`ON`](instructions/on.md) | block | Listens for a signal, a state changing, a condition or a watcher, and runs its body each time it's triggered. |
| [`TRIGGER`](instructions/trigger.md) | event | Triggers a signal by hand, with its data. |

## Extending wrappa

| Instruction | Is | Does |
| --- | --- | --- |
| [`REGISTER`](instructions/register.md) | block, or declaration | Registers a handler: a custom instruction (`REGISTER INSTRUCTION`), an unpacker, a path scheme, an editor for `EDIT`, a command runner, a mount type or a kind of thing `ON` can watch (`WATCHABLE`) ([Extension points](../extensions/extension-points.md)); or declares a kind (`REGISTER KIND`). |
| [`RETURN`](instructions/return.md) | control | The handle a custom instruction gives the statement that uses it. |

## Instructions of other body contexts

[`PARAM`](instructions/param.md) belongs to a signature, and
[`FIELD`](instructions/field.md) to a kind or a signal: each is used only in
the body contexts that take it, and anywhere else is an error (`wrong-context`).
