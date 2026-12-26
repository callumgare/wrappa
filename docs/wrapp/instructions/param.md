# PARAM

```wrapp
PARAM <name> [--kind=<kind>…] [--option] [--default=<value>]
```

`PARAM` belongs to a signature's body context, not a stage's: anywhere else it's
an error (`wrong-context`). Its name is reserved everywhere, as `RETURN`'s is
([blocks-and-scope.md § "Body contexts"](../blocks-and-scope.md#body-contexts)).

A parameter of a signature, used at the start of a
[`REGISTER INSTRUCTION`](register.md#register-instruction), `REGISTER COMMAND-RUNNER` or
[`SIGNAL`](signal.md) block, or of a module's top level. It's read
there as `${param.<name>}`, or `param.<name>` in an expression. It has
lexical scope: it ends at the body's
`END`, or a module's at the end of its file, and is never passed on
([Lexical scope](../blocks-and-scope.md#lexical-scope)); within it, the
closest `PARAM` of a name is the one read, so an instruction's own hides
its module's.
It works the same in each; a signal's arguments are given by what arms it
([states-and-signals.md § "Arming a signal"](../states-and-signals.md#arming-a-signal)),
and a module's by its `USE` ([USE](use.md)).

```wrapp
REGISTER INSTRUCTION add-icon
  PARAM file
  PARAM name --option --default=app
  ADD ${param.file} Resources/${param.name}.icns
  APP --icon=Resources/${param.name}.icns
END

ADD-ICON assets/putty.icns                       # Resources/app.icns
ADD-ICON assets/putty-hd.icns --name=putty-hd    # Resources/putty-hd.icns
```

- **It's written only at the start of a signature**, before every other
  statement there. Two `PARAM`s of one name are an error. In a body that
  opens with a signature, `PARAM` is always the signature's: one after
  another statement is `wrong-context`.
- **It's reported where it's given its value**, as an `INPUT` is, with that
  value as its `result`
  ([formats/events.md § "The builder's events"](../../formats/events.md)).
  The built file's own is reported as its top level starts, a custom
  instruction's at each use, after the use's own events, and a module's at
  its first `USE`. A signal's is reported where a step arms it, and a
  command runner's first among its statements in the `RUN`'s `handled-by`.
- **Without `--option`, it's an argument**, given by position. The
  instruction's arguments are its `PARAM`s without `--option`, in the order
  they're declared.
- **With `--option`, it's an option**, given as `--<name>=<value>` anywhere
  in the statement. A command runner's are all options, given on the `RUN` or
  `START` whose command it handles, as its command is its only argument
  ([extensions/extension-points.md § "Its options"](../../extensions/extension-points.md#its-options)).
- **`--default=<value>`** is its value when it isn't given. One with no
  default must be given, or planning fails, except for an option of kind
  `bool`, which is `false` when it isn't and has no default. Only the last arguments may have
  defaults, so which word is which argument is never in doubt.
- **`--kind=<kind>`** is what it must be, in the schema language, checked
  when planning, so a value of another kind fails the plan rather than the
  step: `text` by default, any kind [types.md](../types.md) lists, or one a
  [`REGISTER KIND`](register.md#register-kind) declares (`--kind=wine::session`). A
  default must be of its kind.
- **A `PARAM` of a handle's kind** (`process`, `signal`, `state`, `store`,
  …) **is a handle in the body, under its name**: written bare where a
  handle is named (`ON PROCESS installer --end`), and its fields read as
  `${param.installer.output}`. It's given by a handle's name, and has no
  default.
  In a custom instruction's body, the name is
  looked up where the instruction is used, as any handle's is there: one
  nothing declares is `undeclared-name`, one of another kind (a lock given
  for a process) `wrong-kind`, both at the use, and a `--default` is
  `wrong-kind` at the `PARAM`. `${param.<name>…}` reads what the handle
  it was given has to read, as its own namespace would: a process's fields
  (`process.<name>…`), a state's, signal's or store's value; a lock, a
  stage and a mount have none, so reading one is `wrong-kind`. A stage
  given is named in the body's `stage://<name>/…` paths, where it hides a
  stage of the same name, as the closest `PARAM` is the one read, and the
  stage given is planned. Such a path is never the file's stage of that
  name, so it's no `stage-cycle` and no need of that stage. The plan, like
  a launch, knows each handle by the name it has where it was given.
- **An option of kind `bool` may be given bare**, `--<name>`, for `true`;
  left out, it's its default, or `false` without one (`--default=true`
  makes it on unless turned off). It may also be given a value,
  `--<name>=<value>`, so one instruction can pass a boolean on to another
  (`--create=${param.create}`), and `--<name>=false` turns a `true` default
  off. A condition reads it as any value is
  (`IF param.pack`)
  ([types.md § "Booleans given bare"](../types.md#booleans-given-bare)).

  ```wrapp
  REGISTER INSTRUCTION prefix
    PARAM create --option --kind=bool
    PARAM pack --option --kind=bool
    …
  END

  WINE::PREFIX --create
  WINE::PREFIX --create=${param.create}   # in an instruction passing its own on
  ```

- **At a module's top level**, it's a value given on the module's `USE`
  ([modules/overview.md § "Its params"](../../modules/overview.md#its-params)):
  - **it's always an option**, so `--option` is implied, and needn't be
    written;
  - **it's a value only**, never a handle's kind;
  - **it isn't named `checksum`**, `USE`'s own option, **nor `format`,
    `help` or `allow-path`**, `wrappa module`'s;
  - **in a file built rather than imported**, it's its default, and one
    without a default fails the build.
- **Every param is read through `${param.<name>}`**, argument or option.
- **Giving an argument too many, or an option it doesn't declare**, is an
  error.

> **Not yet supported:** a last argument that takes every word left
> (`--many`); a way to give a signal's `--option`, which always takes its
> default; and a module's param of a handle's kind.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wrong-context`](../../check-ids.md#wrong-context) | A `PARAM` after another statement, or outside a signature's start. |
| [`declared-twice`](../../check-ids.md#declared-twice) | Two `PARAM`s of one name. |
| [`wrong-argument-count`](../../check-ids.md#wrong-argument-count) | A use giving an argument too many, or leaving out one with no default. |
| [`unknown-option`](../../check-ids.md#unknown-option) | A use giving an option it doesn't declare. |
| [`missing-option`](../../check-ids.md#missing-option) | A use leaving out an option with no default. |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | A value of another kind, a handle of another kind, or a `--default` on a handle's kind. |
| [`undeclared-name`](../../check-ids.md#undeclared-name) | A handle's name that nothing declares where the instruction is used. |
| [`reserved-option`](../../check-ids.md#reserved-option) | A command runner's option named as one of `RUN`'s or `START`'s own. |

</details>
