# REGISTER

Registers a handler for an extension point. The extension points are a
custom instruction (`INSTRUCTION`), a way to unpack archives (`UNPACKER`), a
kind of path (`PATH-SCHEME`), and a kind of change `EDIT` makes (`EDITOR`).
They are also a way to run a command (`COMMAND-RUNNER`), a kind of mount
(`MOUNT-TYPE`), a module's command-line tool (`TOOL`), and a kind of thing
`ON` can watch (`WATCHABLE`). The handler is the block's body or, on one
line, a program at `<path>`. It has inherited scope
([extensions/extension-points.md](../../extensions/extension-points.md)), and
a `REGISTER` is never inside an `IF`, a loop or a `TRY`.
[`REGISTER KIND`](#register-kind) registers no handler: it declares a kind.

```text
REGISTER <extension point> [<options>]… [--checksum=sha256:<hash>] <path>

REGISTER <extension point> [<options>]…
  <statements>
END
```

## REGISTER INSTRUCTION

Defines a custom instruction, used like any other: a name for steps a
`.wap` file repeats.

```wrapp
REGISTER INSTRUCTION <name>
  [PARAM <name> [--kind=<kind>…] [--option] [--default=<value>]]…
  <statements>
  [RETURN …]
END

REGISTER INSTRUCTION [--checksum=sha256:<hash>] <name> <path>
```

The block form, which this section describes,
is made of the statements in its body. The second form's implementation
is a program at `<path>`, an executable handler, which can do its own work
and call instructions: a **code instruction** ([extensions/executable-handlers.md](../../extensions/executable-handlers.md)).

What a `.wap` file repeats in several stages it writes once: a `CONST` for a
path (the program, which each `LAUNCH` names), and a custom instruction for steps.

```wrapp
# What the app has whichever stage it's built from
REGISTER INSTRUCTION pre-install-setup
  ADD assets/putty.icns Resources/putty.icns
  APP --name=PuTTY --icon=Resources/putty.icns
END

STAGE download
  PRE-INSTALL-SETUP
END

# With parameters, given as options where it's used
REGISTER INSTRUCTION add-game
  PARAM url --option
  PARAM checksum --option
  ADD --checksum=${param.checksum} --unpack ${param.url} Resources/games/
END

ADD-GAME --checksum=sha256:5320… \
    --url="https://downloads.scummvm.org/frs/extras/Beneath%20a%20Steel%20Sky/bass-cd-1.2.zip"
```

**Good to know**

- **It's defined in lower case and used in upper case**, by convention, as
  any instruction is: `add-game` is used as `ADD-GAME`.
- It's planned where it's used, as if its body were written there.
- It reads the names declared where it's defined, not where it's used. A
  value of the stage using it reaches it only as a parameter.

<details>
<summary>Full rules: its name, its signature, scope, and where it can be used</summary>

- **`<name>` is an instruction's name**: an ASCII letter followed by ASCII
  letters, digits and `-`, as the core's are (`LAYER-HINT`), and case-insensitive, as every
  instruction's is.
  - **By convention it's written in lower case here**, and in upper case
    where it's used, as any instruction is.
  - **It can't be `PARAM`, `RETURN` or a closing word** (`END`, `ELSE`,
    `ELSE IF`, `UNTIL`) (`reserved-name`), nor one the stage already has: defined
    above, inherited, or brought in with `USE … DIRECTLY`.
  - **It may share a core instruction's name**, but where that instruction's
    contexts take it, the core one is used: a custom `TRY` is used in a
    stage, where `TRY` isn't taken, and never in a launch. A custom `FROM`
    is used in a stage, and never at the top level. Such a name is a
    warning (`name-of-another-context`)
    ([blocks-and-scope.md § "Contexts"](../blocks-and-scope.md#contexts)).
- **It's used like any instruction**,
  `<NAME> [<argument>]… [--<option>=<value>]… [AS <name>]`, and planned
  where it's used, as if its body were written there. What its body records
  (its `APP`, its `LAUNCH`) is the using stage's, and its steps change that
  stage's tree. `AS` names the handle it returns, if
  it returns one ([RETURN](return.md)).
- **Its signature comes from its `PARAM`s and its body**: its parameters,
  the contexts it may be used in (those every statement in its body may
  be), and what it returns. A code instruction's comes from its answer to
  `signature`, asked of the program, which says where it's used as `build`
  and/or `launch`
  ([extensions/extension-protocol.md](../../extensions/extension-protocol.md#signatures)).
- **Its `PARAM`s are its parameters**, first in its body, each given as an
  argument or an option, or falling back to its default ([PARAM](param.md)).
- **Its body's names follow [In a `REGISTER` block](../blocks-and-scope.md#in-a-register-block)**:
  what it declares is declared in the stage using it, except a handle it
  returns ([RETURN](return.md)), and what it reads is found where it's
  defined, a state's value as it stands where it's used.
- **It can be defined at the top level, in a stage or in another
  `REGISTER`'s block**, but never inside an `IF`, a loop or a `TRY`.
- **It has inherited scope**: it can be used below it in its stage and in
  every stage built `FROM` that one, or, at the top level, by every stage. One defined in another's body is declared in the
  stage using that body. Its name is declared once in what a stage has
  ([extensions/extension-points.md § "Which one is used"](../../extensions/extension-points.md#which-one-is-used))
  ([Inherited scope](../blocks-and-scope.md#inherited-scope)). A module's is used with
  the module's name in front: `WINE::PREFIX --create`
  ([modules/overview.md](../../modules/overview.md#its-namespace)).
- **One whose body uses itself**, directly or through others, is an error.

</details>

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`reserved-name`](../../check-ids.md#reserved-name) | Its name is `PARAM`, `RETURN` or a closing word. |
| [`declared-twice`](../../check-ids.md#declared-twice) | Its name is one the stage has already. |
| [`bad-name`](../../check-ids.md#bad-name) | Its name breaks the rule for an instruction's name. |
| [`name-of-another-context`](../../check-ids.md#name-of-another-context) | A warning: it's named like an instruction of a context it isn't used in. |
| [`recursive-instruction`](../../check-ids.md#recursive-instruction) | Its body uses itself, directly or through others. |
| [`wrong-context`](../../check-ids.md#wrong-context) | A `REGISTER` inside an `IF`, a loop or a `TRY`, or in a `LAUNCH` block's or an `ON`'s body. |

</details>

## REGISTER KIND

Declares a kind of its own, a record made of [`FIELD`](field.md)s.

```wrapp
REGISTER KIND <name>
  [FIELD <name> [--kind=<kind>…] [--default=<value>]]…
END
```

```wrapp
# A module's kind, for a Wine session it hands its callers
REGISTER KIND session
  FIELD prefix --kind=app-relative-path
  FIELD drives --kind=list --of=text --default=["C:"]
END

STATE current --kind=session = {prefix: "SharedSupport/prefix"}   # drives takes its default
```

A `PARAM`, `FIELD`, `STATE` or `RETURN` can then name the kind in its `--kind`
(`--kind=session`, or `--kind=wine::session` from the module's importer).
A value of it is an object with those fields, each of its own kind.

- **Its body holds only `FIELD`s, each of a value's kind**: a record is a
  value, and a handle isn't one, so a `FIELD` of a handle's kind is an error
  ([types.md § "Handles"](../types.md#handles)). Something that takes a record
  and a process takes them as two `PARAM`s.
- **It has inherited scope**, as any declaration.
- **What a kind may say, and its JSON form**, are in [types.md](../types.md).

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`wrong-context`](../../check-ids.md#wrong-context) | Anything but a `FIELD` in its body. |
| [`wrong-kind`](../../check-ids.md#wrong-kind) | A `FIELD` of a handle's kind, or a `--default` not of its field's kind. |
| [`unknown-kind`](../../check-ids.md#unknown-kind) | A `FIELD`'s `--kind` naming no kind. |
| [`bad-name`](../../check-ids.md#bad-name) | A name that breaks the rule for names. |
| [`declared-twice`](../../check-ids.md#declared-twice) | A kind already declared where it can be named. |

</details>
